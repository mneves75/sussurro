import Accelerate
import AVFoundation
#if os(macOS)
import CoreAudio
#endif
import Foundation
import Synchronization

public enum AudioCaptureError: LocalizedError {
    case alreadyRecording
    case notRecording
    case invalidInputFormat
    case converterInitFailed
    case pinnedDeviceUnavailable
    case retirementInProgress

    public var errorDescription: String? {
        switch self {
        case .alreadyRecording: String(localized: "Audio capture is already active.")
        case .notRecording: String(localized: "Audio capture is not active.")
        case .invalidInputFormat: String(localized: "Selected microphone has an invalid audio format (0 Hz or 0 channels).")
        case .converterInitFailed: String(localized: "Failed to initialize 16 kHz mono audio converter.")
        case .pinnedDeviceUnavailable: String(localized: "The pinned microphone is disconnected. Choose another microphone in Settings → Audio.")
        case .retirementInProgress: String(localized: "Previous audio session is still shutting down. Please try again.")
        }
    }
}

public struct CapturedAudio: Sendable {
    public let samples: [Float]
    public let durationSeconds: Double
    public let peakLevel: Float
}

public enum MicCaptureQuality: Equatable, Sendable {
    case speech
    case shortTap
    case sustainedDigitalSilence
}

extension AudioCaptureEngine {
    /// Distinguishes accidental short taps from sustained digital silence (muted mic / wrong input device).
    public static func classifyCapture(durationSeconds: Double, peakLevel: Float) -> MicCaptureQuality {
        if durationSeconds < 0.35 {
            return .shortTap
        }
        if durationSeconds >= 0.8 && peakLevel < 0.0005 {
            return .sustainedDigitalSilence
        }
        if peakLevel < 0.0025 {
            return .shortTap
        }
        return .speech
    }
}

/// Each observer owns its own counter. Stop must see an unresolved route change even
/// before the configuration queue has had a chance to inspect the hardware.
final class CaptureInputRoute: Sendable {
    private let uid: String?
    private let onInterruption: @Sendable () -> Void
    private let pending = Mutex(0)

    init(uid: String?, onInterruption: @escaping @Sendable () -> Void) {
        self.uid = uid
        self.onInterruption = onInterruption
    }

    var isChanging: Bool { pending.withLock { $0 > 0 } }
    func beginChange() { pending.withLock { $0 += 1 } }

    func isOriginalInput(_ currentUID: String?) -> Bool {
        guard let uid, !uid.isEmpty else { return false }
        return uid == currentUID
    }

    func didResume() { pending.withLock { $0 -= 1 } }

    func interruptIfUnresolved() {
        if isChanging { onInterruption() }
    }
}

/// Captures microphone audio strictly on demand so Bluetooth headphones stay in A2DP when idle.
public final class AudioCaptureEngine: Sendable {
    public static let maxCaptureSamples = 16_000 * 60 * 30 // 30 minutes max (~115 MB Float32)

    private struct CaptureState {
        // AVAudioEngine / AVAudioConverter are confined strictly inside Synchronization.Mutex; never leaked outside.
        var engine: AVAudioEngine?
        var inputFormat: AVAudioFormat?
        var normalizedInputFormat: AVAudioFormat?
        var converter: AVAudioConverter?
        var reusableInBuffer: AVAudioPCMBuffer?
        var reusableOutBuffer: AVAudioPCMBuffer?
        var samples: [Float] = []
        var peakLevel: Float = 0
        /// When set, the tap keeps only the newest N samples (warm idle pre-roll) instead of the whole session.
        var idleRetentionLimit: Int?
        var isCapturing = false
        var receivedFirstPCM = false
        var lastMeterUpdate = ContinuousClock.now
        var levelHandler: (@Sendable ([Float]) -> Void)?
        var firstPCMHandler: (@Sendable () -> Void)?
        var configObserver: NSObjectProtocol?
        var inputRoute: CaptureInputRoute?
        var lifecycle = AudioCaptureLifecycleMachine()
    }

    public struct SendableTapChunk: Sendable {
        /// Planar channel-major Float32 samples: `[ch0_frame0..ch0_frameN, ch1_frame0..ch1_frameN]`.
        public let data: [Float]
        public let frameLength: Int
        public let channelCount: Int
        public let sampleRate: Double
    }

    private let state = Mutex(CaptureState())
    /// Single recycled planar Float32 scratch buffer swapped in/out around each tap so steady-state
    /// hardware callbacks do zero heap allocations while staying 100% Swift 6 region-isolated.
    private let tapScratch = Mutex<[Float]>([])
    private let configQueue = DispatchQueue(label: "dev.mneves.Sussurro.audioConfig", qos: .userInitiated)
    private let retirementDrain = AudioEngineRetirementDrain()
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
        if let observer = tornDown.1 {
            NotificationCenter.default.removeObserver(observer)
        }
        if let engine = tornDown.0 {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            engine.reset()
        }
    }

    public var hasPendingRetirements: Bool {
        state.withLock { $0.lifecycle.pendingRetirements > 0 }
    }

    /// Waits for any off-main `AVAudioEngine` retirement in flight before constructing a new engine.
    public func prepareForNextCapture() async {
        _ = await retirementDrain.waitForPendingRetirements()
        state.withLock { s in
            while s.lifecycle.pendingRetirements > 0 {
                s.lifecycle.apply(.completeOneRetirement)
            }
        }
    }

    public func start(
        pinnedDeviceUID: String?,
        onFirstPCM: (@Sendable () -> Void)? = nil,
        onInterruption: (@Sendable () -> Void)? = nil,
        onLevels: @escaping @Sendable ([Float]) -> Void
    ) throws {
        // A tuple, not an enum payload: Swift 6.3 cannot prove an engine bound from an enum pattern is disconnected.
        var startError: (any Error)?
        let detachedOnFailure: (AVAudioEngine?, NSObjectProtocol?) = state.withLock { s in
            guard !s.isCapturing else {
                startError = AudioCaptureError.alreadyRecording
                return (nil, nil)
            }
            guard s.lifecycle.phase == .idle, s.lifecycle.pendingRetirements == 0 else {
                startError = AudioCaptureError.retirementInProgress
                return (nil, nil)
            }

            let newEngine = AVAudioEngine()
            s.engine = newEngine
            s.lifecycle.apply(.startCapture)

            do {
                #if os(iOS)
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(
                    .playAndRecord,
                    mode: .measurement,
                    options: [.allowBluetoothHFP, .defaultToSpeaker]
                )
                try session.setActive(true)
                #endif

                let inputNode = newEngine.inputNode

                #if os(macOS)
                if let uid = pinnedDeviceUID {
                    guard let devID = AudioDeviceManager.deviceID(forUID: uid),
                          AudioDeviceManager.isDeviceAlive(deviceID: devID),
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
                #else
                _ = pinnedDeviceUID
                #endif

                s.samples.removeAll(keepingCapacity: true)
                s.samples.reserveCapacity(16_000 * 30)
                s.peakLevel = 0
                s.receivedFirstPCM = false
                s.firstPCMHandler = onFirstPCM
                s.levelHandler = onLevels
                s.lastMeterUpdate = ContinuousClock.now

                try installTapAndConfigureLocked(&s, on: newEngine)

                if let observer = s.configObserver {
                    NotificationCenter.default.removeObserver(observer)
                }
                #if os(macOS)
                let route = onInterruption.map {
                    CaptureInputRoute(uid: pinnedDeviceUID ?? Self.inputUID(newEngine), onInterruption: $0)
                }
                #else
                let route: CaptureInputRoute? = nil
                #endif
                s.inputRoute = route
                s.configObserver = NotificationCenter.default.addObserver(
                    forName: .AVAudioEngineConfigurationChange,
                    object: newEngine,
                    queue: nil
                ) { [weak self] _ in
                    route?.beginChange()
                    self?.configQueue.async { [weak self] in
                        self?.handleConfigurationChange(route: route)
                    }
                }

                try newEngine.start()
                s.isCapturing = true
                assert(s.lifecycle.holdsAllInvariants)
                return (nil, nil)
            } catch {
                startError = error
                let detached = Self.detachSessionLocked(&s)
                s.samples.removeAll(keepingCapacity: false)
                s.peakLevel = 0
                assert(s.lifecycle.holdsAllInvariants)
                return detached
            }
        }

        scheduleRetirement(engine: detachedOnFailure.0, observer: detachedOnFailure.1)
        if let startError { throw startError }
    }

    /// Drops every buffered sample and the peak level without touching the running engine.
    /// A warm session calls this when a dictation starts or is cancelled so ambient audio captured while idle never reaches transcription.
    public func discardBufferedSamples() {
        state.withLock { s in
            s.samples.removeAll(keepingCapacity: true)
            s.peakLevel = 0
            s.lifecycle.apply(.discardBufferedSamples)
            if s.lifecycle.phase == .warmIdle {
                s.lifecycle.apply(.promoteWarmToCapture)
            }
            assert(s.lifecycle.holdsAllInvariants)
        }
    }

    /// Bounds the buffer to the newest `maxSamples` (16 kHz) while idle-warm; `nil` restores full-session retention.
    public func setIdleRetentionLimit(_ maxSamples: Int?) {
        state.withLock { s in
            s.idleRetentionLimit = maxSamples.map { max(0, $0) }
            if maxSamples != nil {
                s.lifecycle.apply(.enableWarmIdleLimit)
            } else if s.lifecycle.phase == .warmIdle {
                s.lifecycle.apply(.promoteWarmToCapture)
            }
            Self.applyIdleLimit(&s)
            assert(s.lifecycle.holdsAllInvariants)
        }
    }

    /// Test seam: feeds already-converted 16 kHz mono samples through the same append path as the tap.
    func ingestConvertedSamplesForTesting(_ samples: [Float]) {
        state.withLock { s in
            samples.withUnsafeBufferPointer { Self.appendConverted($0, into: &s) }
        }
    }

    private static func appendConverted(_ slice: UnsafeBufferPointer<Float>, into s: inout CaptureState) {
        let remainingBudget = maxCaptureSamples - s.samples.count
        if remainingBudget > 0 {
            s.samples.append(contentsOf: UnsafeBufferPointer(rebasing: slice.prefix(remainingBudget)))
        }
        applyIdleLimit(&s)
        var blockPeak: Float = 0
        if let base = slice.baseAddress, slice.count > 0 {
            vDSP_maxmgv(base, 1, &blockPeak, vDSP_Length(slice.count))
        }
        if blockPeak > s.peakLevel { s.peakLevel = blockPeak }
        if s.lifecycle.phase == .capturing || s.lifecycle.phase == .warmIdle {
            s.lifecycle.apply(.appendSamples)
        }
    }

    private static func applyIdleLimit(_ s: inout CaptureState) {
        if let limit = s.idleRetentionLimit, s.samples.count > limit {
            s.samples.removeFirst(s.samples.count - limit)
        }
    }

    public func snapshotSamples() -> [Float] {
        state.withLock { $0.samples }
    }

    /// Copy only the newest 15 seconds so the next tap can append without cloning the full recording.
    func previewSamples(after previousCount: Int) -> (count: Int, samples: [Float])? {
        state.withLock { state in
            let count = state.samples.count
            guard count >= 8_000, count > previousCount else { return nil }
            return state.samples.withUnsafeBufferPointer { buffer in
                (count, Array(buffer.suffix(240_000)))
            }
        }
    }

    /// Waits briefly (`maxDrainMs`, cancellable in 30 ms steps) for trailing hardware audio frames before stopping capture.
    @MainActor
    public func stopWithTailDrain(maxDrainMs: Int = 120) async -> CapturedAudio {
        let clampedMs = max(0, min(maxDrainMs, 300))
        if clampedMs > 0 {
            let steps = max(1, clampedMs / 30)
            for _ in 0..<steps {
                if Task.isCancelled { break }
                // A same-device restart briefly disables the tap. Give its handler
                // the rest of the existing drain budget to confirm the route.
                let (capturing, route) = state.withLock { ($0.isCapturing, $0.inputRoute) }
                if !capturing, route?.isChanging != true { break }
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
        guard !Task.isCancelled else {
            return CapturedAudio(samples: [], durationSeconds: 0, peakLevel: 0)
        }
        return stop()
    }

    public func stop() -> CapturedAudio {
        let (tornDown, captured, peak, route) = state.withLock { s -> ((AVAudioEngine?, NSObjectProtocol?), [Float], Float, CaptureInputRoute?) in
            let route = s.inputRoute
            let detached = Self.detachSessionLocked(&s)
            let captured = s.samples
            let peak = s.peakLevel
            s.samples.removeAll(keepingCapacity: false)
            s.peakLevel = 0
            return (detached, captured, peak, route)
        }
        route?.interruptIfUnresolved()
        scheduleRetirement(engine: tornDown.0, observer: tornDown.1)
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
        scheduleRetirement(engine: tornDown.0, observer: tornDown.1)
    }

    /// Extracts planar normalized Float32 channel data from Float32, Float64, Int16, or Int32 buffers (planar or interleaved).
    public static func extractNormalizedChunk(from src: AVAudioPCMBuffer) -> SendableTapChunk? {
        let frames = Int(src.frameLength)
        let channels = Int(src.format.channelCount)
        let sampleRate = src.format.sampleRate
        guard frames > 0, channels > 0, sampleRate > 0 else { return nil }

        var planar = [Float](repeating: 0, count: frames * channels)
        let ok = planar.withUnsafeMutableBufferPointer { dst -> Bool in
            guard let base = dst.baseAddress else { return false }
            return normalizeIntoPlanarBuffer(from: src, frames: frames, channels: channels) { ch in
                base.advanced(by: ch * frames)
            }
        }
        guard ok else { return nil }
        return SendableTapChunk(data: planar, frameLength: frames, channelCount: channels, sampleRate: sampleRate)
    }

    /// Vectorized normalization from any supported hardware PCM format directly into caller-owned planar Float32 channel pointers.
    private static func normalizeIntoPlanarBuffer(
        from src: AVAudioPCMBuffer,
        frames: Int,
        channels: Int,
        channelPointer: (Int) -> UnsafeMutablePointer<Float>
    ) -> Bool {
        let isInterleaved = src.format.isInterleaved
        let vLen = vDSP_Length(frames)

        switch src.format.commonFormat {
        case .pcmFormatFloat32:
            if !isInterleaved, let chData = src.floatChannelData {
                for ch in 0..<channels {
                    channelPointer(ch).update(from: chData[ch], count: frames)
                }
                return true
            }
            if isInterleaved, let mData = src.audioBufferList.pointee.mBuffers.mData {
                let raw = mData.assumingMemoryBound(to: Float.self)
                let stride = vDSP_Stride(channels)
                var one: Float = 1.0
                for ch in 0..<channels {
                    vDSP_vsmul(raw.advanced(by: ch), stride, &one, channelPointer(ch), 1, vLen)
                }
                return true
            }

        case .pcmFormatFloat64:
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: src.audioBufferList))
            if isInterleaved, let firstData = list.first?.mData {
                let raw = firstData.assumingMemoryBound(to: Double.self)
                let stride = vDSP_Stride(channels)
                for ch in 0..<channels {
                    vDSP_vdpsp(raw.advanced(by: ch), stride, channelPointer(ch), 1, vLen)
                }
                return true
            } else if list.count >= channels {
                for ch in 0..<channels {
                    guard let ptr = list[ch].mData?.assumingMemoryBound(to: Double.self) else { return false }
                    vDSP_vdpsp(ptr, 1, channelPointer(ch), 1, vLen)
                }
                return true
            }

        case .pcmFormatInt16:
            var scale: Float = 1.0 / 32_768.0
            if !isInterleaved, let chData = src.int16ChannelData {
                for ch in 0..<channels {
                    let dst = channelPointer(ch)
                    vDSP_vflt16(chData[ch], 1, dst, 1, vLen)
                    vDSP_vsmul(dst, 1, &scale, dst, 1, vLen)
                }
                return true
            }
            if isInterleaved, let mData = src.audioBufferList.pointee.mBuffers.mData {
                let raw = mData.assumingMemoryBound(to: Int16.self)
                let stride = vDSP_Stride(channels)
                for ch in 0..<channels {
                    let dst = channelPointer(ch)
                    vDSP_vflt16(raw.advanced(by: ch), stride, dst, 1, vLen)
                    vDSP_vsmul(dst, 1, &scale, dst, 1, vLen)
                }
                return true
            }

        case .pcmFormatInt32:
            var scale: Float = 1.0 / 2_147_483_648.0
            if !isInterleaved, let chData = src.int32ChannelData {
                for ch in 0..<channels {
                    let dst = channelPointer(ch)
                    vDSP_vflt32(chData[ch], 1, dst, 1, vLen)
                    vDSP_vsmul(dst, 1, &scale, dst, 1, vLen)
                }
                return true
            }
            if isInterleaved, let mData = src.audioBufferList.pointee.mBuffers.mData {
                let raw = mData.assumingMemoryBound(to: Int32.self)
                let stride = vDSP_Stride(channels)
                for ch in 0..<channels {
                    let dst = channelPointer(ch)
                    vDSP_vflt32(raw.advanced(by: ch), stride, dst, 1, vLen)
                    vDSP_vsmul(dst, 1, &scale, dst, 1, vLen)
                }
                return true
            }

        default:
            break
        }

        return false
    }

    /// Direct, testable converter entry point used by format-resilience tests for Int16/Int32/Float32/Float64 hardware buffers.
    public static func convertBufferTo16kMono(_ src: AVAudioPCMBuffer) throws -> [Float] {
        guard let chunk = extractNormalizedChunk(from: src) else {
            throw AudioCaptureError.invalidInputFormat
        }
        guard let normalizedFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: chunk.sampleRate,
            channels: AVAudioChannelCount(chunk.channelCount),
            interleaved: false
        ),
        let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000,
            channels: 1,
            interleaved: false
        ),
        let converter = AVAudioConverter(from: normalizedFormat, to: targetFormat) else {
            throw AudioCaptureError.converterInitFailed
        }
        converter.downmix = true

        let frames = AVAudioFrameCount(chunk.frameLength)
        guard let inBuffer = AVAudioPCMBuffer(pcmFormat: normalizedFormat, frameCapacity: frames) else {
            throw AudioCaptureError.converterInitFailed
        }
        inBuffer.frameLength = frames
        if let dstData = inBuffer.floatChannelData {
            chunk.data.withUnsafeBufferPointer { srcPtr in
                guard let base = srcPtr.baseAddress else { return }
                for ch in 0..<chunk.channelCount {
                    dstData[ch].update(from: base.advanced(by: ch * chunk.frameLength), count: chunk.frameLength)
                }
            }
        }

        let ratio = 16_000.0 / max(chunk.sampleRate, 1.0)
        let neededFrames = AVAudioFrameCount(Double(chunk.frameLength) * ratio) + 128
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: neededFrames) else {
            throw AudioCaptureError.converterInitFailed
        }

        var fed = false
        var convError: NSError?
        converter.convert(to: outBuffer, error: &convError) { _, outStatus in
            if fed {
                outStatus.pointee = .endOfStream
                return nil
            }
            fed = true
            outStatus.pointee = .haveData
            return inBuffer
        }
        if let convError { throw convError }
        guard outBuffer.frameLength > 0, let channelData = outBuffer.floatChannelData?[0] else {
            return []
        }
        return Array(UnsafeBufferPointer(start: channelData, count: Int(outBuffer.frameLength)))
    }

    /// Computes log-compressed visual energy bands from 16 kHz mono samples.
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
        guard hwFormat.sampleRate > 0, hwFormat.channelCount > 0,
              let normalizedFormat = AVAudioFormat(
                  commonFormat: .pcmFormatFloat32,
                  sampleRate: hwFormat.sampleRate,
                  channels: hwFormat.channelCount,
                  interleaved: false
              ) else {
            throw AudioCaptureError.invalidInputFormat
        }
        guard let conv = AVAudioConverter(from: normalizedFormat, to: targetFormat) else {
            throw AudioCaptureError.converterInitFailed
        }
        conv.downmix = true
        s.inputFormat = hwFormat
        s.normalizedInputFormat = normalizedFormat
        s.converter = conv

        let ratio = targetFormat.sampleRate / max(hwFormat.sampleRate, 1.0)
        let cap = AVAudioFrameCount(max(512, Int(4096.0 * ratio) + 128))
        s.reusableInBuffer = AVAudioPCMBuffer(pcmFormat: normalizedFormat, frameCapacity: 4096)
        s.reusableOutBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: cap)

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: hwFormat) { [weak self] buffer, _ in
            self?.processTapBuffer(buffer)
        }
    }

    #if os(macOS)
    private static func inputUID(_ engine: AVAudioEngine) -> String? {
        guard let unit = engine.inputNode.audioUnit else { return nil }
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global,
                                   0, &device, &size) == noErr,
              AudioDeviceManager.isDeviceAlive(deviceID: device) else { return nil }
        return AudioDeviceManager.deviceUID(deviceID: device)
    }
    #endif

    private func handleConfigurationChange(route: CaptureInputRoute?) {
        // Pause tap callbacks and extract engine reference outside the lock before calling removeTap (prevents tap-drain deadlock).
        let engineToReconfigure = state.withLock { s -> AVAudioEngine? in
            guard s.inputRoute === route, s.isCapturing, let eng = s.engine else { return nil }
            s.isCapturing = false
            return eng
        }
        guard let eng = engineToReconfigure else { return }
        #if os(macOS)
        if let route, !route.isOriginalInput(Self.inputUID(eng)) {
            route.interruptIfUnresolved()
            return
        }
        if let route, eng.isRunning {
            let format = eng.inputNode.outputFormat(forBus: 0)
            let unchanged = state.withLock { s in
                guard s.engine === eng, s.inputFormat == format else { return false }
                route.didResume()
                s.isCapturing = true
                return true
            }
            if unchanged { return }
        }
        #endif
        eng.inputNode.removeTap(onBus: 0)

        var failed = false
        let detachedOnFailure: (AVAudioEngine?, NSObjectProtocol?) = state.withLock { s in
            guard s.engine === eng else { return (nil, nil) }
            do {
                try installTapAndConfigureLocked(&s, on: eng)
                if !eng.isRunning {
                    try eng.start()
                }
                #if os(macOS)
                if let route, !route.isOriginalInput(Self.inputUID(eng)) {
                    throw AudioCaptureError.pinnedDeviceUnavailable
                }
                #endif
                route?.didResume()
                s.isCapturing = true
                return (nil, nil)
            } catch {
                if route != nil {
                    failed = true
                    return (nil, nil)
                }
                return Self.detachSessionLocked(&s)
            }
        }
        if failed { route?.interruptIfUnresolved() }
        scheduleRetirement(engine: detachedOnFailure.0, observer: detachedOnFailure.1)
    }

    /// Zero-allocation steady-state tap callback: reuses a single swapped planar buffer outside the lock
    /// so Swift 6 region isolation never merges the CoreAudio `AVAudioPCMBuffer` into `CaptureState`.
    private func processTapBuffer(_ buffer: AVAudioPCMBuffer) {
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        let sampleRate = buffer.format.sampleRate
        guard frames > 0, channels > 0, sampleRate > 0 else { return }

        let needed = frames * channels
        var planar = tapScratch.withLock { pool -> [Float] in
            var buf: [Float] = []
            swap(&buf, &pool)
            return buf
        }
        defer {
            tapScratch.withLock { pool in
                if pool.count < planar.count {
                    swap(&pool, &planar)
                }
            }
        }
        if planar.count < needed {
            planar = [Float](repeating: 0, count: needed)
        }
        let ok = planar.withUnsafeMutableBufferPointer { dst -> Bool in
            guard let base = dst.baseAddress else { return false }
            return Self.normalizeIntoPlanarBuffer(from: buffer, frames: frames, channels: channels) { ch in
                base.advanced(by: ch * frames)
            }
        }
        guard ok else { return }

        let callbacks: (
            meter: (@Sendable ([Float]) -> Void, [Float])?,
            firstPCM: (@Sendable () -> Void)?
        ) = state.withLock { s in
            guard s.isCapturing, s.inputRoute?.isChanging != true,
                  let converter = s.converter, let normalizedFormat = s.normalizedInputFormat else {
                return (nil, nil)
            }
            let frameCount = AVAudioFrameCount(frames)
            let inBuffer: AVAudioPCMBuffer
            if let cachedIn = s.reusableInBuffer,
               cachedIn.format.channelCount == normalizedFormat.channelCount,
               cachedIn.frameCapacity >= frameCount {
                cachedIn.frameLength = frameCount
                inBuffer = cachedIn
            } else {
                guard let freshIn = AVAudioPCMBuffer(pcmFormat: normalizedFormat, frameCapacity: max(frameCount, 1024)) else {
                    return (nil, nil)
                }
                freshIn.frameLength = frameCount
                s.reusableInBuffer = freshIn
                inBuffer = freshIn
            }
            if let dstData = inBuffer.floatChannelData {
                let copyChannels = min(Int(normalizedFormat.channelCount), channels)
                planar.withUnsafeBufferPointer { srcPtr in
                    guard let base = srcPtr.baseAddress else { return }
                    for ch in 0..<copyChannels {
                        dstData[ch].update(from: base.advanced(by: ch * frames), count: frames)
                    }
                }
            }

            let ratio = targetFormat.sampleRate / max(normalizedFormat.sampleRate, 1.0)
            let neededFrames = AVAudioFrameCount(Double(frameCount) * ratio) + 64
            let outBuffer: AVAudioPCMBuffer
            if let cached = s.reusableOutBuffer, cached.frameCapacity >= neededFrames {
                cached.frameLength = 0
                outBuffer = cached
            } else {
                guard let fresh = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: max(neededFrames, 256)) else {
                    return (nil, nil)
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
                return (nil, nil)
            }
            let count = Int(outBuffer.frameLength)
            let slice = UnsafeBufferPointer(start: channelData, count: count)
            Self.appendConverted(slice, into: &s)

            var firstPCMCallback: (@Sendable () -> Void)?
            if !s.receivedFirstPCM {
                s.receivedFirstPCM = true
                firstPCMCallback = s.firstPCMHandler
                s.firstPCMHandler = nil
            }

            var meterPair: (@Sendable ([Float]) -> Void, [Float])?
            let now = ContinuousClock.now
            if now - s.lastMeterUpdate >= .milliseconds(33), let handler = s.levelHandler {
                s.lastMeterUpdate = now
                let bands = Self.computeVisualBands(slice: slice, bandCount: 12)
                meterPair = (handler, bands)
            }
            return (meterPair, firstPCMCallback)
        }

        if let firstPCM = callbacks.firstPCM {
            firstPCM()
        }
        if let meter = callbacks.meter {
            meter.0(meter.1)
        }
    }

    /// Detaches state under the mutex so `AVAudioEngine.stop()` / `removeTap()` run outside the lock without deadlocking in-flight tap callbacks.
    private static func detachSessionLocked(_ s: inout CaptureState) -> (AVAudioEngine?, NSObjectProtocol?) {
        s.isCapturing = false
        s.idleRetentionLimit = nil
        s.levelHandler = nil
        s.firstPCMHandler = nil
        let engine = s.engine
        if engine != nil {
            s.lifecycle.apply(.stopOrCancelToDrain)
        }
        let observer = s.configObserver
        s.configObserver = nil
        s.inputRoute = nil
        s.engine = nil
        s.inputFormat = nil
        s.normalizedInputFormat = nil
        s.converter = nil
        s.reusableInBuffer = nil
        s.reusableOutBuffer = nil
        return (engine, observer)
    }

    private func scheduleRetirement(engine: sending AVAudioEngine?, observer: NSObjectProtocol?) {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
        guard let engine else { return }
        let drain = retirementDrain
        drain.markEnqueued()
        let queue = configQueue
        Task(priority: .utility) { [weak self] in
            // A route change may already be removing the tap outside the state lock.
            await withCheckedContinuation { continuation in
                queue.async { continuation.resume() }
            }
            await drain.retire(engine)
            self?.state.withLock { s in
                s.lifecycle.apply(.completeOneRetirement)
                assert(s.lifecycle.holdsAllInvariants)
            }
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
