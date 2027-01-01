import SwiftUI
import SussurroCore

extension EngineStatus {
    var studioLabel: String {
        switch self {
        case .unloaded: String(localized: "Standby")
        case .loading: String(localized: "Loading model…")
        case let .ready(precision, encoder):
            String(localized: "Ready · \(precision.studioShortLabel) · \(encoder == .gpu ? "Metal GPU" : "ANE")")
        case .missingModel: String(localized: "Model missing")
        case let .failed(message): String(localized: "Error · \(message)")
        }
    }
}

extension DictationCoordinator {
    var supportsWordTiming: Bool {
        modelFolderStatus.hasWordTimestamps && settings.language.supportsWordTimestamps
    }
}

extension SupportedLanguage {
    var studioLabel: String {
        switch self {
        case .pt: String(localized: "Portuguese (Brazil)")
        case .en: String(localized: "English")
        case .auto: String(localized: "Detect automatically")
        case .es: String(localized: "Spanish")
        case .fr: String(localized: "French")
        case .de: String(localized: "German")
        case .it: String(localized: "Italian")
        case .nl: String(localized: "Dutch")
        case .pl: String(localized: "Polish")
        case .el: String(localized: "Greek")
        case .ar: String(localized: "Arabic")
        case .ja: String(localized: "Japanese")
        case .ko: String(localized: "Korean")
        case .vi: String(localized: "Vietnamese")
        case .zh: String(localized: "Chinese (Mandarin)")
        }
    }
}

extension TranscriptMode {
    var studioLabel: String {
        switch self {
        case .clean: String(localized: "Clean")
        case .verbatim: String(localized: "Verbatim")
        }
    }
}

extension PolishMode {
    var studioLabel: String {
        switch self {
        case .off: String(localized: "Off")
        case .fixPunctuationAndTerms: String(localized: "Punctuation and terms")
        case .concise: String(localized: "Concise text")
        case .email: String(localized: "Email or message")
        case .codeComment: String(localized: "Technical note")
        }
    }
}

extension AutoSubmitKey {
    var studioLabel: String {
        switch self {
        case .off: String(localized: "Do not send")
        case .returnKey: "Return (↵)"
        case .commandReturn: "⌘ Return"
        case .shiftReturn: "⇧ Return"
        }
    }
}

extension QuantizationMode {
    var studioShortLabel: String { self == .balanced ? studioLabel : shortLabel }

    var studioLabel: String {
        switch self {
        case .int4: String(localized: "4-bit · Faster")
        case .balanced: String(localized: "Balanced")
        case .int8: String(localized: "8-bit · Higher accuracy")
        }
    }
}

extension ModelVariant {
    var studioLabel: String {
        switch self {
        case .nano: "Nano FP16 · 913 MB"
        case .nanoQ8: "Nano Q8/Q4 · 485 MB"
        case .nanoCompact: String(localized: "Nano Compact · 3-bit · 210 MB")
        case .nanoCoreML: "Nano Core ML · 519 MB"
        case .kirinki110M: String(localized: "Kirinki-110M · English · 74 MB")
        case .full215B: String(localized: "Transcribe 2.0 · 2.15B · 4.27 GB")
        }
    }
}

extension ModelBundleKind {
    var studioLabel: String {
        switch self {
        case .standardFP16: "Nano FP16"
        case .quantized: "Nano Q8/Q4"
        case .compact3Bit: String(localized: "Compact 3-bit")
        case .coreMLNano: "Nano Core ML (ANE)"
        case .kirinki110M: String(localized: "Kirinki-110M (English)")
        case .full215B: String(localized: "Full model (2.15B)")
        }
    }
}

extension ModifierPTTKey {
    var studioLabel: String {
        switch self {
        case .rightOption: String(localized: "Right Option (⌥)")
        case .fnGlobe: String(localized: "Fn / Globe")
        case .rightCommand: String(localized: "Right Command (⌘)")
        case .rightControl: String(localized: "Right Control (⌃)")
        case .disabled: String(localized: "Disabled")
        }
    }
}

extension HUDPosition {
    var studioLabel: String {
        switch self {
        case .nearCursor: String(localized: "Near the text cursor")
        case .bottomCenter: String(localized: "Bottom center")
        case .topCenter: String(localized: "Top center")
        }
    }
}

extension TranscriptionStage {
    var studioLabel: String {
        switch self {
        case .loadingModel: String(localized: "Loading model…")
        case .decoding: String(localized: "Decoding audio")
        case .transcribing: String(localized: "Transcribing")
        case .polishing: String(localized: "Editing with Apple Intelligence")
        case .saving: String(localized: "Saving to history")
        }
    }
}

extension PasteOutcome {
    var statusIcon: String {
        switch self {
        case .insertedDirectly, .pasted: "checkmark.circle.fill"
        case .savedToHistory: "clock.arrow.circlepath"
        case .copiedSecureInput: "lock.shield.fill"
        case .copiedFocusChanged: "macwindow.badge.plus"
        case .copiedNotEditableTarget: "cursorarrow.click.badge.clock"
        case .copiedNoAccessibility, .copiedOnly: "doc.on.clipboard.fill"
        case .failed: "exclamationmark.triangle.fill"
        }
    }

    var statusTint: Color {
        switch self {
        case .insertedDirectly, .pasted: .green
        case .copiedSecureInput, .copiedFocusChanged, .copiedNotEditableTarget: .orange
        case .copiedNoAccessibility, .copiedOnly, .savedToHistory: .blue
        case .failed: .red
        }
    }

    var studioLabel: String {
        switch self {
        case .insertedDirectly: String(localized: "Inserted")
        case .pasted: String(localized: "Pasted")
        case .copiedSecureInput: String(localized: "Copied · Secure input")
        case .copiedNoAccessibility: String(localized: "Copied · Allow Accessibility to paste")
        case .copiedFocusChanged: String(localized: "Copied · Focus changed")
        case .copiedNotEditableTarget: String(localized: "Copied · No text field")
        case .copiedOnly: String(localized: "Copied")
        case .savedToHistory: String(localized: "Saved to History")
        case let .failed(reason): reason
        }
    }
}

extension FoundationModelsAvailability {
    var studioLabel: String {
        switch self {
        case .available: String(localized: "Ready on this Mac")
        case .deviceNotEligible: String(localized: "This Mac doesn’t support Apple Intelligence.")
        case .appleIntelligenceNotEnabled: String(localized: "Turn on Apple Intelligence in System Settings.")
        case .modelNotReady: String(localized: "The model is still being prepared.")
        case .unavailable: String(localized: "Apple Intelligence is unavailable.")
        }
    }
}

extension SubtitleExportFormat {
    var studioLabel: String {
        switch self {
        case .txt: String(localized: "Plain Text (.txt)")
        case .srt: String(localized: "SubRip Subtitles (.srt)")
        case .vtt: String(localized: "WebVTT Subtitles (.vtt)")
        case .json: String(localized: "Word Timing (.json)")
        }
    }
}

extension CloudSyncStatus {
    var studioLabel: String {
        switch self {
        case .disabled: String(localized: "iCloud sync is off")
        case .unavailable: String(localized: "iCloud is unavailable. Check your account and this app’s iCloud access.")
        case let .synced(_, count): String(localized: "Synced items · \(count)")
        case let .failed(message): String(localized: "Sync failed · \(message)")
        }
    }
}

// Preserve the source stored by each platform, including legacy keyboard labels.
private func localizedSource(_ name: String) -> String {
    switch name {
    case "Microphone", "iOS Mic": String(localized: "Microphone")
    case "WAL Recovery": String(localized: "Recovered audio")
    case "Keyboard", "Teclado": String(localized: "Keyboard")
    default: name
    }
}

extension HistoryEntry {
    var displaySource: String { localizedSource(sourceName) }
    var isMicrophoneSource: Bool { sourceName == "Microphone" || sourceName == "iOS Mic" }
}

extension TranscriptionProgress {
    var displaySource: String { localizedSource(sourceName) }
    var isMicrophoneSource: Bool { sourceName == "Microphone" }
}

extension TimingMetrics {
    var studioSummary: String {
        let audio = audioSeconds.formatted(.number.precision(.fractionLength(1))) + " s"
        let time = totalMs < 1000
            ? totalMs.formatted(.number.precision(.fractionLength(0))) + " ms"
            : (totalMs / 1000).formatted(.number.precision(.fractionLength(1))) + " s"
        let speed = rtfx.formatted(.number.precision(.fractionLength(0)))
        return String(localized: "\(audio) in \(time) (\(speed)×)")
    }
}
