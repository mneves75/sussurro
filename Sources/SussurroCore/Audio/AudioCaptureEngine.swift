import AVFoundation
import CoreAudio
import Foundation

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
public final class AudioCaptureEngine: @unchecked Sendable {
    private let queue = DispatchQueue(label: "dev.mneves.Sussurro.audioCapture", qos: .userInitiated)
    private var engine: AVAudioEngine?
    private var inputFormat: AVAudioFormat?
    private var converter: AVAudioConverter?
    private let targetFormat: AVAudioFormat
    private var samples: [Float] = []
    private var peakLevel: Float = 0
    private var isCapturing = false
    private var lastMeterUpdate = ContinuousClock.now
    private var levelHandler: (@Sendable ([Float]) -> Void)?
    private var configObserver: NSObjectProtocol?

    public init() {
        self.targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000,
            channels: 1,
            interleaved: false
        )!
    }

    deinit {
        if let configObserver {
            NotificationCenter.default.removeObserver(configObserver)
        }
    }

    public func start(
        pinnedDeviceUID: String?,
        onLevels: @escaping @Sendable ([Float]) -> Void
    ) throws {
        try queue.sync {
            guard !isCapturing else { throw AudioCaptureError.alreadyRecording }

            let newEngine = AVAudioEngine()
            self.engine = newEngine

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

                self.samples.removeAll(keepingCapacity: true)
                self.samples.reserveCapacity(16_000 * 30)
                self.peakLevel = 0
                self.levelHandler = onLevels
                self.lastMeterUpdate = ContinuousClock.now

                try installTapAndConfigureLocked(on: newEngine)

                if let configObserver {
                    NotificationCenter.default.removeObserver(configObserver)
                }
                configObserver = NotificationCenter.default.addObserver(
                    forName: .AVAudioEngineConfigurationChange,
                    object: newEngine,
                    queue: nil
                ) { [weak self] _ in
                    self?.queue.async { [weak self] in
                        self?.handleConfigurationChangeLocked()
                    }
                }

                try newEngine.start()
                self.isCapturing = true
            } catch {
                teardownLocked()
                samples.removeAll(keepingCapacity: false)
                peakLevel = 0
                throw error
            }
        }
    }

    public func snapshotSamples() -> [Float] {
        queue.sync { samples }
    }

    public func stop() -> CapturedAudio {
        queue.sync {
            teardownLocked()
            let captured = samples
            let peak = peakLevel
            samples.removeAll(keepingCapacity: false)
            peakLevel = 0
            return CapturedAudio(
                samples: captured,
                durationSeconds: Double(captured.count) / 16_000.0,
                peakLevel: peak
            )
        }
    }

    public func cancel() {
        queue.sync {
            teardownLocked()
            samples.removeAll(keepingCapacity: false)
            peakLevel = 0
        }
    }

    private func installTapAndConfigureLocked(on eng: AVAudioEngine) throws {
        let inputNode = eng.inputNode
        let hwFormat = inputNode.outputFormat(forBus: 0)
        guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0 else {
            throw AudioCaptureError.invalidInputFormat
        }
        guard let conv = AVAudioConverter(from: hwFormat, to: targetFormat) else {
            throw AudioCaptureError.converterInitFailed
        }
        conv.downmix = true
        self.inputFormat = hwFormat
        self.converter = conv

        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: hwFormat) { [weak self] buffer, _ in
            guard let self, let chunk = Self.extractSendableChannels(buffer) else { return }
            self.queue.async { [weak self] in
                self?.processChunk(chunk)
            }
        }
    }

    private func handleConfigurationChangeLocked() {
        guard isCapturing, let eng = engine else { return }
        do {
            try installTapAndConfigureLocked(on: eng)
            if !eng.isRunning {
                try eng.start()
            }
        } catch {
            teardownLocked()
        }
    }

    private func teardownLocked() {
        isCapturing = false
        levelHandler = nil
        if let configObserver {
            NotificationCenter.default.removeObserver(configObserver)
            self.configObserver = nil
        }
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            engine.reset()
        }
        engine = nil
        inputFormat = nil
        converter = nil
    }

    private struct SendablePCMChunk: Sendable {
        let channels: [[Float]]
        let frameLength: Int
    }

    private func processChunk(_ chunk: SendablePCMChunk) {
        guard isCapturing, let converter, let inputFormat,
              let inputBuffer = Self.makePCMBuffer(from: chunk, format: inputFormat) else { return }
        let ratio = targetFormat.sampleRate / max(inputFormat.sampleRate, 1.0)
        let outFrames = AVAudioFrameCount(Double(inputBuffer.frameLength) * ratio) + 64
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: max(outFrames, 256)) else {
            return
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
            return inputBuffer
        }

        if error == nil, outBuffer.frameLength > 0, let channelData = outBuffer.floatChannelData?[0] {
            let count = Int(outBuffer.frameLength)
            let slice = UnsafeBufferPointer(start: channelData, count: count)
            samples.append(contentsOf: slice)
            for s in slice {
                let a = abs(s)
                if a > peakLevel { peakLevel = a }
            }

            let now = ContinuousClock.now
            if now - lastMeterUpdate >= .milliseconds(33), let handler = levelHandler {
                lastMeterUpdate = now
                let bands = Self.computeVisualBands(slice: slice, bandCount: 12)
                handler(bands)
            }
        }
    }

    private static func extractSendableChannels(_ src: AVAudioPCMBuffer) -> SendablePCMChunk? {
        let count = Int(src.frameLength)
        guard count > 0, let srcData = src.floatChannelData else { return nil }
        let channelCount = Int(src.format.channelCount)
        var channels: [[Float]] = []
        channels.reserveCapacity(channelCount)
        for ch in 0..<channelCount {
            let ptr = UnsafeBufferPointer(start: srcData[ch], count: count)
            channels.append(Array(ptr))
        }
        return SendablePCMChunk(channels: channels, frameLength: count)
    }

    private static func makePCMBuffer(from chunk: SendablePCMChunk, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(chunk.frameLength)
        guard frames > 0,
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let dstData = buf.floatChannelData else { return nil }
        buf.frameLength = frames
        let channelCount = min(Int(format.channelCount), chunk.channels.count)
        for ch in 0..<channelCount {
            chunk.channels[ch].withUnsafeBufferPointer { ptr in
                if let base = ptr.baseAddress {
                    dstData[ch].update(from: base, count: chunk.frameLength)
                }
            }
        }
        return buf
    }

    private static func computeVisualBands(slice: UnsafeBufferPointer<Float>, bandCount: Int) -> [Float] {
        guard !slice.isEmpty, bandCount > 0 else { return [Float](repeating: 0, count: bandCount) }
        let chunkSize = max(1, slice.count / bandCount)
        var bands = [Float](repeating: 0, count: bandCount)
        for b in 0..<bandCount {
            let start = b * chunkSize
            if start >= slice.count { break }
            let end = min(slice.count, start + chunkSize)
            var sumSq: Float = 0
            for i in start..<end {
                let v = slice[i]
                sumSq += v * v
            }
            let rms = sqrt(sumSq / Float(end - start))
            let scaled = min(1.0, max(0.04, log10(1.0 + rms * 28.0) / 1.35))
            bands[b] = scaled
        }
        return bands
    }

    @concurrent
    public static func writeWAVAsync(samples: [Float], to url: URL) async throws {
        try writeWAV(samples: samples, to: url)
    }

    /// Writes 16 kHz mono Float32 samples as a compact 16-bit PCM WAV file for history playback.
    public static func writeWAV(samples: [Float], to url: URL) throws {
        guard !samples.isEmpty else { return }
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let floatFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!
        guard let buffer = AVAudioPCMBuffer(pcmFormat: floatFormat, frameCapacity: AVAudioFrameCount(samples.count)),
              let ch = buffer.floatChannelData?[0] else {
            return
        }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { ptr in
            if let base = ptr.baseAddress {
                ch.update(from: base, count: samples.count)
            }
        }
        try file.write(from: buffer)
    }
}
