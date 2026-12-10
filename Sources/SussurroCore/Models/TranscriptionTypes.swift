import Foundation

public enum SupportedLanguage: String, CaseIterable, Codable, Sendable, Identifiable {
    case pt, en, auto, es, fr, de, it, nl, pl, el, ar, ja, ko, vi, zh

    public var id: String { rawValue }

    /// Cohere word-level alignment supports space-delimited languages (`zh` and `ja` throw in CohereMetal).
    public var supportsWordTimestamps: Bool {
        self != .zh && self != .ja
    }

    public var shortBadge: String {
        switch self {
        case .pt: "PT"
        case .en: "EN"
        case .auto: "AUTO"
        default: rawValue.uppercased()
        }
    }

    public var displayName: String {
        switch self {
        case .pt: "Portuguese (PT-BR)"
        case .en: "English"
        case .auto: "Auto Detect"
        case .es: "Spanish"
        case .fr: "French"
        case .de: "German"
        case .it: "Italian"
        case .nl: "Dutch"
        case .pl: "Polish"
        case .el: "Greek"
        case .ar: "Arabic"
        case .ja: "Japanese"
        case .ko: "Korean"
        case .vi: "Vietnamese"
        case .zh: "Chinese (Mandarin)"
        }
    }
}

public enum TranscriptMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case clean
    case verbatim

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .clean: "Clean"
        case .verbatim: "Verbatim"
        }
    }
}

public enum QuantizationMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case int8
    case int4

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .int8: "8-bit (Max PT-BR Accuracy)"
        case .int4: "4-bit (Max Speed)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .int8: "INT8"
        case .int4: "INT4"
        }
    }
}

public enum EncoderPreference: String, CaseIterable, Codable, Sendable, Identifiable {
    case gpu
    case neuralEngine

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .gpu: "Metal GPU"
        case .neuralEngine: "Neural Engine (ANE)"
        }
    }
}

public enum PolishMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case off
    case fixPunctuationAndTerms
    case concise
    case email
    case codeComment

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: "Off"
        case .fixPunctuationAndTerms: "Fix Punctuation & Terms"
        case .concise: "Concise Cleanup"
        case .email: "Email / Message"
        case .codeComment: "Technical / Code Note"
        }
    }
}

public enum ModifierPTTKey: String, CaseIterable, Codable, Sendable, Identifiable {
    case rightOption
    case fnGlobe
    case rightCommand
    case rightControl
    case disabled

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .rightOption: "Right Option (⌥)"
        case .fnGlobe: "Fn / Globe"
        case .rightCommand: "Right Command (⌘)"
        case .rightControl: "Right Control (⌃)"
        case .disabled: "Disabled"
        }
    }
}

public enum HUDPosition: String, CaseIterable, Codable, Sendable, Identifiable {
    case bottomCenter
    case topCenter

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .bottomCenter: "Bottom Center"
        case .topCenter: "Top Center"
        }
    }
}

public struct TimedWord: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let text: String
    public let start: Double
    public let end: Double

    public init(id: UUID = UUID(), text: String, start: Double, end: Double) {
        self.id = id
        self.text = text
        self.start = start
        self.end = end
    }
}

public struct TimingMetrics: Codable, Hashable, Sendable {
    public let audioSeconds: Double
    public let melMs: Double
    public let encoderMs: Double
    public let decoderMs: Double
    public let alignMs: Double
    public let totalMs: Double
    public let tokenCount: Int

    public var rtfx: Double {
        guard totalMs > 0 else { return 0 }
        return audioSeconds / (totalMs / 1000.0)
    }

    public init(
        audioSeconds: Double,
        melMs: Double,
        encoderMs: Double,
        decoderMs: Double,
        alignMs: Double,
        totalMs: Double,
        tokenCount: Int
    ) {
        self.audioSeconds = audioSeconds
        self.melMs = melMs
        self.encoderMs = encoderMs
        self.decoderMs = decoderMs
        self.alignMs = alignMs
        self.totalMs = totalMs
        self.tokenCount = tokenCount
    }
}

public struct TranscriptionResult: Codable, Hashable, Sendable {
    public let text: String
    public let words: [TimedWord]
    public let timing: TimingMetrics
    public let alignmentError: String?

    public init(text: String, words: [TimedWord], timing: TimingMetrics, alignmentError: String? = nil) {
        self.text = text
        self.words = words
        self.timing = timing
        self.alignmentError = alignmentError
    }
}

public struct ReplacementRule: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var find: String
    public var replace: String
    public var wholeWord: Bool
    public var caseSensitive: Bool
    public var preserveCase: Bool
    public var isEnabled: Bool

    public init(
        id: UUID = UUID(),
        find: String,
        replace: String,
        wholeWord: Bool = true,
        caseSensitive: Bool = false,
        preserveCase: Bool = false,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.find = find
        self.replace = replace
        self.wholeWord = wholeWord
        self.caseSensitive = caseSensitive
        self.preserveCase = preserveCase
        self.isEnabled = isEnabled
    }
}

public struct HistoryEntry: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public let createdAt: Date
    public let rawText: String
    public let finalText: String
    public let language: SupportedLanguage
    public let mode: TranscriptMode
    public let polishMode: PolishMode
    public let quantization: QuantizationMode
    public let sourceName: String
    public let audioFileName: String?
    public let words: [TimedWord]
    public let timing: TimingMetrics

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        rawText: String,
        finalText: String,
        language: SupportedLanguage,
        mode: TranscriptMode,
        polishMode: PolishMode,
        quantization: QuantizationMode,
        sourceName: String,
        audioFileName: String? = nil,
        words: [TimedWord],
        timing: TimingMetrics
    ) {
        self.id = id
        self.createdAt = createdAt
        self.rawText = rawText
        self.finalText = finalText
        self.language = language
        self.mode = mode
        self.polishMode = polishMode
        self.quantization = quantization
        self.sourceName = sourceName
        self.audioFileName = audioFileName
        self.words = words
        self.timing = timing
    }
}

public enum PasteOutcome: Equatable, Sendable {
    case pasted
    case copiedSecureInput
    case copiedNoAccessibility
    case copiedFocusChanged
    case copiedOnly
    case failed(String)

    public var badgeText: String {
        switch self {
        case .pasted: "Pasted"
        case .copiedSecureInput: "Secure Input — Copied"
        case .copiedNoAccessibility: "Copied (Enable Accessibility to Auto-Paste)"
        case .copiedFocusChanged: "Focus Changed — Copied"
        case .copiedOnly: "Copied"
        case let .failed(reason): "Copy Failed: \(reason)"
        }
    }
}

public struct AppSettings: Codable, Hashable, Sendable {
    public var language: SupportedLanguage = .pt
    public var transcriptMode: TranscriptMode = .clean
    public var quantization: QuantizationMode = .int8
    public var encoderPreference: EncoderPreference = .gpu
    public var polishMode: PolishMode = .off

    public var modifierPTTKey: ModifierPTTKey = .rightOption
    public var doubleTapHandsFree: Bool = true
    public var carbonHotKeyEnabled: Bool = true
    public var carbonKeyCode: UInt32 = 49 // Space
    public var carbonModifiers: UInt32 = 2048 // optionKey

    public var pinnedInputDeviceUID: String? = nil
    public var hudPosition: HUDPosition = .bottomCenter
    public var livePreviewEnabled: Bool = false
    public var audioCuesEnabled: Bool = true
    public var autoPasteEnabled: Bool = true
    public var restoreClipboardDelayMs: Int = 250
    public var saveAudioInHistory: Bool = true
    public var maxHistoryEntries: Int = 200
    public var idleUnloadMinutes: Int = 0 // 0 = keep loaded in memory
    public var urlAutomationEnabled: Bool = false
    public var allowURLPasteLast: Bool = false
    public var settingsVersion: Int = 2
    public var replacementRules: [ReplacementRule] = AppSettings.defaultStarterRules

    public static let defaultStarterRules: [ReplacementRule] = [
        ReplacementRule(find: "coerimetal", replace: "cohere-metal", wholeWord: true, caseSensitive: false, preserveCase: false, isEnabled: true),
        ReplacementRule(find: "cohere metal", replace: "cohere-metal", wholeWord: true, caseSensitive: false, preserveCase: false, isEnabled: true),
    ]

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        language = try c.decodeIfPresent(SupportedLanguage.self, forKey: .language) ?? d.language
        transcriptMode = try c.decodeIfPresent(TranscriptMode.self, forKey: .transcriptMode) ?? d.transcriptMode
        quantization = try c.decodeIfPresent(QuantizationMode.self, forKey: .quantization) ?? d.quantization
        encoderPreference = try c.decodeIfPresent(EncoderPreference.self, forKey: .encoderPreference) ?? d.encoderPreference
        polishMode = try c.decodeIfPresent(PolishMode.self, forKey: .polishMode) ?? d.polishMode
        modifierPTTKey = try c.decodeIfPresent(ModifierPTTKey.self, forKey: .modifierPTTKey) ?? d.modifierPTTKey
        doubleTapHandsFree = try c.decodeIfPresent(Bool.self, forKey: .doubleTapHandsFree) ?? d.doubleTapHandsFree
        carbonHotKeyEnabled = try c.decodeIfPresent(Bool.self, forKey: .carbonHotKeyEnabled) ?? d.carbonHotKeyEnabled
        carbonKeyCode = try c.decodeIfPresent(UInt32.self, forKey: .carbonKeyCode) ?? d.carbonKeyCode
        carbonModifiers = try c.decodeIfPresent(UInt32.self, forKey: .carbonModifiers) ?? d.carbonModifiers
        pinnedInputDeviceUID = try c.decodeIfPresent(String?.self, forKey: .pinnedInputDeviceUID) ?? d.pinnedInputDeviceUID
        hudPosition = try c.decodeIfPresent(HUDPosition.self, forKey: .hudPosition) ?? d.hudPosition
        livePreviewEnabled = try c.decodeIfPresent(Bool.self, forKey: .livePreviewEnabled) ?? d.livePreviewEnabled
        audioCuesEnabled = try c.decodeIfPresent(Bool.self, forKey: .audioCuesEnabled) ?? d.audioCuesEnabled
        autoPasteEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoPasteEnabled) ?? d.autoPasteEnabled
        restoreClipboardDelayMs = try c.decodeIfPresent(Int.self, forKey: .restoreClipboardDelayMs) ?? d.restoreClipboardDelayMs
        saveAudioInHistory = try c.decodeIfPresent(Bool.self, forKey: .saveAudioInHistory) ?? d.saveAudioInHistory
        maxHistoryEntries = try c.decodeIfPresent(Int.self, forKey: .maxHistoryEntries) ?? d.maxHistoryEntries
        idleUnloadMinutes = try c.decodeIfPresent(Int.self, forKey: .idleUnloadMinutes) ?? d.idleUnloadMinutes
        replacementRules = try c.decodeIfPresent([ReplacementRule].self, forKey: .replacementRules) ?? d.replacementRules

        let decodedVersion = try c.decodeIfPresent(Int.self, forKey: .settingsVersion) ?? 1
        if decodedVersion < 2 {
            // Migrate v1.0 settings safely: require explicit user opt-in before enabling URL recording/paste triggers.
            urlAutomationEnabled = false
            allowURLPasteLast = false
            settingsVersion = 2
        } else {
            urlAutomationEnabled = try c.decodeIfPresent(Bool.self, forKey: .urlAutomationEnabled) ?? false
            allowURLPasteLast = try c.decodeIfPresent(Bool.self, forKey: .allowURLPasteLast) ?? false
            settingsVersion = decodedVersion
        }
    }

    public static func load(from defaults: UserDefaults = .standard) -> AppSettings {
        guard let data = defaults.data(forKey: "dev.mneves.Sussurro.settings"),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return decoded
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: "dev.mneves.Sussurro.settings")
        }
    }
}

public enum SussurroURLCommand: String, Equatable, Sendable {
    case toggle
    case start
    case stop
    case cancel
    case pasteLast = "paste-last"
    case history
    case settings
    case hudDemo = "hud-demo"
}

public enum SussurroURLParser {
    /// Parses `sussurro://` IPC URLs with strict RFC 3986 component checks (no userinfo, port, query, fragment, or extra path).
    public static func parse(_ url: URL) -> SussurroURLCommand? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "sussurro",
              components.user == nil,
              components.password == nil,
              components.port == nil,
              components.query == nil,
              components.percentEncodedQuery == nil,
              components.fragment == nil,
              components.percentEncodedFragment == nil else {
            return nil
        }

        let rawPath = components.percentEncodedPath
        guard rawPath.isEmpty || rawPath == "/" else { return nil }
        guard let host = components.host?.lowercased(), !host.isEmpty else { return nil }
        return SussurroURLCommand(rawValue: host)
    }
}
