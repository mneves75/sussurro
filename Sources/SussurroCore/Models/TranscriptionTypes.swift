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
    case balanced
    case int4

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .int8: "8-bit (Max PT-BR Accuracy)"
        case .balanced: "Balanced (Head & MLP 8-bit, Rest 4-bit)"
        case .int4: "4-bit (Max Speed)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .int8: "INT8"
        case .balanced: "BAL"
        case .int4: "INT4"
        }
    }
}

public enum ModelVariant: String, CaseIterable, Codable, Sendable, Identifiable {
    case nano
    case nanoQ8
    case nanoCompact
    case nanoCoreML
    case kirinki110M
    case full215B

    public var id: String { rawValue }

    public var defaultSubdirectory: String {
        switch self {
        case .nano: "nano"
        case .nanoQ8: "nano-q8q4"
        case .nanoCompact: "nano-compact"
        case .nanoCoreML: "cohere-nano-coreml-v2"
        case .kirinki110M: "kirinki-110m-coreml"
        case .full215B: "full"
        }
    }

    public var displayName: String {
        switch self {
        case .nano: "Nano (FP16 · ~913 MB · Timestamps)"
        case .nanoQ8: "Nano 8-bit (Q8/Q4 · ~485 MB · Timestamps)"
        case .nanoCompact: "Nano Compact (3-bit · ~210 MB · Fast)"
        case .nanoCoreML: "Nano Core ML (ANE · ~519 MB · Timestamps)"
        case .kirinki110M: "Kirinki-110M (EN · ~74 MB · Edit-14M + ITN)"
        case .full215B: "Transcribe 2.0 (2.15B · ~4.27 GB · Max Accuracy)"
        }
    }

    public var shortLabel: String {
        switch self {
        case .nano: "Nano FP16"
        case .nanoQ8: "Nano Q8/Q4"
        case .nanoCompact: "Compact 3-bit"
        case .nanoCoreML: "Core ML ANE"
        case .kirinki110M: "Kirinki 110M"
        case .full215B: "2.15B Full"
        }
    }

    public var isCompactFormat: Bool {
        self == .nanoCompact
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
    case nearCursor
    case bottomCenter
    case topCenter

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .nearCursor: "Near Text Cursor"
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

public enum TranscriptionStage: String, Codable, Equatable, Sendable {
    case loadingModel
    case decoding
    case transcribing
    case polishing
    case saving

    public var displayLabel: String {
        switch self {
        case .loadingModel: "Aquecendo motor de fala"
        case .decoding: "Decodificando áudio"
        case .transcribing: "Transcrevendo"
        case .polishing: "Polindo com Apple Intelligence"
        case .saving: "Salvando no histórico"
        }
    }
}

public struct TranscriptionProgress: Equatable, Sendable {
    public var sourceName: String
    public var stage: TranscriptionStage
    public var startedAt: Date
    public var completedChunks: Int
    public var totalChunks: Int
    public var processedAudioSeconds: Double
    public var totalAudioSeconds: Double
    public var elapsedInferenceSeconds: Double
    public var decodeFraction: Double
    public var partialText: String

    public init(
        sourceName: String,
        stage: TranscriptionStage,
        startedAt: Date = Date(),
        completedChunks: Int = 0,
        totalChunks: Int = 0,
        processedAudioSeconds: Double = 0,
        totalAudioSeconds: Double = 0,
        elapsedInferenceSeconds: Double = 0,
        decodeFraction: Double = 0,
        partialText: String = ""
    ) {
        self.sourceName = sourceName
        self.stage = stage
        self.startedAt = startedAt
        self.completedChunks = completedChunks
        self.totalChunks = totalChunks
        self.processedAudioSeconds = processedAudioSeconds
        self.totalAudioSeconds = totalAudioSeconds
        self.elapsedInferenceSeconds = elapsedInferenceSeconds
        self.decodeFraction = decodeFraction
        self.partialText = partialText
    }

    public var fractionCompleted: Double {
        switch stage {
        case .loadingModel:
            return 0.03
        case .decoding:
            return min(0.18, max(0.02, decodeFraction * 0.18))
        case .transcribing:
            let inferFraction: Double
            if totalAudioSeconds > 0 {
                inferFraction = min(1.0, max(0.0, processedAudioSeconds / totalAudioSeconds))
            } else if totalChunks > 0 {
                inferFraction = min(1.0, max(0.0, Double(completedChunks) / Double(totalChunks)))
            } else {
                inferFraction = 0.0
            }
            return min(0.95, 0.18 + inferFraction * 0.77)
        case .polishing:
            return 0.96
        case .saving:
            return 0.99
        }
    }

    public var speedRTFX: Double {
        guard elapsedInferenceSeconds > 0.01, processedAudioSeconds > 0 else { return 0 }
        return processedAudioSeconds / elapsedInferenceSeconds
    }

    public var estimatedRemainingSeconds: Double? {
        guard stage == .transcribing,
              elapsedInferenceSeconds >= 0.1,
              processedAudioSeconds > 0,
              totalAudioSeconds > processedAudioSeconds else {
            return nil
        }
        let remainingAudio = totalAudioSeconds - processedAudioSeconds
        let rate = processedAudioSeconds / elapsedInferenceSeconds
        guard rate > 0.1 else { return nil }
        return remainingAudio / rate
    }

    public var wordCount: Int {
        guard !partialText.isEmpty else { return 0 }
        return partialText.split(whereSeparator: \.isWhitespace).count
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
    public internal(set) var audioFileName: String?
    public let words: [TimedWord]
    public let wordCount: Int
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
        wordCount: Int? = nil,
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
        self.wordCount = wordCount ?? words.count
        self.timing = timing
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        rawText = try c.decode(String.self, forKey: .rawText)
        finalText = try c.decode(String.self, forKey: .finalText)
        language = try c.decode(SupportedLanguage.self, forKey: .language)
        mode = try c.decode(TranscriptMode.self, forKey: .mode)
        polishMode = try c.decode(PolishMode.self, forKey: .polishMode)
        quantization = try c.decode(QuantizationMode.self, forKey: .quantization)
        sourceName = try c.decode(String.self, forKey: .sourceName)
        audioFileName = try c.decodeIfPresent(String.self, forKey: .audioFileName)
        let decodedWords = try c.decodeIfPresent([TimedWord].self, forKey: .words) ?? []
        words = decodedWords
        wordCount = try c.decodeIfPresent(Int.self, forKey: .wordCount) ?? decodedWords.count
        timing = try c.decode(TimingMetrics.self, forKey: .timing)
    }

    public var preferredTranscript: String { finalText.isEmpty ? rawText : finalText }

    /// Returns a compact copy without inline word arrays so `history.json` stays small while preserving `wordCount`.
    public func strippingInlineWords() -> HistoryEntry {
        HistoryEntry(
            id: id,
            createdAt: createdAt,
            rawText: rawText,
            finalText: finalText,
            language: language,
            mode: mode,
            polishMode: polishMode,
            quantization: quantization,
            sourceName: sourceName,
            audioFileName: audioFileName,
            words: [],
            wordCount: max(wordCount, words.count),
            timing: timing
        )
    }
}

public enum AutoSubmitKey: String, CaseIterable, Codable, Sendable, Identifiable {
    case off
    case returnKey
    case commandReturn
    case shiftReturn

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .off: "Off"
        case .returnKey: "Return (↵)"
        case .commandReturn: "⌘ Return"
        case .shiftReturn: "⇧ Return"
        }
    }
}

public struct AppPolishOverride: Codable, Hashable, Sendable, Identifiable {
    public var id: String { bundleIdentifier }
    public var bundleIdentifier: String
    public var appName: String
    public var polishMode: PolishMode
    public var terminalSingleLinePaste: Bool
    public var autoSubmitKey: AutoSubmitKey

    private enum CodingKeys: String, CodingKey {
        case bundleIdentifier
        case appName
        case polishMode
        case terminalSingleLinePaste
        case autoSubmitKey
    }

    public init(
        bundleIdentifier: String,
        appName: String,
        polishMode: PolishMode,
        terminalSingleLinePaste: Bool = false,
        autoSubmitKey: AutoSubmitKey = .off
    ) {
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.polishMode = polishMode
        self.terminalSingleLinePaste = terminalSingleLinePaste
        self.autoSubmitKey = autoSubmitKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bundleIdentifier = try c.decode(String.self, forKey: .bundleIdentifier)
        appName = try c.decode(String.self, forKey: .appName)
        polishMode = try c.decode(PolishMode.self, forKey: .polishMode)
        terminalSingleLinePaste = try c.decodeIfPresent(Bool.self, forKey: .terminalSingleLinePaste) ?? false
        autoSubmitKey = try c.decodeIfPresent(AutoSubmitKey.self, forKey: .autoSubmitKey) ?? .off
    }
}

public enum PasteOutcome: Equatable, Sendable {
    case insertedDirectly
    case pasted
    case copiedSecureInput
    case copiedNoAccessibility
    case copiedFocusChanged
    case copiedNotEditableTarget
    case copiedOnly
    case savedToHistory
    case failed(String)

    public var badgeText: String {
        switch self {
        case .insertedDirectly: "Inserted"
        case .pasted: "Pasted"
        case .copiedSecureInput: "Secure Input — Copied"
        case .copiedNoAccessibility: "Copied (Enable Accessibility to Auto-Paste)"
        case .copiedFocusChanged: "Focus Changed — Copied"
        case .copiedNotEditableTarget: "No Text Field — Copied"
        case .copiedOnly: "Copied"
        case .savedToHistory:
            Locale.preferredLanguages.first?.lowercased().hasPrefix("pt") == true
                ? "Salvo no histórico" : "Saved to History"
        case let .failed(reason): "Copy Failed: \(reason)"
        }
    }
}

public struct AppSettings: Codable, Hashable, Sendable {
    public var language: SupportedLanguage = .pt
    public var transcriptMode: TranscriptMode = .clean
    public var modelVariant: ModelVariant = .nano
    public var quantization: QuantizationMode = .int4
    public var encoderPreference: EncoderPreference = .gpu
    public var polishMode: PolishMode = .off
    public var wordTimestampsEnabled: Bool = true
    public var beamSearchEnabled: Bool = false
    public var preferKirinkiForEnglish: Bool = true

    public var modifierPTTKey: ModifierPTTKey = .rightOption
    public var doubleTapHandsFree: Bool = true
    public var pasteLastShortcutEnabled = false
    public var carbonHotKeyEnabled: Bool = true
    public var carbonKeyCode: UInt32 = 49 // Space
    public var carbonModifiers: UInt32 = 2048 // optionKey

    public var pinnedInputDeviceUID: String? = nil
    public var clamshellInputDeviceUID: String? = nil
    public var muteOutputWhileRecording: Bool = false
    public var escapeCancelsRecording: Bool = true
    public var onDemandPolishMode: PolishMode = .concise
    public var hudPosition: HUDPosition = .nearCursor
    public var livePreviewEnabled: Bool = true
    public var liveAFMPreviewEnabled: Bool = true
    public var audioCuesEnabled: Bool = true
    public var autoPasteEnabled: Bool = true
    public var directAXInsertionEnabled: Bool = true
    public var autoSubmitKey: AutoSubmitKey = .off
    public var transcriptionHookEnabled: Bool = false
    public var restoreClipboardDelayMs: Int = 250
    public var saveAudioInHistory: Bool = true
    public var maxHistoryEntries: Int = 200
    public var idleUnloadMinutes: Int = 0 // 0 = keep loaded in memory
    public var urlAutomationEnabled: Bool = false
    public var allowURLPasteLast: Bool = false
    public var companionServerEnabled: Bool = false
    public var companionServerPort: UInt16 = 8420
    public var companionTailscaleHost: String? = nil
    public var iCloudSyncEnabled: Bool = false
    public var appOverrides: [AppPolishOverride] = []
    public var autoLearnDictionaryEnabled: Bool = true
    public var pttTailDrainMs: Int = 120
    public var terminalSingleLinePaste: Bool = false
    public var localOpenAIAPIEnabled: Bool = false
    public var localOpenAIAPIPort: UInt16 = 8421
    public var settingsVersion: Int = 2
    public var entryTombstones: [SyncTombstone] = []
    public var ruleTombstones: [SyncTombstone] = []
    public var replacementRules: [ReplacementRule] = AppSettings.defaultStarterRules {
        didSet {
            let current = Set(replacementRules.map(\.id))
            let deleted = Set(oldValue.map(\.id)).subtracting(current)
            guard !deleted.isEmpty else { return }
            let known = Set(ruleTombstones.map(\.id))
            ruleTombstones += deleted.subtracting(known).map { SyncTombstone(id: $0) }
        }
    }
    public var personalVocabulary: [String] = []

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
        modelVariant = try c.decodeIfPresent(ModelVariant.self, forKey: .modelVariant) ?? d.modelVariant
        quantization = try c.decodeIfPresent(QuantizationMode.self, forKey: .quantization) ?? d.quantization
        encoderPreference = try c.decodeIfPresent(EncoderPreference.self, forKey: .encoderPreference) ?? d.encoderPreference
        polishMode = try c.decodeIfPresent(PolishMode.self, forKey: .polishMode) ?? d.polishMode
        wordTimestampsEnabled = try c.decodeIfPresent(Bool.self, forKey: .wordTimestampsEnabled) ?? d.wordTimestampsEnabled
        beamSearchEnabled = try c.decodeIfPresent(Bool.self, forKey: .beamSearchEnabled) ?? d.beamSearchEnabled
        preferKirinkiForEnglish = try c.decodeIfPresent(Bool.self, forKey: .preferKirinkiForEnglish) ?? d.preferKirinkiForEnglish
        modifierPTTKey = try c.decodeIfPresent(ModifierPTTKey.self, forKey: .modifierPTTKey) ?? d.modifierPTTKey
        doubleTapHandsFree = try c.decodeIfPresent(Bool.self, forKey: .doubleTapHandsFree) ?? d.doubleTapHandsFree
        pasteLastShortcutEnabled = try c.decodeIfPresent(Bool.self, forKey: .pasteLastShortcutEnabled) ?? false
        carbonHotKeyEnabled = try c.decodeIfPresent(Bool.self, forKey: .carbonHotKeyEnabled) ?? d.carbonHotKeyEnabled
        carbonKeyCode = try c.decodeIfPresent(UInt32.self, forKey: .carbonKeyCode) ?? d.carbonKeyCode
        carbonModifiers = try c.decodeIfPresent(UInt32.self, forKey: .carbonModifiers) ?? d.carbonModifiers
        pinnedInputDeviceUID = try c.decodeIfPresent(String?.self, forKey: .pinnedInputDeviceUID) ?? d.pinnedInputDeviceUID
        clamshellInputDeviceUID = try c.decodeIfPresent(String?.self, forKey: .clamshellInputDeviceUID) ?? d.clamshellInputDeviceUID
        muteOutputWhileRecording = try c.decodeIfPresent(Bool.self, forKey: .muteOutputWhileRecording) ?? d.muteOutputWhileRecording
        escapeCancelsRecording = try c.decodeIfPresent(Bool.self, forKey: .escapeCancelsRecording) ?? d.escapeCancelsRecording
        onDemandPolishMode = try c.decodeIfPresent(PolishMode.self, forKey: .onDemandPolishMode) ?? d.onDemandPolishMode
        hudPosition = try c.decodeIfPresent(HUDPosition.self, forKey: .hudPosition) ?? d.hudPosition
        livePreviewEnabled = try c.decodeIfPresent(Bool.self, forKey: .livePreviewEnabled) ?? d.livePreviewEnabled
        liveAFMPreviewEnabled = try c.decodeIfPresent(Bool.self, forKey: .liveAFMPreviewEnabled) ?? d.liveAFMPreviewEnabled
        audioCuesEnabled = try c.decodeIfPresent(Bool.self, forKey: .audioCuesEnabled) ?? d.audioCuesEnabled
        autoPasteEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoPasteEnabled) ?? d.autoPasteEnabled
        directAXInsertionEnabled = try c.decodeIfPresent(Bool.self, forKey: .directAXInsertionEnabled) ?? d.directAXInsertionEnabled
        autoSubmitKey = try c.decodeIfPresent(AutoSubmitKey.self, forKey: .autoSubmitKey) ?? d.autoSubmitKey
        transcriptionHookEnabled = try c.decodeIfPresent(Bool.self, forKey: .transcriptionHookEnabled) ?? d.transcriptionHookEnabled
        restoreClipboardDelayMs = try c.decodeIfPresent(Int.self, forKey: .restoreClipboardDelayMs) ?? d.restoreClipboardDelayMs
        saveAudioInHistory = try c.decodeIfPresent(Bool.self, forKey: .saveAudioInHistory) ?? d.saveAudioInHistory
        maxHistoryEntries = try c.decodeIfPresent(Int.self, forKey: .maxHistoryEntries) ?? d.maxHistoryEntries
        idleUnloadMinutes = try c.decodeIfPresent(Int.self, forKey: .idleUnloadMinutes) ?? d.idleUnloadMinutes
        entryTombstones = try c.decodeIfPresent([SyncTombstone].self, forKey: .entryTombstones) ?? []
        ruleTombstones = try c.decodeIfPresent([SyncTombstone].self, forKey: .ruleTombstones) ?? []
        replacementRules = try c.decodeIfPresent([ReplacementRule].self, forKey: .replacementRules) ?? d.replacementRules
        personalVocabulary = try c.decodeIfPresent([String].self, forKey: .personalVocabulary) ?? d.personalVocabulary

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
        companionServerEnabled = try c.decodeIfPresent(Bool.self, forKey: .companionServerEnabled) ?? false
        companionServerPort = try c.decodeIfPresent(UInt16.self, forKey: .companionServerPort) ?? 8420
        companionTailscaleHost = try c.decodeIfPresent(String?.self, forKey: .companionTailscaleHost) ?? nil
        iCloudSyncEnabled = try c.decodeIfPresent(Bool.self, forKey: .iCloudSyncEnabled) ?? false
        appOverrides = try c.decodeIfPresent([AppPolishOverride].self, forKey: .appOverrides) ?? []
        autoLearnDictionaryEnabled = try c.decodeIfPresent(Bool.self, forKey: .autoLearnDictionaryEnabled) ?? true
        pttTailDrainMs = try c.decodeIfPresent(Int.self, forKey: .pttTailDrainMs) ?? 120
        terminalSingleLinePaste = try c.decodeIfPresent(Bool.self, forKey: .terminalSingleLinePaste) ?? false
        localOpenAIAPIEnabled = try c.decodeIfPresent(Bool.self, forKey: .localOpenAIAPIEnabled) ?? false
        localOpenAIAPIPort = try c.decodeIfPresent(UInt16.self, forKey: .localOpenAIAPIPort) ?? 8421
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
    case togglePolish = "toggle-polish"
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
