import Accelerate
import AVFoundation
import Foundation
import Synchronization

public enum AudioDecodeError: TranscriptionFailure {
    case invalidURL(String)
    case fileTooLarge(String, Int64)
    case audioTooLong(String)
    case converterUnavailable(String)
    case emptyAudio(String)
    case unreadableTrack(String)

    var message: String.LocalizationValue {
        switch self {
        case let .invalidURL(path): "Only readable local audio/video files are supported: \(path)"
        case let .fileTooLarge(path, limit): "File \(path) exceeds the \(limit / (1024 * 1024)) MB safety limit."
        case let .audioTooLong(path): "Audio stream exceeds maximum safe length for \(path)."
        case let .converterUnavailable(path): "Cannot convert audio format for \(path) to 16 kHz mono"
        case let .emptyAudio(path): "Audio file contains no readable samples: \(path)"
        case let .unreadableTrack(path): "Could not read audio track from \(path)"
        }
    }
}

public enum AudioFileDecoder {
    public static let defaultMaxInputFileBytes: Int64 = 512 * 1024 * 1024
    public static let defaultMaxDecodedSamples: Int = 16_000 * 60 * 120 // 2 hours @ 16 kHz

    @concurrent
    public static func decode16kMonoFloat(
        url: URL,
        maxInputFileBytes: Int64 = defaultMaxInputFileBytes,
        maxDecodedSamples: Int = defaultMaxDecodedSamples,
        onProgress: (@Sendable (Double) -> Void)? = nil
    ) async throws -> [Float] {
        let canonicalURL = try validateLocalInputFile(url: url, maxBytes: maxInputFileBytes)
        // The asset reader starts over when it takes over a failed decode. Progress must not.
        var report: (@Sendable (Double) -> Void)?
        if let onProgress {
            let furthest = Mutex(0.0)
            report = { fraction in
                let advanced = furthest.withLock { reached in
                    guard fraction > reached else { return false }
                    reached = fraction
                    return true
                }
                if advanced { onProgress(fraction) }
            }
        }
        do {
            if let samples = try await decodeWithAVAudioFile(url: canonicalURL, maxDecodedSamples: maxDecodedSamples, onProgress: report) {
                return samples
            }
        } catch let error as AudioDecodeError {
            if case .audioTooLong = error { throw error }
            if case .fileTooLarge = error { throw error }
            if case .invalidURL = error { throw error }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Fallback for container formats like .mp4 / .mov where AVAudioFile may not open directly
        }
        try Task.checkCancellation()
        return try await decodeWithAssetReader(url: canonicalURL, maxDecodedSamples: maxDecodedSamples, onProgress: report)
    }

    private static func validateLocalInputFile(url: URL, maxBytes: Int64) throws -> URL {
        guard url.isFileURL else {
            throw AudioDecodeError.invalidURL(url.absoluteString)
        }
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        let values = try resolved.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true else {
            throw AudioDecodeError.invalidURL(resolved.lastPathComponent)
        }
        guard let fileSize = values.fileSize else { throw AudioDecodeError.invalidURL(resolved.lastPathComponent) }
        guard fileSize > 0 else { throw AudioDecodeError.emptyAudio(resolved.lastPathComponent) }
        guard Int64(fileSize) <= maxBytes else {
            throw AudioDecodeError.fileTooLarge(resolved.lastPathComponent, maxBytes)
        }
        return resolved
    }

    /// `AVAssetReader` defines what a file sounds like here, but it is slow. `AVAudioFile` may replace it
    /// only where both deliver the same audio: it stops at the frame count in the header and mixes
    /// channels by its own rules. MP3, ADTS, FLAC, surround and edited MP4 therefore stay with the reader.
    private static func matchesAssetReader(url: URL, file: AVAudioFile) async throws -> Bool {
        let format = file.processingFormat
        let layout = format.channelLayout?.layoutTag
        guard format.channelCount <= 2,
              layout == nil || layout == kAudioChannelLayoutTag_Mono || layout == kAudioChannelLayoutTag_Stereo
        else { return false }

        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let header = try handle.read(upToCount: 8) ?? Data()
        let codec = file.fileFormat.streamDescription.pointee.mFormatID
        guard header.dropFirst(4) == Data("ftyp".utf8) else {
            return codec == kAudioFormatLinearPCM
                && ["RIFF", "FORM", "caff"].contains(String(decoding: header.prefix(4), as: UTF8.self))
        }
        guard [kAudioFormatLinearPCM, kAudioFormatAppleLossless, kAudioFormatMPEG4AAC,
               kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2].contains(codec) else { return false }

        // An edit list can add silence, join ranges or change the speed. Only the asset reader follows it.
        let tracks = try await localAsset(url).loadTracks(withMediaType: .audio)
        guard tracks.count == 1 else { return false }
        let (range, segments) = try await tracks[0].load(.timeRange, .segments)
        guard segments.count == 1, !segments[0].isEmpty else { return false }
        let frame = 1 / format.sampleRate
        let mapping = segments[0].timeMapping
        return abs(range.duration.seconds - Double(file.length) * frame) <= frame
            && abs(mapping.source.duration.seconds - mapping.target.duration.seconds) <= frame
    }

    /// Returns `nil` when the file needs the asset reader.
    static func decodeWithAVAudioFile(
        url: URL,
        maxDecodedSamples: Int,
        onProgress: (@Sendable (Double) -> Void)?
    ) async throws -> [Float]? {
        let file = try AVAudioFile(forReading: url)
        guard let target = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000,
            channels: 1,
            interleaved: false
        ) else {
            throw AudioDecodeError.converterUnavailable(url.lastPathComponent)
        }
        guard let converter = AVAudioConverter(from: file.processingFormat, to: target) else {
            throw AudioDecodeError.converterUnavailable(url.lastPathComponent)
        }
        converter.downmix = true
        // The converter averages two channels. The asset reader sums them at -3 dB, so keep that level.
        let gain: Float = file.processingFormat.channelCount == 2 ? Float(2).squareRoot() : 1

        let blockFrames: AVAudioFrameCount = 1 << 15
        guard let inputBuffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: blockFrames),
              let outBuffer = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: blockFrames) else {
            throw AudioDecodeError.converterUnavailable(url.lastPathComponent)
        }

        let estimated = Double(file.length) * 16_000.0 / max(file.processingFormat.sampleRate, 1)
        guard estimated <= Double(maxDecodedSamples) else {
            throw AudioDecodeError.audioTooLong(url.lastPathComponent)
        }

        guard try await matchesAssetReader(url: url, file: file) else { return nil }

        var samples: [Float] = []
        samples.reserveCapacity(max(Int(estimated), 1024))
        var lastReported = -0.05

        var finished = false
        while true {
            try Task.checkCancellation()
            outBuffer.frameLength = 0
            var inputError: Error?
            var readError: NSError?
            let status = converter.convert(to: outBuffer, error: &readError) { _, outStatus in
                // Reading at the end of the file throws eofErr instead of returning no frames.
                if finished || file.framePosition >= file.length {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                do {
                    try file.read(into: inputBuffer)
                    if inputBuffer.frameLength == 0 {
                        finished = true
                        outStatus.pointee = .endOfStream
                        return nil
                    }
                    outStatus.pointee = .haveData
                    return inputBuffer
                } catch {
                    inputError = error
                    finished = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
            }
            if let inputError { throw inputError }
            if let readError { throw readError }
            guard status != .error else { throw AudioDecodeError.unreadableTrack(url.lastPathComponent) }

            let count = Int(outBuffer.frameLength)
            if count > 0, let ptr = outBuffer.floatChannelData?[0] {
                if samples.count + count > maxDecodedSamples {
                    throw AudioDecodeError.audioTooLong(url.lastPathComponent)
                }
                if gain != 1 {
                    var g = gain
                    vDSP_vsmul(ptr, 1, &g, ptr, 1, vDSP_Length(count))
                }
                samples.append(contentsOf: UnsafeBufferPointer(start: ptr, count: count))
                if let onProgress, estimated > 0 {
                    let fraction = min(1.0, Double(samples.count) / estimated)
                    if fraction - lastReported >= 0.02 || fraction >= 1.0 {
                        lastReported = fraction
                        onProgress(fraction)
                    }
                }
            }
            if status == .endOfStream { break }
        }

        onProgress?(1.0)
        guard !samples.isEmpty else {
            throw AudioDecodeError.emptyAudio(url.lastPathComponent)
        }
        return samples
    }

    private static func localAsset(_ url: URL) -> AVURLAsset {
        // Forbid external/remote/reference tracks so disguised manifests cannot trigger SSRF or local file leaks.
        AVURLAsset(
            url: url,
            options: [AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue]
        )
    }

    static func decodeWithAssetReader(
        url: URL,
        maxDecodedSamples: Int,
        onProgress: (@Sendable (Double) -> Void)?
    ) async throws -> [Float] {
        let asset = localAsset(url)
        let duration = try await asset.load(.duration)
        if duration.isNumeric && duration.seconds > 0 {
            let estimated = Int(duration.seconds * 16_000.0)
            if estimated > maxDecodedSamples {
                throw AudioDecodeError.audioTooLong(url.lastPathComponent)
            }
        }

        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let track = tracks.first else {
            throw AudioDecodeError.unreadableTrack(url.lastPathComponent)
        }

        let reader = try AVAssetReader(asset: asset)
        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw AudioDecodeError.unreadableTrack(url.lastPathComponent)
        }
        reader.add(output)
        guard reader.startReading() else {
            throw reader.error ?? AudioDecodeError.unreadableTrack(url.lastPathComponent)
        }

        var samples: [Float] = []
        let estimatedSamples: Int
        if duration.isNumeric && duration.seconds > 0 {
            estimatedSamples = Int(duration.seconds * 16_000.0)
            samples.reserveCapacity(min(maxDecodedSamples, estimatedSamples + 512))
        } else {
            estimatedSamples = 0
        }
        var scratchChunk: [Float] = []
        var lastReported = -0.05

        while reader.status == .reading {
            if Task.isCancelled {
                reader.cancelReading()
                throw CancellationError()
            }
            guard let sampleBuffer = output.copyNextSampleBuffer() else { break }
            do {
                try appendSampleBuffer(
                    sampleBuffer,
                    into: &samples,
                    scratch: &scratchChunk,
                    maxDecodedSamples: maxDecodedSamples,
                    fileName: url.lastPathComponent
                )
                if let onProgress, estimatedSamples > 0 {
                    let fraction = min(1.0, Double(samples.count) / Double(estimatedSamples))
                    if fraction - lastReported >= 0.02 || fraction >= 1.0 {
                        lastReported = fraction
                        onProgress(fraction)
                    }
                }
            } catch {
                reader.cancelReading()
                throw error
            }
        }
        if reader.status == .failed {
            throw reader.error ?? AudioDecodeError.unreadableTrack(url.lastPathComponent)
        }
        onProgress?(1.0)
        guard !samples.isEmpty else {
            throw AudioDecodeError.emptyAudio(url.lastPathComponent)
        }
        return samples
    }

    private static func appendSampleBuffer(
        _ sampleBuffer: CMSampleBuffer,
        into samples: inout [Float],
        scratch: inout [Float],
        maxDecodedSamples: Int,
        fileName: String
    ) throws {
        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { throw AudioDecodeError.unreadableTrack(fileName) }
        let floatSize = MemoryLayout<Float>.size
        let sampleCount = CMBlockBufferGetDataLength(blockBuffer) / floatSize
        guard sampleCount > 0 else { return }
        guard samples.count + sampleCount <= maxDecodedSamples else {
            throw AudioDecodeError.audioTooLong(fileName)
        }

        var lengthAtOffset = 0
        var totalLength = 0
        var dataPointer: UnsafeMutablePointer<CChar>?
        let ptrStatus = CMBlockBufferGetDataPointer(
            blockBuffer,
            atOffset: 0,
            lengthAtOffsetOut: &lengthAtOffset,
            totalLengthOut: &totalLength,
            dataPointerOut: &dataPointer
        )
        if ptrStatus == kCMBlockBufferNoErr, let dataPointer, lengthAtOffset >= sampleCount * floatSize {
            dataPointer.withMemoryRebound(to: Float.self, capacity: sampleCount) { floatPtr in
                samples.append(contentsOf: UnsafeBufferPointer(start: floatPtr, count: sampleCount))
            }
            return
        }

        if scratch.count < sampleCount {
            scratch = [Float](repeating: 0, count: sampleCount)
        }
        let copyStatus = scratch.withUnsafeMutableBytes { rawPtr -> OSStatus in
            guard let base = rawPtr.baseAddress else { return -1 }
            return CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: sampleCount * floatSize, destination: base)
        }
        guard copyStatus == kCMBlockBufferNoErr else { throw AudioDecodeError.unreadableTrack(fileName) }
        samples.append(contentsOf: scratch[..<sampleCount])
    }
}
