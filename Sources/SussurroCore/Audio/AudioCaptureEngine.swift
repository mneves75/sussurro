import Accelerate
import AVFoundation
import CoreAudio
import Foundation
import Synchronization

public enum AudioCaptureError: LocalizedError {
    case alreadyRecording
    case notRecording
    case invalidInputFormat
    case converterInitFailed
    case pinnedDeviceUnavailable

    public var errorDescription: String? {
        switch self {
        case .alreadyRecording: "Audio capture is already active."
        case .notRecording: "Audio capture is not active."
        case .invalidInputFormat: "Selected microphone has an invalid audio format (0 Hz or 0 channels)."
        case .converterInitFailed: "Failed to initialize 16 kHz mono audio converter."
        case .pinnedDeviceUnavailable: "The pinned microphone is disconnected. Choose another microphone in Settings → Audio."
        }
    }
}

public struct CapturedAudio: Sendable {
    public let samples: [Float]
    public let durationSeconds: Double
    public let peakLevel: Float
}

/// Captures microphone audio strictly on demand so Bluetooth headphones stay in A2DP when idle.
public final class AudioCaptureEngine: Sendable {
    public static let maxCaptureSamples = 16_000 * 60 * 30 // 30 minutes max (~115 MB Float32)

    private struct CaptureState {
        // AVAudioEngine / AVAudioConverter are confined strictly inside Synchronization.Mutex; never leaked outside.
        var engine: AVAudioEngine?
        var inputFormat: AVAudioFormat?
        var converter: AVAudioConverter?
        var reusableInBuffer: AVAudioPCMBuffer?
        var reusableOutBuffer: AVAudioPCMBuffer?
        var samples: [Float] = []
        var peakLevel: Float = 0
        var isCapturing = false
        var lastMeterUpdate = ContinuousClock.now
        var levelHandler: (@Sendable ([Float]) -> Void)?
        var configObserver: NSObjectProtocol?
    }

    private struct SendableTapChunk: Sendable {
        let data: [Float]
        let frameLength: Int
        let channelCount: Int
    }

    private let state = Mutex(CaptureState())
    private let configQueue = DispatchQueue(label: "dev.mneves.Sussurro.audioConfig", qos: .userInitiated)
    private let targetFormat: AVAudioFormat

    public init() {
        self.targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000,
            channels: 1,
            interleaved: false
        )!
    }

    deinit {
        let tornDown = state.withLock { s -> (AVAudioEngine?, NSObjectProtocol?) in
            Self.detachSessionLocked(&s)
        }
        Self.stopDetachedEngine(tornDown.0, observer: tornDown.1)
    }

    public func start(
        pinnedDeviceUID: String?,
        onLevels: @escaping @Sendable ([Float]) -> Void
    ) throws {
        enum StartOutcome {
            case started
            case failed(any Error, AVAudioEngine?, NSObjectProtocol?)
        }

        let outcome = state.withLock { s -> StartOutcome in
            guard !s.isCapturing else {
                return .failed(AudioCaptureError.alreadyRecording, nil, nil)
            }

            let newEngine = AVAudioEngine()
            s.engine = newEngine

            do {
                let inputNode = newEngine.inputNode

                if let uid = pinnedDeviceUID {
                    guard let devID = AudioDeviceManager.deviceID(forUID: uid),
                          let audioUnit = inputNode.audioUnit else {
                        throw AudioCaptureError.pinnedDeviceUnavailable
                    }
                    var mutableID = devID
                    let status = AudioUnitSetProperty(
                        audioUnit,
                        kAudioOutputUnitProperty_CurrentDevice,
                        kAudioUnitScope_Global,
                        0,
                        &mutableID,
                        UInt32(MemoryLayout<AudioDeviceID>.size)
                    )
                    if status != noErr {
                        throw AudioCaptureError.pinnedDeviceUnavailable
                    }
                }

                s.samples.removeAll(keepingCapacity: true)
                s.samples.reserveCapacity(16_000 * 30)
                s.peakLevel = 0
                s.levelHandler = onLevels
                s.lastMeterUpdate = ContinuousClock.now

                try installTapAndConfigureLocked(&s, on: newEngine)

                if let observer = s.configObserver {
                    NotificationCenter.default.removeObserver(observer)
                }
                s.configObserver = NotificationCenter.default.addObserver(
                    forName: .AVAudioEngineConfigurationChange,
                    object: newEngine,
                    queue: nil
                ) { [weak self] _ in
                    guard let self else { return }
                    self.configQueue.async { [weak self] in
                        self?.handleConfigurationChange()
                    }
                }

                try newEngine.start()
                s.isCapturing = true
                return .started
            } catch {
                let detached = Self.detachSessionLocked(&s)
                s.samples.removeAll(keepingCapacity: false)
                s.peakLevel = 0
                return .failed(error, detached.0, detached.1)
            }
        }

        if case let .failed(error, engine, observer) = outcome {
            Self.stopDetachedEngine(engine, observer: observer)
            throw error
        }
    }

    public func snapshotSamples() -> [Float] {
        state.withLock { $0.samples }
    }

    public func stop() -> CapturedAudio {
        let (tornDown, captured, peak) = state.withLock { s -> ((AVAudioEngine?, NSObjectProtocol?), [Float], Float) in
            let detached = Self.detachSessionLocked(&s)
            let captured = s.samples
            let peak = s.peakLevel
            s.samples.removeAll(keepingCapacity: false)
            s.peakLevel = 0
            return (detached, captured, peak)
        }
        Self.stopDetachedEngine(tornDown.0, observer: tornDown.1)
        return CapturedAudio(
            samples: captured,
            durationSeconds: Double(captured.count) / 16_000.0,
            peakLevel: peak
        )
    }

    public func cancel() {
        let tornDown = state.withLock { s -> (AVAudioEngine?, NSObjectProtocol?) in
            let detached = Self.detachSessionLocked(&s)
            s.samples.removeAll(keepingCapacity: false)
            s.peakLevel = 0
            return detached
        }
        Self.stopDetachedEngine(tornDown.0, observer: tornDown.1)
    }

    /// Processes an `AVAudioPCMBuffer` into 16 kHz mono samples and updates peak/visual bands.
    public static func computeVisualBands(slice: UnsafeBufferPointer<Float>, bandCount: Int) -> [Float] {
        guard !slice.isEmpty, bandCount > 0, let base = slice.baseAddress else {
            return [Float](repeating: 0, count: bandCount)
        }
        let chunkSize = max(1, slice.count / bandCount)
        var bands = [Float](repeating: 0, count: bandCount)
        for b in 0..<bandCount {
            let start = b * chunkSize
            if start >= slice.count { break }
            let count = min(chunkSize, slice.count - start)
            var rms: Float = 0
            vDSP_rmsqv(base.advanced(by: start), 1, &rms, vDSP_Length(count))
            bands[b] = min(1.0, max(0.04, log10(1.0 + rms * 28.0) / 1.35))
        }
        return bands
    }

    private func installTapAndConfigureLocked(_ s: inout CaptureState, on eng: AVAudioEngine) throws {
        let inputNode = eng.inputNode
        let hwFormat = inputNode.outputFormat(forBus: 0)
        guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0 else {
            throw AudioCaptureError.invalidInputFormat
        }
        guard let conv = AVAudioConverter(from: hwFormat, to: targetFormat) else {
            throw AudioCaptureError.converterInitFailed
        }
        conv.downmix = true
        s.inputFormat = hwFormat
        s.converter = conv

        let ratio = targetFormat.sampleRate / max(hwFormat.sampleRate, 1.0)
        let cap = AVAudioFrameCount(max(512, Int(4096.0 * ratio) + 128))
        s.reusableInBuffer = AVAudioPCMBuffer(pcmFormat: hwFormat, frameCapacity: 4096)
        s.reusableOutBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: cap)

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: hwFormat) { [weak self] buffer, _ in
            guard let self, let chunk = Self.extractSendableChunk(buffer) else { return }
            self.processTapChunk(chunk)
        }
    }

    private func handleConfigurationChange() {
        // Pause tap callbacks and extract engine reference outside the lock before calling removeTap (prevents tap-drain deadlock).
        let engineToReconfigure = state.withLock { s -> AVAudioEngine? in
            guard s.isCapturing, let eng = s.engine else { return nil }
            s.isCapturing = false
            return eng
        }
        guard let eng = engineToReconfigure else { return }
        eng.inputNode.removeTap(onBus: 0)

        let detachedOnFailure: (AVAudioEngine?, NSObjectProtocol?) = state.withLock { s in
            guard s.engine === eng else { return (nil, nil) }
            do {
                try installTapAndConfigureLocked(&s, on: eng)
                if !eng.isRunning {
                    try eng.start()
                }
                s.isCapturing = true
                return (nil, nil)
            } catch {
                return Self.detachSessionLocked(&s)
            }
        }
        Self.stopDetachedEngine(detachedOnFailure.0, observer: detachedOnFailure.1)
    }

    private static func extractSendableChunk(_ src: AVAudioPCMBuffer) -> SendableTapChunk? {
        let frames = Int(src.frameLength)
        guard frames > 0, let srcData = src.floatChannelData else { return nil }
        let channels = Int(src.format.channelCount)
        var flat = [Float](repeating: 0, count: frames * channels)
        flat.withUnsafeMutableBufferPointer { dst in
            guard let base = dst.baseAddress else { return }
            for ch in 0..<channels {
                base.advanced(by: ch * frames).update(from: srcData[ch], count: frames)
            }
        }
        return SendableTapChunk(data: flat, frameLength: frames, channelCount: channels)
    }

    private func processTapChunk(_ chunk: SendableTapChunk) {
        let meterUpdate: (handler: @Sendable ([Float]) -> Void, bands: [Float])? = state.withLock { s in
            guard s.isCapturing, let converter = s.converter, let inputFormat = s.inputFormat else {
                return nil
            }
            let frames = AVAudioFrameCount(chunk.frameLength)
            let inBuffer: AVAudioPCMBuffer
            if let cachedIn = s.reusableInBuffer, cachedIn.frameCapacity >= frames {
                cachedIn.frameLength = frames
                inBuffer = cachedIn
            } else {
                guard let freshIn = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: max(frames, 1024)) else {
                    return nil
                }
                freshIn.frameLength = frames
                s.reusableInBuffer = freshIn
                inBuffer = freshIn
            }
            if let dstData = inBuffer.floatChannelData {
                let channels = min(Int(inputFormat.channelCount), chunk.channelCount)
                chunk.data.withUnsafeBufferPointer { srcPtr in
                    guard let base = srcPtr.baseAddress else { return }
                    for ch in 0..<channels {
                        dstData[ch].update(from: base.advanced(by: ch * chunk.frameLength), count: chunk.frameLength)
                    }
                }
            }

            let ratio = targetFormat.sampleRate / max(inputFormat.sampleRate, 1.0)
            let neededFrames = AVAudioFrameCount(Double(frames) * ratio) + 64
            let outBuffer: AVAudioPCMBuffer
            if let cached = s.reusableOutBuffer, cached.frameCapacity >= neededFrames {
                cached.frameLength = 0
                outBuffer = cached
            } else {
                guard let fresh = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: max(neededFrames, 256)) else {
                    return nil
                }
                s.reusableOutBuffer = fresh
                outBuffer = fresh
            }

            var fed = false
            var error: NSError?
            converter.convert(to: outBuffer, error: &error) { _, outStatus in
                if fed {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                fed = true
                outStatus.pointee = .haveData
                return inBuffer
            }

            guard error == nil, outBuffer.frameLength > 0, let channelData = outBuffer.floatChannelData?[0] else {
                return nil
            }
            let count = Int(outBuffer.frameLength)
            let slice = UnsafeBufferPointer(start: channelData, count: count)
            let remainingBudget = Self.maxCaptureSamples - s.samples.count
            if remainingBudget > 0 {
                let appendCount = min(count, remainingBudget)
                s.samples.append(contentsOf: UnsafeBufferPointer(start: channelData, count: appendCount))
            }

            var blockPeak: Float = 0
            vDSP_maxmgv(channelData, 1, &blockPeak, vDSP_Length(count))
            if blockPeak > s.peakLevel { s.peakLevel = blockPeak }

            let now = ContinuousClock.now
            if now - s.lastMeterUpdate >= .milliseconds(33), let handler = s.levelHandler {
                s.lastMeterUpdate = now
                let bands = Self.computeVisualBands(slice: slice, bandCount: 12)
                return (handler, bands)
            }
            return nil
        }

        if let meterUpdate {
            meterUpdate.handler(meterUpdate.bands)
        }
    }

    /// Detaches state under the mutex so `AVAudioEngine.stop()` / `removeTap()` run outside the lock without deadlocking in-flight tap callbacks.
    private static func detachSessionLocked(_ s: inout CaptureState) -> (AVAudioEngine?, NSObjectProtocol?) {
        s.isCapturing = false
        s.levelHandler = nil
        let engine = s.engine
        let observer = s.configObserver
        s.configObserver = nil
        s.engine = nil
        s.inputFormat = nil
        s.converter = nil
        s.reusableInBuffer = nil
        s.reusableOutBuffer = nil
        return (engine, observer)
    }

    private static func stopDetachedEngine(_ engine: AVAudioEngine?, observer: NSObjectProtocol?) {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            engine.reset()
        }
    }

    @concurrent
    public static func writeWAVAsync(samples: [Float], to url: URL) async throws {
        try writeWAV(samples: samples, to: url)
    }

    @concurrent
    public static func writeCompressedClipAsync(samples: [Float], to url: URL) async throws {
        try writeCompressedClip(samples: samples, to: url)
    }

    /// Writes 16 kHz mono Float32 samples as compact 32 kbps AAC (.m4a), cutting clip disk usage by ~90%.
    public static func writeCompressedClip(samples: [Float], to url: URL) throws {
        guard let buffer = make16kMonoPCMBuffer(from: samples) else { return }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 32_000,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Writes 16 kHz mono Float32 samples as a 16-bit PCM WAV file.
    public static func writeWAV(samples: [Float], to url: URL) throws {
        guard let buffer = make16kMonoPCMBuffer(from: samples) else { return }
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        try file.write(from: buffer)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func make16kMonoPCMBuffer(from samples: [Float]) -> AVAudioPCMBuffer? {
        guard !samples.isEmpty,
              let floatFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: floatFormat, frameCapacity: AVAudioFrameCount(samples.count)),
              let ch = buffer.floatChannelData?[0] else {
            return nil
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { ptr in
            if let base = ptr.baseAddress {
                ch.update(from: base, count: samples.count)
            }
        }
        return buffer
    }
}
