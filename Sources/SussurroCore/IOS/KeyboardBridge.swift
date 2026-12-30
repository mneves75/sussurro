import CoreFoundation
import Darwin
import Foundation
#if canImport(os)
import os
#endif

public enum KeyboardDictationState: String, Codable, Sendable {
    case offline
    case ready
    case starting
    case recording
    case transcribing
    case failed
}

public enum WarmSessionDuration: String, Codable, CaseIterable, Sendable {
    case off
    case fiveMinutes
    case fifteenMinutes
    case oneHour

    public var seconds: TimeInterval? {
        switch self {
        case .off: nil
        case .fiveMinutes: 5 * 60
        case .fifteenMinutes: 15 * 60
        case .oneHour: 60 * 60
        }
    }

    public var shortLabel: String {
        switch self {
        case .off: "Off"
        case .fiveMinutes: "5m"
        case .fifteenMinutes: "15m"
        case .oneHour: "1h"
        }
    }
}

public enum KeyboardCommandKind: String, Codable, Sendable {
    case start
    case stop
    case cancel
}

public struct KeyboardCommand: Codable, Equatable, Sendable {
    public let id: String
    public let kind: KeyboardCommandKind
    public let jobID: String
    public let language: SupportedLanguage
    public let mode: TranscriptMode
    public let sentAt: TimeInterval

    public init(
        id: String = UUID().uuidString,
        kind: KeyboardCommandKind,
        jobID: String,
        language: SupportedLanguage = .pt,
        mode: TranscriptMode = .clean,
        sentAt: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.id = id
        self.kind = kind
        self.jobID = jobID
        self.language = language
        self.mode = mode
        self.sentAt = sentAt
    }
}

public struct KeyboardSnapshot: Codable, Equatable, Sendable {
    public let state: KeyboardDictationState
    public let jobID: String?
    public let transcript: String?
    public let errorMessage: String?
    public let updatedAt: TimeInterval
    public let warmUntil: TimeInterval?
    public let level: Float?

    public init(
        state: KeyboardDictationState,
        jobID: String? = nil,
        transcript: String? = nil,
        errorMessage: String? = nil,
        updatedAt: TimeInterval = Date().timeIntervalSince1970,
        warmUntil: TimeInterval? = nil,
        level: Float? = nil
    ) {
        self.state = state
        self.jobID = jobID
        self.transcript = transcript
        self.errorMessage = errorMessage
        self.updatedAt = updatedAt
        self.warmUntil = warmUntil
        self.level = level
    }
}

/// Jobs this keyboard started (app hop or warm dictation), kept in the keyboard extension's own defaults — not the
/// App Group — so a recreated keyboard still recognises them. A host transcript is auto-inserted only for a job claimed
/// here, once; a dictation started inside the app never reaches whatever app the keyboard opens in next.
public struct KeyboardIssuedJobLedger: Sendable {
    public static let retentionSeconds: TimeInterval = 15 * 60
    static let storageKey = "sussurro.keyboard.issuedJobs"
    private let suiteName: String?

    /// `nil` uses the keyboard extension's own `UserDefaults.standard`.
    public init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    private var defaults: UserDefaults? {
        suiteName.map { UserDefaults(suiteName: $0) } ?? .standard
    }

    public func record(jobID: String, at now: TimeInterval = Date().timeIntervalSince1970) {
        guard let defaults, !jobID.isEmpty else { return }
        var jobs = liveJobs(at: now)
        jobs[jobID] = now
        defaults.set(jobs, forKey: Self.storageKey)
    }

    /// True once for a job recorded within `retentionSeconds`; the job is removed so it cannot be delivered twice.
    public func claim(jobID: String, now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        guard let defaults else { return false }
        var jobs = liveJobs(at: now)
        let issued = jobs.removeValue(forKey: jobID) != nil
        defaults.set(jobs, forKey: Self.storageKey)
        return issued
    }

    func liveJobs(at now: TimeInterval) -> [String: TimeInterval] {
        guard let jobs = defaults?.dictionary(forKey: Self.storageKey) as? [String: TimeInterval] else { return [:] }
        return jobs.filter { (-60...Self.retentionSeconds).contains(now - $0.value) }
    }
}

public struct KeyboardRecordingHandoff: Codable, Equatable, Sendable {
    public let jobID: String
    public let issuedAt: TimeInterval

    public init(jobID: String, issuedAt: TimeInterval) {
        self.jobID = jobID
        self.issuedAt = issuedAt
    }
}

public enum KeyboardLaunchRequest: Equatable, Sendable {
    public static let scheme = "sussurro-dictation"
    public static let handoffWindowSeconds: TimeInterval = 10.0

    case setup
    case home
    case startSession(requestedAt: TimeInterval?)
    case startRecording(jobID: String, requestedAt: TimeInterval?, language: SupportedLanguage?)

    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme,
              url.host?.lowercased() == "keyboard",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let query = components.queryItems ?? []
        func value(_ key: String) -> String? {
            guard let v = query.first(where: { $0.name == key })?.value, !v.isEmpty else { return nil }
            return v
        }
        let ts = value("ts").flatMap(TimeInterval.init)
        let lang = value("lang").flatMap(SupportedLanguage.init(rawValue:))

        switch components.path {
        case "/setup":
            self = .setup
        case "/home":
            self = .home
        case "/start":
            self = .startSession(requestedAt: ts)
        case "/record":
            guard let jobID = value("job") else { return nil }
            self = .startRecording(jobID: jobID, requestedAt: ts, language: lang)
        default:
            return nil
        }
    }

    public func url() -> URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = "keyboard"
        switch self {
        case .setup:
            components.path = "/setup"
        case .home:
            components.path = "/home"
        case let .startSession(requestedAt):
            components.path = "/start"
            if let requestedAt {
                components.queryItems = [URLQueryItem(name: "ts", value: String(requestedAt))]
            }
        case let .startRecording(jobID, requestedAt, language):
            components.path = "/record"
            var items = [URLQueryItem(name: "job", value: jobID)]
            if let requestedAt {
                items.append(URLQueryItem(name: "ts", value: String(requestedAt)))
            }
            if let language {
                items.append(URLQueryItem(name: "lang", value: language.rawValue))
            }
            components.queryItems = items
        }
        return components.url!
    }
}

/// Persistent 2-strike Jetsam circuit breaker stored in shared `UserDefaults`.
public struct LoadGuard: Sendable {
    public let modelKey: String
    public let suiteName: String?

    private var defaults: UserDefaults {
        suiteName.flatMap(UserDefaults.init(suiteName:)) ?? .standard
    }

    private var inFlightKey: String { "loadGuard.\(modelKey).inFlight" }
    private var consecutiveKillsKey: String { "loadGuard.\(modelKey).kills" }

    public init(modelKey: String, suiteName: String? = CohereCoreMLModelStore.appGroupIdentifier) {
        self.modelKey = modelKey
        self.suiteName = suiteName
    }

    /// Call on process launch before loading any heavy model: if the previous process died mid-load,
    /// increments the kill counter.
    public func noteLaunch() {
        if defaults.bool(forKey: inFlightKey) {
            let current = defaults.integer(forKey: consecutiveKillsKey)
            defaults.set(current + 1, forKey: consecutiveKillsKey)
            defaults.set(false, forKey: inFlightKey)
        }
    }

    public var consecutiveKills: Int {
        defaults.integer(forKey: consecutiveKillsKey)
    }

    public var isCircuitOpen: Bool {
        consecutiveKills >= 2
    }

    public func beginAttempt() {
        defaults.set(true, forKey: inFlightKey)
    }

    public func endAttempt(succeeded: Bool) {
        defaults.set(false, forKey: inFlightKey)
        if succeeded {
            defaults.set(0, forKey: consecutiveKillsKey)
        }
    }

    public func reset() {
        defaults.set(false, forKey: inFlightKey)
        defaults.set(0, forKey: consecutiveKillsKey)
    }
}

/// Append-only PCM Write-Ahead Log (WAL) in the App Group so audio survives extension Jetsam kills.
public struct AudioCaptureWAL: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public static func defaultDirectory(appGroupID: String = CohereCoreMLModelStore.appGroupIdentifier) -> URL {
        #if os(iOS)
        if let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return container.appendingPathComponent("CaptureWAL", isDirectory: true)
        }
        #endif
        return FileManager.default.temporaryDirectory.appendingPathComponent("SussurroCaptureWAL", isDirectory: true)
    }

    public func fileURL(for jobID: String) -> URL? {
        let sanitized = jobID.replacingOccurrences(of: "/", with: "")
            .replacingOccurrences(of: "..", with: "")
        guard !sanitized.isEmpty else { return nil }
        return directory.appendingPathComponent("\(sanitized).f32", isDirectory: false)
    }

    public func append(samples: [Float], jobID: String) throws {
        guard !samples.isEmpty, let url = fileURL(for: jobID) else { return }
        let handle = try openWriter(at: url)
        defer { closeWriter(handle) }
        try samples.withUnsafeBytes { try handle.write(contentsOf: $0) }
    }

    // A writer holds this lock through history commit. Process death releases it for recovery.
    func openWriter(at url: URL) throws -> FileHandle {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fd = open(url.path, O_CREAT | O_APPEND | O_WRONLY | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    func closeWriter(_ handle: FileHandle) {
        // Release ownership immediately, including when a concurrent process spawn inherited the fd.
        _ = flock(handle.fileDescriptor, LOCK_UN)
        try? handle.close()
    }

    public func readSamples(jobID: String) throws -> [Float] {
        guard let url = fileURL(for: jobID) else { return [] }
        let fd = open(url.path, O_RDONLY | O_SHLOCK | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            if errno == ENOENT || errno == EWOULDBLOCK { return [] }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        guard let data = try handle.readToEnd() else { return [] }
        let count = data.count / MemoryLayout<Float>.size
        var samples = [Float](repeating: 0, count: count)
        _ = samples.withUnsafeMutableBytes { data.copyBytes(to: $0, count: count * MemoryLayout<Float>.size) }
        return samples
    }

    @concurrent public func recoverySamples(jobID: String) async throws -> [Float] {
        try readSamples(jobID: jobID)
    }

    public func pendingJobIDs() -> [String] {
        guard let items = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return []
        }
        return items
            .filter { $0.pathExtension == "f32" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .sorted()
    }

    public func discard(jobID: String) {
        guard let url = fileURL(for: jobID) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}

/// Real Mach kernel memory telemetry for Phase 0 benchmarking & Jetsam budget enforcement.
public struct MachMemorySample: Codable, Equatable, Sendable {
    public let physFootprintBytes: UInt64
    public let internalBytes: UInt64
    public let compressedBytes: UInt64
    public let availableBytes: UInt64
    public let physicalMemoryBytes: UInt64
    public let sampledAt: Date

    public var estimatedLimitBytes: UInt64 {
        physFootprintBytes + availableBytes
    }

    public var footprintMB: Double { Double(physFootprintBytes) / (1024 * 1024) }
    public var availableMB: Double { Double(availableBytes) / (1024 * 1024) }
    public var limitMB: Double { Double(estimatedLimitBytes) / (1024 * 1024) }
}

public enum MachMemoryTelemetry {
    public static func sample() -> MachMemorySample {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride)
        let kernStatus = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        let footprint = (kernStatus == KERN_SUCCESS) ? UInt64(info.phys_footprint) : 0
        let internalBytes = (kernStatus == KERN_SUCCESS) ? UInt64(info.internal) : 0
        let compressed = (kernStatus == KERN_SUCCESS) ? UInt64(info.compressed) : 0
        #if os(iOS)
        let available = UInt64(os_proc_available_memory())
        #else
        let available = ProcessInfo.processInfo.physicalMemory
        #endif
        return MachMemorySample(
            physFootprintBytes: footprint,
            internalBytes: internalBytes,
            compressedBytes: compressed,
            availableBytes: available,
            physicalMemoryBytes: ProcessInfo.processInfo.physicalMemory,
            sampledAt: Date()
        )
    }
}

/// Shared App Group IPC store for commands, state snapshots, and 30-second post-close delivery.
public struct KeyboardBridgeStore: Sendable {
    public static let postCloseDeliveryWindowSeconds: TimeInterval = 30.0
    public let appGroupID: String

    public init(appGroupID: String = CohereCoreMLModelStore.appGroupIdentifier) {
        self.appGroupID = appGroupID
    }

    public var sharedDefaults: UserDefaults? {
        UserDefaults(suiteName: appGroupID)
    }

    public func writeCommand(_ command: KeyboardCommand) {
        guard let defaults = sharedDefaults, let data = try? JSONEncoder().encode(command) else { return }
        defaults.set(data, forKey: "sussurro.keyboard.command")
    }

    public func readCommand() -> KeyboardCommand? {
        guard let defaults = sharedDefaults,
              let data = defaults.data(forKey: "sussurro.keyboard.command") else { return nil }
        return try? JSONDecoder().decode(KeyboardCommand.self, from: data)
    }

    public func writeSnapshot(_ snapshot: KeyboardSnapshot) {
        // Warm teardown and reactivation can both finish before the keyboard's next poll.
        // Keep the original delivery timestamp so heartbeats never extend the paste window.
        var value = snapshot
        if snapshot.state == .ready, snapshot.jobID == nil, snapshot.transcript == nil,
           let previous = readSnapshot(), Self.isDeliverable(previous, at: snapshot.updatedAt) {
            value = KeyboardSnapshot(state: .ready, jobID: previous.jobID, transcript: previous.transcript,
                                     updatedAt: previous.updatedAt, warmUntil: snapshot.warmUntil)
        }
        guard let defaults = sharedDefaults, let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: "sussurro.keyboard.snapshot")
    }

    /// The keyboard records the job it is about to hand off before opening the app URL. The app starts recording
    /// only for a matching, fresh, single-use handoff, so another app opening `/record` cannot turn the mic on.
    public func issueRecordingHandoff(jobID: String, at now: TimeInterval = Date().timeIntervalSince1970) {
        guard let defaults = sharedDefaults,
              let data = try? JSONEncoder().encode(KeyboardRecordingHandoff(jobID: jobID, issuedAt: now)) else { return }
        defaults.set(data, forKey: Self.recordingHandoffKey)
    }

    public func pendingRecordingHandoff(now: TimeInterval = Date().timeIntervalSince1970) -> String? {
        guard let data = sharedDefaults?.data(forKey: Self.recordingHandoffKey),
              let pending = try? JSONDecoder().decode(KeyboardRecordingHandoff.self, from: data),
              Self.handoffMatches(pending, jobID: pending.jobID, now: now) else { return nil }
        return pending.jobID
    }

    public func consumeRecordingHandoff(jobID: String, now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        guard pendingRecordingHandoff(now: now) == jobID, let defaults = sharedDefaults else { return false }
        defaults.removeObject(forKey: Self.recordingHandoffKey)
        return true
    }

    public static func handoffMatches(_ pending: KeyboardRecordingHandoff?, jobID: String, now: TimeInterval) -> Bool {
        guard let pending, !jobID.isEmpty, pending.jobID == jobID else { return false }
        let age = now - pending.issuedAt
        return age >= -1 && age <= KeyboardLaunchRequest.handoffWindowSeconds
    }

    static let recordingHandoffKey = "sussurro.keyboard.recordingHandoff"

    public func readSnapshot() -> KeyboardSnapshot? {
        guard let defaults = sharedDefaults,
              let data = defaults.data(forKey: "sussurro.keyboard.snapshot") else { return nil }
        return try? JSONDecoder().decode(KeyboardSnapshot.self, from: data)
    }

    public static func isDeliverable(_ snapshot: KeyboardSnapshot, at now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        guard snapshot.state == .ready, snapshot.jobID != nil, let text = snapshot.transcript, !text.isEmpty else { return false }
        return (-1...postCloseDeliveryWindowSeconds).contains(now - snapshot.updatedAt)
    }

    public func writePresence(_ report: KeyboardPresenceReport) {
        guard let defaults = sharedDefaults, let data = try? JSONEncoder().encode(report) else { return }
        defaults.set(data, forKey: "sussurro.keyboard.presence")
        postDarwinNotification(Self.presenceChangedNotification)
    }

    public func readPresence() -> KeyboardPresenceReport? {
        guard let defaults = sharedDefaults,
              let data = defaults.data(forKey: "sussurro.keyboard.presence") else { return nil }
        return try? JSONDecoder().decode(KeyboardPresenceReport.self, from: data)
    }

    public static let preferencesChangedNotification = "dev.mneves.Sussurro.keyboardPreferencesChanged"
    public static let presenceChangedNotification = "dev.mneves.Sussurro.keyboardStateChanged"
    public static let commandIssuedNotification = "dev.mneves.Sussurro.keyboardCommand"
    public static let snapshotUpdatedNotification = "dev.mneves.Sussurro.keyboardSnapshot"

    public func postDarwinNotification(_ name: String) {
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterPostNotification(center, CFNotificationName(name as CFString), nil, nil, true)
    }
}

public enum KeyboardPresentationMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case full
    case dictationBar

    public var id: String { rawValue }
}

public enum KeyboardAutoStart: String, CaseIterable, Codable, Sendable, Identifiable {
    case never
    case onSwitch
    case always

    public var id: String { rawValue }
}

public enum KeyboardHapticStrength: String, CaseIterable, Codable, Sendable, Identifiable {
    case off
    case light
    case medium
    case strong

    public var intensity: CGFloat? {
        switch self {
        case .off: nil
        case .light: 0.5
        case .medium: 0.8
        case .strong: 1.0
        }
    }

    public var id: String { rawValue }
}

public enum KeyboardColorTheme: String, CaseIterable, Codable, Sendable, Identifiable {
    case automatic
    case black
    case white
    case navy
    case forest
    case ember
    case burgundy

    public var id: String { rawValue }
}

/// Live visibility + Full Access telemetry written by the keyboard extension and read by the host setup monitor.
public struct KeyboardPresenceReport: Codable, Equatable, Sendable {
    public let hasFullAccess: Bool
    public let isVisible: Bool
    public let updatedAt: TimeInterval
    public let processStartTime: TimeInterval
    public let successfulDictationCount: Int

    public init(
        hasFullAccess: Bool,
        isVisible: Bool,
        updatedAt: TimeInterval = Date().timeIntervalSince1970,
        processStartTime: TimeInterval,
        successfulDictationCount: Int = 0
    ) {
        self.hasFullAccess = hasFullAccess
        self.isVisible = isVisible
        self.updatedAt = updatedAt
        self.processStartTime = processStartTime
        self.successfulDictationCount = successfulDictationCount
    }
}

public struct KeyboardTypingPreferences: Codable, Equatable, Sendable {
    public enum DictionaryLanguage: String, Codable, Sendable {
        case automatic, ptBR, enUS

        /// Both dictionaries stay active. This only selects the first one consulted.
        public func resolve(dictation: SupportedLanguage) -> SupportedLanguage {
            switch self {
            case .automatic: dictation == .en ? .en : .pt
            case .ptBR: .pt
            case .enUS: .en
            }
        }
    }

    public var language: DictionaryLanguage = .automatic
    public var autocorrection = true
    public var predictWithAppleIntelligence = false

    // Older typing payloads omit this key. Keep the default implicit when re-enabled.
    private var learningEnabled: Bool?
    public var learnsTyping: Bool {
        get { learningEnabled ?? true }
        set { learningEnabled = newValue ? nil : false }
    }

    private var touchCalibrationEnabled: Bool?
    public var calibrateTouches: Bool {
        get { touchCalibrationEnabled ?? false }
        set { touchCalibrationEnabled = newValue ? true : nil }
    }

    private var localPreviewEnabled: Bool?
    public var previewLocalDictation: Bool {
        get { localPreviewEnabled ?? false }
        set { localPreviewEnabled = newValue ? true : nil }
    }

    #if DEBUG || SUSSURRO_DIAGNOSTICS
    private var contextualTrial: Bool?
    public var testContextualCompletions: Bool {
        get { contextualTrial == true }
        set { contextualTrial = newValue ? true : nil }
    }

    private var geometryTrial: Bool?
    public var testSwipeGeometry: Bool {
        get { geometryTrial == true }
        set { geometryTrial = newValue ? true : nil }
    }
    #endif

    private var swipeTypingEnabled: Bool?
    public var swipeTyping: Bool {
        get { swipeTypingEnabled ?? true }
        set { swipeTypingEnabled = newValue ? nil : false }
    }

    public init() {}
}

/// Cross-process iOS/iPadOS keyboard & Hex-inspired formatting preferences persisted in App Group UserDefaults.
public struct IOSKeyboardPreferences: Codable, Equatable, Sendable {
    public static let storageKey = "dev.mneves.Sussurro.iosKeyboardPreferences"

    public var presentationMode: KeyboardPresentationMode = .full
    public var autoStart: KeyboardAutoStart = .onSwitch
    public var showNumberRow: Bool = false
    public var autoCapitalization: Bool = true
    public var keyPopups: Bool = true
    // Omitted in older payloads, which always used the system click.
    private var clicksEnabled: Bool?
    public var keySounds: Bool {
        get { clicksEnabled ?? true }
        set { clicksEnabled = newValue ? nil : false }
    }
    public var hapticStrength: KeyboardHapticStrength = .light
    public var showEmojiKey: Bool = true
    public var recentEmojis: [String] = []
    // Keep older app-group payloads decodable without resetting the rest of the settings.
    private var typingOptions: KeyboardTypingPreferences?
    public var typing: KeyboardTypingPreferences {
        get { typingOptions ?? KeyboardTypingPreferences() }
        set { typingOptions = newValue }
    }
    public var theme: KeyboardColorTheme = .automatic
    public var uiLanguageCode: String = "system"
    public var formatting: DictationFormattingOptions = DictationFormattingOptions()
    public var warmDuration: WarmSessionDuration = .off
    public var voiceIsolation: Bool = true
    public var companionPreferenceRaw: String = "auto"
    // Bumped when pairing disclosure scope expands so upgraded installs re-confirm before remote audio offload.
    private var companionConsentVersionStorage: Int?
    public static let currentCompanionConsentVersion = 1
    public var companionConsentVersion: Int {
        get { companionConsentVersionStorage ?? 0 }
        set { companionConsentVersionStorage = newValue > 0 ? newValue : nil }
    }
    public var hasConfirmedCompanionConsent: Bool {
        companionConsentVersion >= Self.currentCompanionConsentVersion
    }
    public var onboardingCompleted: Bool = false

    public init() {}

    public static func load(from defaults: UserDefaults) -> IOSKeyboardPreferences {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(IOSKeyboardPreferences.self, from: data) else {
            return IOSKeyboardPreferences()
        }
        return decoded
    }

    public func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}

public enum KeyboardSetupStatus: Sendable {
    public static let keyboardExtensionIdentifier = "dev.mneves.Sussurro.ios.keyboard"

    /// Determines whether the Sussurro keyboard extension is enabled in iOS Settings.
    /// Checking only `UITextInputMode.activeInputModes` via `String(describing:)` misses enabled
    /// extensions when UIKit omits the bundle identifier from the debug description, so we also
    /// inspect `AppleKeyboards` and App Group presence heartbeats.
    public static func isKeyboardAdded(
        appleKeyboards: [String],
        activeInputModeDescriptions: [String],
        presence: KeyboardPresenceReport?,
        fullAccessConfirmed: Bool
    ) -> Bool {
        if fullAccessConfirmed || presence != nil {
            return true
        }
        return (appleKeyboards + activeInputModeDescriptions).contains { entry in
            entry.localizedCaseInsensitiveContains(keyboardExtensionIdentifier)
                || entry.localizedCaseInsensitiveContains("Sussurro")
        }
    }
}

/// Captures the active `UITextDocumentProxy` identity and surrounding text so asynchronous
/// dictation or Apple Intelligence refinement never inserts into a changed field or moved cursor.
public struct KeyboardDocumentSnapshot: Equatable, Sendable {
    public let documentID: UUID?
    public let beforeInputTail: String
    public let selectedText: String
    public let afterInputHead: String

    public init(
        documentID: UUID?,
        beforeInput: String?,
        selectedText: String?,
        afterInput: String?
    ) {
        self.documentID = documentID
        self.beforeInputTail = String((beforeInput ?? "").suffix(80))
        self.selectedText = selectedText ?? ""
        self.afterInputHead = String((afterInput ?? "").prefix(40))
    }

    /// UITextDocumentProxy may truncate context. Refuse destructive undo without the full insertion.
    public func canUndo(_ text: String, current: KeyboardDocumentSnapshot, beforeInput: String?) -> Bool {
        guard !text.isEmpty, let documentID, current.documentID == documentID,
              selectedText.isEmpty, current.selectedText.isEmpty, afterInputHead == current.afterInputHead,
              let beforeInput, beforeInput.hasSuffix(text) else { return false }
        return beforeInput.dropLast(text.count).hasSuffix(beforeInputTail)
    }

    public func matchesForInsertion(_ current: KeyboardDocumentSnapshot) -> Bool {
        guard let documentID, current.documentID == documentID else { return false }
        return beforeInputTail == current.beforeInputTail
            && selectedText == current.selectedText
            && afterInputHead == current.afterInputHead
    }
}
