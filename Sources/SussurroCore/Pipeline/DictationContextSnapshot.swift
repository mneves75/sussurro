import Foundation
#if os(macOS)
import AppKit
import ApplicationServices
#endif

/// Immutable per-dictation target context captured cleanly when recording starts.
/// Never logged or persisted to disk; used solely to route per-app polish styles and pass bounded context to on-device Apple Intelligence.
public struct DictationContextSnapshot: Equatable, Sendable {
    public static let maxBeforeCursorCharacters = 240

    public let frontmostPID: Int32?
    public let bundleIdentifier: String?
    public let appName: String?
    public let textBeforeCursor: String?

    public init(
        frontmostPID: Int32?,
        bundleIdentifier: String?,
        appName: String?,
        textBeforeCursor: String?
    ) {
        self.frontmostPID = frontmostPID
        self.bundleIdentifier = bundleIdentifier
        self.appName = appName
        self.textBeforeCursor = textBeforeCursor
    }

    public func resolvedPolishMode(defaultMode: PolishMode, overrides: [AppPolishOverride]) -> PolishMode {
        guard let bundleIdentifier else { return defaultMode }
        return overrides.first(where: { $0.bundleIdentifier == bundleIdentifier })?.polishMode ?? defaultMode
    }

    public func resolvedTerminalSingleLinePaste(defaultValue: Bool, overrides: [AppPolishOverride]) -> Bool {
        guard let bundleIdentifier else { return defaultValue }
        return overrides.first(where: { $0.bundleIdentifier == bundleIdentifier })?.terminalSingleLinePaste ?? defaultValue
    }

    public func resolvedAutoSubmitKey(defaultKey: AutoSubmitKey, overrides: [AppPolishOverride]) -> AutoSubmitKey {
        guard let bundleIdentifier else { return defaultKey }
        if let overrideKey = overrides.first(where: { $0.bundleIdentifier == bundleIdentifier })?.autoSubmitKey,
           overrideKey != .off {
            return overrideKey
        }
        return defaultKey
    }

    /// Trims and bounds preceding cursor text strictly within `maxBeforeCursorCharacters` UTF-16 units and never past `caretUTF16Location`.
    public static func sliceBeforeCursor(fullText: String, caretUTF16Location: Int) -> String? {
        let nsText = fullText as NSString
        guard nsText.length > 0, caretUTF16Location > 0 else { return nil }
        var end = min(caretUTF16Location, nsText.length)
        if end < nsText.length {
            let endSeq = nsText.rangeOfComposedCharacterSequence(at: end)
            // If caret lands inside a multi-unit grapheme cluster, exclude the incomplete cluster.
            if endSeq.location < end {
                end = endSeq.location
            }
        }
        guard end > 0 else { return nil }

        var start = max(0, end - maxBeforeCursorCharacters)
        if start > 0 {
            let startSeq = nsText.rangeOfComposedCharacterSequence(at: start)
            if startSeq.location < start {
                start = min(end, NSMaxRange(startSeq))
            }
        }
        guard start < end else { return nil }

        let slice = nsText.substring(with: NSRange(location: start, length: end - start))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return slice.isEmpty ? nil : slice
    }

    #if os(macOS)
    @MainActor
    public static func captureFrontmost() -> DictationContextSnapshot {
        let app = NSWorkspace.shared.frontmostApplication
        let pid = app?.processIdentifier
        let bundleID = app?.bundleIdentifier
        let appName = app?.localizedName

        var preceding: String?
        if let pid,
           AXIsProcessTrusted(),
           let snapshot = PasteVerifier.readFocusedTextAndSelection(expectedPID: pid),
           snapshot.selection.location != NSNotFound {
            preceding = sliceBeforeCursor(fullText: snapshot.text, caretUTF16Location: snapshot.selection.location)
        }

        return DictationContextSnapshot(
            frontmostPID: pid,
            bundleIdentifier: bundleID,
            appName: appName,
            textBeforeCursor: preceding
        )
    }
    #endif
}
