import AVFoundation
import Foundation

public enum AudioDecodeError: LocalizedError {
    case converterUnavailable(String)
    case emptyAudio(String)
    case unreadableTrack(String)

    public var errorDescription: String? {
        switch self {
        case let .converterUnavailable(path): "Cannot convert audio format for \(path) to 16 kHz mono"
        case let .emptyAudio(path): "Audio file contains no readable samples: \(path)"
        case let .unreadableTrack(path): "Could not read audio track from \(path)"
        }
    }
}

public enum AudioFileDecoder {
    @concurrent
    public static func decode16kMonoFloat(url: URL) async throws -> [Float] {
        do {
            return try decodeWithAVAudioFile(url: url)
        } catch {
            // Fallback for container formats like .mp4 / .mov where AVAudioFile may not open directly
            return try await decodeWithAssetReader(url: url)
        }
    }

    private static func decodeWithAVAudioFile(url: URL) throws -> [Float] {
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

        let inCapacity: AVAudioFrameCount = 1 << 15
        guard let inputBuffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: inCapacity) else {
            throw AudioDecodeError.converterUnavailable(url.lastPathComponent)
        }

        let estimated = Int(Double(file.length) * 16_000.0 / max(file.processingFormat.sampleRate, 1)) + 256
        var samples: [Float] = []
        samples.reserveCapacity(max(estimated, 1024))

        var finished = false
        while true {
            let outCapacity: AVAudioFrameCount = 1 << 15
            guard let outBuffer = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: outCapacity) else { break }

            var readError: NSError?
            let status = converter.convert(to: outBuffer, error: &readError) { _, outStatus in
                if finished {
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
                    finished = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
            }
            if let readError { throw readError }

            let count = Int(outBuffer.frameLength)
            if count > 0, let ptr = outBuffer.floatChannelData?[0] {
                samples.append(contentsOf: UnsafeBufferPointer(start: ptr, count: count))
            }
            if status == .endOfStream || status == .error { break }
        }

        guard !samples.isEmpty else {
            throw AudioDecodeError.emptyAudio(url.lastPathComponent)
        }
        return samples
    }

    private static func decodeWithAssetReader(url: URL) async throws -> [Float] {
        let asset = AVURLAsset(url: url)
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
        let floatSize = MemoryLayout<Float>.size
        while reader.status == .reading {
            guard let sampleBuffer = output.copyNextSampleBuffer() else { break }
            guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
            let length = CMBlockBufferGetDataLength(blockBuffer)
            let sampleCount = length / floatSize
            guard sampleCount > 0 else { continue }

            var chunk = [Float](repeating: 0, count: sampleCount)
            let copyStatus = chunk.withUnsafeMutableBytes { rawPtr -> OSStatus in
                guard let base = rawPtr.baseAddress else { return -1 }
                return CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: sampleCount * floatSize, destination: base)
            }
            if copyStatus == kCMBlockBufferNoErr {
                samples.append(contentsOf: chunk)
            }
        }
        if reader.status == .failed {
            throw reader.error ?? AudioDecodeError.unreadableTrack(url.lastPathComponent)
        }
        guard !samples.isEmpty else {
            throw AudioDecodeError.emptyAudio(url.lastPathComponent)
        }
        return samples
    }
}
