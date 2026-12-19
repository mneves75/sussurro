import Foundation

public struct SubtitleCue: Equatable, Sendable {
    public let index: Int
    public let start: Double
    public let end: Double
    public let text: String
}

public enum SubtitleExportFormat: String, CaseIterable, Identifiable, Sendable {
    case txt
    case srt
    case vtt
    case json

    public var id: String { rawValue }

    public var fileExtension: String { rawValue }

    public var displayName: String {
        switch self {
        case .txt: "Plain Text (.txt)"
        case .srt: "SubRip Subtitles (.srt)"
        case .vtt: "WebVTT Subtitles (.vtt)"
        case .json: "Word Timestamps JSON (.json)"
        }
    }
}

public enum SubtitleFormatter {
    public static func buildCues(
        words: [TimedWord],
        maxGapSeconds: Double = 0.65,
        maxCueDuration: Double = 4.5,
        maxCharacters: Int = 56
    ) -> [SubtitleCue] {
        guard !words.isEmpty else { return [] }
        var cues: [SubtitleCue] = []
        var bucket: [TimedWord] = []
        var charCount = 0

        func flush() {
            guard let first = bucket.first, let last = bucket.last else { return }
            let text = bucket.map(\.text).joined(separator: " ")
            cues.append(SubtitleCue(
                index: cues.count + 1,
                start: max(0, first.start),
                end: max(first.start, last.end),
                text: text
            ))
            bucket.removeAll(keepingCapacity: true)
            charCount = 0
        }

        for word in words {
            if let prev = bucket.last, let first = bucket.first {
                let gap = word.start - prev.end
                let projectedDur = word.end - first.start
                let projectedChars = charCount + 1 + word.text.count
                if gap > maxGapSeconds || projectedDur > maxCueDuration || projectedChars > maxCharacters {
                    flush()
                }
            }
            bucket.append(word)
            charCount += (bucket.count == 1 ? 0 : 1) + word.text.count
        }
        flush()
        return cues
    }

    public static func formatSRT(words: [TimedWord], fallbackText: String) -> String {
        let cues = buildCues(words: words)
        guard !cues.isEmpty else {
            return "1\n00:00:00,000 --> 00:00:02,000\n\(fallbackText)\n"
        }
        return cues.map { cue in
            "\(cue.index)\n\(formatTimestamp(cue.start, comma: true)) --> \(formatTimestamp(cue.end, comma: true))\n\(cue.text)"
        }.joined(separator: "\n\n") + "\n"
    }

    public static func formatVTT(words: [TimedWord], fallbackText: String) -> String {
        let cues = buildCues(words: words)
        guard !cues.isEmpty else {
            return "WEBVTT\n\n00:00:00.000 --> 00:00:02.000\n\(fallbackText)\n"
        }
        let body = cues.map { cue in
            "\(formatTimestamp(cue.start, comma: false)) --> \(formatTimestamp(cue.end, comma: false))\n\(cue.text)"
        }.joined(separator: "\n\n")
        return "WEBVTT\n\n\(body)\n"
    }

    public static func formatJSON(entry: HistoryEntry) -> String {
        struct Payload: Encodable {
            let text: String
            let rawText: String
            let language: String
            let mode: String
            let audioSeconds: Double
            let totalMs: Double
            let rtfx: Double
            let words: [TimedWord]
        }
        let payload = Payload(
            text: entry.preferredTranscript,
            rawText: entry.rawText,
            language: entry.language.rawValue,
            mode: entry.mode.rawValue,
            audioSeconds: entry.timing.audioSeconds,
            totalMs: entry.timing.totalMs,
            rtfx: entry.timing.rtfx,
            words: entry.words
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(payload), let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    public static func exportString(entry: HistoryEntry, format: SubtitleExportFormat) -> String {
        switch format {
        case .txt: entry.preferredTranscript
        case .srt: formatSRT(words: entry.words, fallbackText: entry.preferredTranscript)
        case .vtt: formatVTT(words: entry.words, fallbackText: entry.preferredTranscript)
        case .json: formatJSON(entry: entry)
        }
    }

    public static func formatTimestamp(_ seconds: Double, comma: Bool) -> String {
        let clamped = seconds.isFinite ? max(0.0, min(1_000_000_000.0, seconds)) : 0.0
        let totalMs = Int((clamped * 1000.0).rounded())
        let h = totalMs / 3_600_000
        let m = (totalMs % 3_600_000) / 60_000
        let s = (totalMs % 60_000) / 1_000
        let ms = totalMs % 1_000
        let sep = comma ? "," : "."
        func twoDigits(_ value: Int) -> String {
            value < 10 ? "0\(value)" : String(value)
        }
        return "\(twoDigits(h)):\(twoDigits(m)):\(twoDigits(s))\(sep)\(ms / 100)\(twoDigits(ms % 100))"
    }

    /// O(log N) binary search for the active word index at `time` seconds inside sorted `words`.
    public static func activeWordIndex(at time: Double, in words: [TimedWord]) -> Int? {
        guard !words.isEmpty else { return nil }
        var low = 0
        var high = words.count - 1
        var candidate = -1

        while low <= high {
            let mid = (low + high) >> 1
            if words[mid].start <= time {
                candidate = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }

        guard candidate >= 0 else { return nil }
        let word = words[candidate]
        let effectiveEnd = max(word.end, word.start + 0.08)
        return time <= effectiveEnd ? candidate : nil
    }
}
