import Foundation

/// Deferred startup schedule inspired by Hex's `KeyboardLaunchWork`.
/// Until a keyboard renders its first frame iOS displays an empty box and aborts extensions
/// that block on heavy allocations (WKWebView, spellcheckers, speech frameworks) before drawing.
public enum KeyboardLaunchWork: Sendable {
    /// Delay after first appearance before warming spellchecker and reading supplementary lexicon.
    public static let afterFirstFrame: TimeInterval = 0.3
    /// Delay before optional background pre-warm (`WKWebView` blank container).
    public static let optionalWorkDelay: TimeInterval = 0.6
    /// Delay before auto-starting dictation bar capture.
    public static let autoStartDelay: TimeInterval = 0.8
    /// Minimum available headroom (32 MB) before optional background pre-warm runs.
    public static let optionalHeadroomNeeded: UInt64 = 32 * 1_048_576

    /// Never runs after a memory warning in this process; otherwise requires >= 32 MB headroom
    /// (or `0` when the host platform does not report extension headroom, e.g. simulator/macOS).
    public static func allowsOptionalWork(headroomBytes: UInt64, memoryWarned: Bool) -> Bool {
        guard !memoryWarned else { return false }
        return headroomBytes == 0 || headroomBytes >= optionalHeadroomNeeded
    }
}

/// Extension memory-headroom gates preventing iOS ~65–80 MB Jetsam terminations during
/// WebKit microphone capture and in-keyboard ANE Core ML inference.
public enum KeyboardMemoryBudget: Sendable {
    public static let startCaptureHeadroomBytes: UInt64 = 32 * 1_048_576
    public static let restartCaptureHeadroomBytes: UInt64 = 24 * 1_048_576
    public static let coreMLTranscriptionHeadroomBytes: UInt64 = 28 * 1_048_576
    public static let kirinkiTranscriptionHeadroomBytes: UInt64 = 16 * 1_048_576
    public static let maxCoreMLAudioSeconds: Double = 35.0
    public static let maxKirinkiAudioSeconds: Double = 60.0
    public static let maxInKeyboardRecordingSeconds: Double = 90.0
    public static let maxInKeyboardSampleCount: Int = Int(maxInKeyboardRecordingSeconds * 16_000)
    public static let reloadAfterWarningCooldown: TimeInterval = 300.0

    /// Explicit user dictation start checks live headroom (`32 MB` cold, `24 MB` warm capture).
    /// When `memoryWarned` is set and the capture container is not warm, requires full cold headroom.
    public static func allowsCaptureStart(
        headroomBytes: UInt64,
        isWarmCapture: Bool,
        memoryWarned: Bool
    ) -> Bool {
        let effectiveWarm = isWarmCapture && !memoryWarned
        let needed = effectiveWarm ? restartCaptureHeadroomBytes : startCaptureHeadroomBytes
        return headroomBytes == 0 || headroomBytes >= needed
    }

    /// Gates in-keyboard `CohereCoreMLActor` transcription so Core ML only runs within safe
    /// duration (`<= 35s`), outside the post-warning cooldown, and with >= 28 MB headroom.
    public static func allowsCoreMLTranscription(
        headroomBytes: UInt64,
        memoryWarned: Bool,
        memoryWarnedAgo: TimeInterval?,
        audioSeconds: Double
    ) -> Bool {
        if memoryWarned {
            return false
        }
        if let ago = memoryWarnedAgo, ago < reloadAfterWarningCooldown {
            return false
        }
        guard audioSeconds > 0, audioSeconds <= maxCoreMLAudioSeconds else {
            return false
        }
        if headroomBytes > 0 && headroomBytes < coreMLTranscriptionHeadroomBytes {
            return false
        }
        return true
    }

    /// Gates in-keyboard `KirinkiCoreMLActor` transcription (~27.3 MB peak `phys_footprint`).
    public static func allowsKirinkiTranscription(
        headroomBytes: UInt64,
        memoryWarned: Bool,
        memoryWarnedAgo: TimeInterval?,
        audioSeconds: Double
    ) -> Bool {
        if memoryWarned {
            return false
        }
        if let ago = memoryWarnedAgo, ago < reloadAfterWarningCooldown {
            return false
        }
        guard audioSeconds > 0, audioSeconds <= maxKirinkiAudioSeconds else {
            return false
        }
        if headroomBytes > 0 && headroomBytes < kirinkiTranscriptionHeadroomBytes {
            return false
        }
        return true
    }
}

/// Single-shared-`WKWebView` ownership state machine preventing multiple `KeyboardViewController`
/// instances in the same extension process from leaking or overlapping capture transports.
/// Aligned 1:1 with `Specs/KeyboardCaptureOwnership.tla`.
public struct KeyboardCaptureOwnership: Equatable, Sendable {
    public struct TraceObservation: Encodable, Equatable, Sendable {
        public let owner: Int
        public let isCapturing: Bool
    }

    public struct TraceStep: Encodable, Equatable, Sendable {
        public let action: String?
        public let state: TraceObservation
    }

    public private(set) var owner: Int?
    public private(set) var isCapturing: Bool = false
    public var trace: [TraceStep] = []

    public init(owner: Int? = nil, isCapturing: Bool = false, recordTrace: Bool = false) {
        self.owner = owner
        self.isCapturing = isCapturing
        if recordTrace {
            trace.append(TraceStep(action: nil, state: observation))
        }
    }

    public var observation: TraceObservation {
        TraceObservation(owner: owner ?? 0, isCapturing: isCapturing)
    }

    public var holdsAllInvariants: Bool {
        !isCapturing || owner != nil
    }

    public func canAcquire(by id: Int) -> Bool {
        owner == nil || owner == id || !isCapturing
    }

    @discardableResult
    public mutating func acquireIdle(by id: Int, recordTrace: Bool = false) -> Bool {
        guard !isCapturing else { return false }
        owner = id
        if recordTrace { trace.append(TraceStep(action: "AcquireIdle", state: observation)) }
        return true
    }

    @discardableResult
    public mutating func beginCapture(by id: Int, recordTrace: Bool = false) -> Bool {
        guard canAcquire(by: id) else { return false }
        owner = id
        isCapturing = true
        if recordTrace { trace.append(TraceStep(action: "BeginCapture", state: observation)) }
        return true
    }

    public mutating func endCapture(by id: Int, recordTrace: Bool = false) {
        guard owner == id else { return }
        isCapturing = false
        if recordTrace { trace.append(TraceStep(action: "EndCapture", state: observation)) }
    }

    /// Parks the shared capture when `id` owns it (or nobody does), allowing detachment without teardown.
    @discardableResult
    public mutating func park(by id: Int, recordTrace: Bool = false) -> Bool {
        guard owner == nil || owner == id else { return false }
        owner = nil
        isCapturing = false
        if recordTrace { trace.append(TraceStep(action: "Park", state: observation)) }
        return true
    }

    /// Allows memory-warning eviction whenever no active capture is holding the microphone.
    @discardableResult
    public mutating func evictForMemoryWarning(by id: Int, recordTrace: Bool = false) -> Bool {
        guard !isCapturing else { return false }
        owner = nil
        isCapturing = false
        if recordTrace { trace.append(TraceStep(action: "EvictForMemoryWarning", state: observation)) }
        return true
    }

    @discardableResult
    public mutating func ownerDidDeinit(_ id: Int, recordTrace: Bool = false) -> Bool {
        guard owner == id else { return false }
        owner = nil
        isCapturing = false
        if recordTrace { trace.append(TraceStep(action: "OwnerDidDeinit", state: observation)) }
        return true
    }

    @discardableResult
    public mutating func dropTerminated(by id: Int?, recordTrace: Bool = false) -> Bool {
        guard id == nil || owner == nil || owner == id else { return false }
        owner = nil
        isCapturing = false
        if recordTrace { trace.append(TraceStep(action: "DropTerminated", state: observation)) }
        return true
    }
}

/// Actor-isolated append-only PCM WAL writer keeping a cached open `FileHandle` per active job
/// so 64 ms audio chunks never contend on file open/seek/close on `@MainActor`.
public actor KeyboardWALWriter {
    private let wal: AudioCaptureWAL
    private var openHandles: [String: FileHandle] = [:]

    public init(wal: AudioCaptureWAL) {
        self.wal = wal
    }

    public func append(samples: [Float], jobID: String) throws {
        guard !samples.isEmpty, let url = wal.fileURL(for: jobID) else { return }
        let handle = try openHandles[jobID] ?? wal.openWriter(at: url)
        openHandles[jobID] = handle
        try samples.withUnsafeBytes { try handle.write(contentsOf: $0) }
    }

    public func finish(jobID: String) {
        if let handle = openHandles.removeValue(forKey: jobID) {
            wal.closeWriter(handle)
        }
    }

    public func discard(jobID: String) {
        wal.discard(jobID: jobID)
        finish(jobID: jobID)
    }

    public func readSamples(jobID: String) throws -> [Float] {
        finish(jobID: jobID)
        return try wal.readSamples(jobID: jobID)
    }
}

/// Safe Objective-C accessors for `UITextDocumentProxy` properties whose ObjC headers declare them
/// non-null even though UIKit returns `nil` before a field connects or during host transitions.
public enum KeyboardDocumentProxySafety: Sendable {
    /// Reads `UITextDocumentProxy.documentIdentifier` via ObjC KVC so a runtime `nil` returns `nil`
    /// instead of trapping inside `UUID._unconditionallyBridgeFromObjectiveC(_:)`.
    public static func documentIdentifier(of proxy: AnyObject) -> UUID? {
        guard let object = proxy as? NSObject,
              object.responds(to: NSSelectorFromString("documentIdentifier")) else {
            return nil
        }
        return object.value(forKey: "documentIdentifier") as? UUID
    }
}

/// WebKit media-capture capability probe reported by the blank keyboard capture page.
/// iOS Lockdown Mode disables `getUserMedia` and/or `AudioContext` inside extensions.
public struct KeyboardWebCaptureCapability: Equatable, Sendable {
    public let hasGetUserMedia: Bool
    public let hasAudioContext: Bool

    public init(hasGetUserMedia: Bool, hasAudioContext: Bool) {
        self.hasGetUserMedia = hasGetUserMedia
        self.hasAudioContext = hasAudioContext
    }

    public var isUnavailable: Bool {
        !hasGetUserMedia || !hasAudioContext
    }

    public static let available = KeyboardWebCaptureCapability(hasGetUserMedia: true, hasAudioContext: true)
}

/// Persists WebKit audio capture unavailability per iOS version in App Group `UserDefaults` so
/// Lockdown Mode devices skip doomed `WKWebView` allocations and invalidate automatically on OS update.
public struct KeyboardCaptureAvailability: Sendable {
    public static let availableKey = "sussurro.keyboard.webCaptureAvailable"
    public static let checkedOnKey = "sussurro.keyboard.webCaptureCheckedOn"

    private let suiteName: String?

    public init(suiteName: String? = CohereCoreMLModelStore.appGroupIdentifier) {
        self.suiteName = suiteName
    }

    private var defaults: UserDefaults {
        suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    public var isUnavailable: Bool {
        isUnavailable(osVersion: Self.osVersion)
    }

    public func isUnavailable(osVersion: String) -> Bool {
        let store = defaults
        guard store.string(forKey: Self.checkedOnKey) == osVersion,
              let available = store.object(forKey: Self.availableKey) as? Bool else {
            return false
        }
        return !available
    }

    public func record(_ capability: KeyboardWebCaptureCapability, osVersion: String = Self.osVersion) {
        let store = defaults
        store.set(!capability.isUnavailable, forKey: Self.availableKey)
        store.set(osVersion, forKey: Self.checkedOnKey)
    }

    public func forget() {
        let store = defaults
        store.removeObject(forKey: Self.availableKey)
        store.removeObject(forKey: Self.checkedOnKey)
    }

    public static var osVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }
}

