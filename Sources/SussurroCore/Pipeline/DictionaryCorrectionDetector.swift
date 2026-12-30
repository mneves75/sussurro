import Foundation

public struct DictionaryCorrectionSuggestion: Equatable, Sendable, Identifiable {
    public let id: UUID
    public let heard: String
    public let corrected: String

    public init(id: UUID = UUID(), heard: String, corrected: String) {
        self.id = id
        self.heard = heard
        self.corrected = corrected
    }
}

public struct DictionaryTextDelta: Equatable, Sendable {
    public let oldRange: NSRange
    public let newRange: NSRange

    public init(oldRange: NSRange, newRange: NSRange) {
        self.oldRange = oldRange
        self.newRange = newRange
    }
}

/// Pure edit-in-place diff analyzer detecting user corrections inside a freshly pasted transcript.
public enum DictionaryCorrectionDetector {
    private static let trimSet = CharacterSet.whitespacesAndNewlines.union(
        CharacterSet(charactersIn: ".,!?;:\"“”‘’()[]{}<>")
    )
    private static let boundarySet = CharacterSet.whitespacesAndNewlines.union(
        CharacterSet(charactersIn: ",!?;:\"“”()[]{}<>")
    )
    public static let minTokenLength = 2
    public static let maxTokenLength = 40
    public static let maxWordsInPhrase = 3

    public static func textChange(before: String, after: String) -> DictionaryTextDelta? {
        guard before != after else { return nil }
        let oldStr = before as NSString
        let newStr = after as NSString
        let shared = min(oldStr.length, newStr.length)

        var prefix = 0
        while prefix < shared, oldStr.character(at: prefix) == newStr.character(at: prefix) {
            prefix += 1
        }

        var suffix = 0
        let oldRemaining = oldStr.length - prefix
        let newRemaining = newStr.length - prefix
        while suffix < min(oldRemaining, newRemaining),
              oldStr.character(at: oldStr.length - suffix - 1) == newStr.character(at: newStr.length - suffix - 1) {
            suffix += 1
        }

        return DictionaryTextDelta(
            oldRange: NSRange(location: prefix, length: oldStr.length - prefix - suffix),
            newRange: NSRange(location: prefix, length: newStr.length - prefix - suffix)
        )
    }

    public static func detectSuggestion(
        before: String,
        after: String,
        insertedRange: NSRange,
        existingRules: [ReplacementRule]
    ) -> DictionaryCorrectionSuggestion? {
        guard insertedRange.location != NSNotFound,
              insertedRange.length > 0,
              NSMaxRange(insertedRange) <= (before as NSString).length,
              let delta = textChange(before: before, after: after) else {
            return nil
        }

        let beforeNS = before as NSString
        let afterNS = after as NSString
        let insertedEnd = NSMaxRange(insertedRange)
        let isPureWordCompletionAtEnd = delta.oldRange.length == 0
            && delta.oldRange.location == insertedEnd
            && !afterNS.substring(with: delta.newRange).contains(where: \.isWhitespace)

        let insideInserted: Bool = if delta.oldRange.length == 0 {
            (delta.oldRange.location >= insertedRange.location && delta.oldRange.location < insertedEnd)
                || isPureWordCompletionAtEnd
        } else {
            delta.oldRange.location >= insertedRange.location && NSMaxRange(delta.oldRange) <= insertedEnd
        }
        guard insideInserted else { return nil }

        // Reject pure word insertions at a word boundary (e.g. "hello world" -> "hello big world"),
        // while keeping intra-word typos ("helo" -> "hello"), trailing completions ("Sussurr" -> "Sussurro"),
        // and split-word fixes ("supermarket" -> "super market").
        if delta.oldRange.length == 0 {
            let insertedText = afterNS.substring(with: delta.newRange)
            if insertedText.contains(where: \.isWhitespace) {
                let loc = delta.oldRange.location
                let charBefore = loc > 0 ? UnicodeScalar(beforeNS.character(at: loc - 1)) : nil
                let charAfter = loc < beforeNS.length ? UnicodeScalar(beforeNS.character(at: loc)) : nil
                let insideSingleWord = (charBefore.map { !boundarySet.contains($0) } ?? false)
                    && (charAfter.map { !boundarySet.contains($0) } ?? false)
                if !insideSingleWord {
                    return nil
                }
            }
        }

        let oldTokenRange = expandedTokenRange(in: before, around: delta.oldRange)
        let newTokenRange = expandedTokenRange(in: after, around: delta.newRange)
        guard oldTokenRange.location >= insertedRange.location,
              NSMaxRange(oldTokenRange) <= insertedEnd else {
            return nil
        }

        let heard = cleanCandidate(beforeNS.substring(with: oldTokenRange))
        let corrected = cleanCandidate(afterNS.substring(with: newTokenRange))
        guard isEligiblePair(heard: heard, corrected: corrected, existingRules: existingRules) else {
            return nil
        }
        return DictionaryCorrectionSuggestion(heard: heard, corrected: corrected)
    }

    private static func isEligiblePair(heard: String, corrected: String, existingRules: [ReplacementRule]) -> Bool {
        guard heard != corrected,
              heard.count >= minTokenLength, heard.count <= maxTokenLength,
              corrected.count >= minTokenLength, corrected.count <= maxTokenLength else {
            return false
        }
        guard heard.contains(where: \.isLetter), corrected.contains(where: \.isLetter) else {
            return false
        }
        let heardWords = heard.split(whereSeparator: \.isWhitespace).count
        let correctedWords = corrected.split(whereSeparator: \.isWhitespace).count
        guard heardWords <= maxWordsInPhrase, correctedWords <= maxWordsInPhrase else {
            return false
        }
        let normalizedHeard = heard.lowercased()
        let alreadyCovered = existingRules.contains {
            $0.find.lowercased() == normalizedHeard && $0.replace == corrected
        }
        return !alreadyCovered
    }

    private static func cleanCandidate(_ raw: String) -> String {
        raw.trimmingCharacters(in: trimSet)
    }

    private static func expandedTokenRange(in text: String, around range: NSRange) -> NSRange {
        let nsText = text as NSString
        guard nsText.length > 0 else { return NSRange(location: 0, length: 0) }
        var start = max(0, min(range.location, nsText.length))
        var end = max(start, min(NSMaxRange(range), nsText.length))

        while start > 0 {
            let scalarVal = nsText.character(at: start - 1)
            if let scalar = UnicodeScalar(scalarVal), boundarySet.contains(scalar) {
                break
            }
            start -= 1
        }
        while end < nsText.length {
            let scalarVal = nsText.character(at: end)
            if let scalar = UnicodeScalar(scalarVal), boundarySet.contains(scalar) {
                break
            }
            end += 1
        }
        return NSRange(location: start, length: max(0, end - start))
    }
}

#if os(macOS)
import AppKit

/// Strictly bounded post-paste watcher: performs at most 3 AX snapshots over 14 seconds after a confirmed paste
/// into an editable non-secure field, auto-cancelling on app switch or new recording (0% idle CPU).
@MainActor
public final class PostPasteCorrectionMonitor {
    private var watchTask: Task<Void, Never>?

    typealias Sample = (text: String, selection: NSRange)
    private let currentFocus: @MainActor (pid_t?) -> DeliveryFocus?
    private let read: @MainActor (DeliveryFocus) -> Sample?
    private let checkpoints: [Duration]

    public convenience init() {
        self.init(
            currentFocus: DeliveryFocus.capture,
            read: { PasteVerifier.readFocusedTextAndSelection(expectedPID: $0.pid, expectedFocus: $0) },
            checkpoints: [.seconds(3), .seconds(4), .seconds(7)]
        )
    }

    init(
        currentFocus: @escaping @MainActor (pid_t?) -> DeliveryFocus?,
        read: @escaping @MainActor (DeliveryFocus) -> Sample?,
        checkpoints: [Duration]
    ) {
        self.currentFocus = currentFocus
        self.read = read
        self.checkpoints = checkpoints
    }

    private func sample(_ focus: DeliveryFocus) -> Sample? {
        guard focus.field != nil, focus.matches(currentFocus(focus.pid)) else { return nil }
        return read(focus)
    }

    public func cancel() {
        watchTask?.cancel()
        watchTask = nil
    }

    public func beginWatching(
        focus: DeliveryFocus,
        pastedText: String,
        existingRulesProvider: @escaping @MainActor () -> [ReplacementRule],
        onSuggestion: @escaping @MainActor (DictionaryCorrectionSuggestion) -> Void
    ) {
        cancel()
        let normalizedPasted = pastedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedPasted.isEmpty,
              let baseline = sample(focus) else {
            return
        }

        let nsBaseline = baseline.text as NSString
        let guessedLocation = max(0, baseline.selection.location - (normalizedPasted as NSString).length)
        let exactRange = nsBaseline.range(
            of: normalizedPasted,
            options: [],
            range: NSRange(
                location: max(0, guessedLocation - 16),
                length: min(nsBaseline.length - max(0, guessedLocation - 16), (normalizedPasted as NSString).length + 32)
            )
        )
        guard exactRange.location != NSNotFound else { return }

        watchTask = Task { @MainActor [weak self, checkpoints] in
            for delay in checkpoints {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self,
                      let current = self.sample(focus) else {
                    return
                }
                let rules = existingRulesProvider()
                if let suggestion = DictionaryCorrectionDetector.detectSuggestion(
                    before: baseline.text,
                    after: current.text,
                    insertedRange: exactRange,
                    existingRules: rules
                ) {
                    guard focus.matches(self.currentFocus(focus.pid)) else { return }
                    onSuggestion(suggestion)
                    return
                }
            }
        }
    }
}
#endif
