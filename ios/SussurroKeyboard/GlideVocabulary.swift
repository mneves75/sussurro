import Foundation
import SussurroCore

/// The two small UTF-8 indexes stay mapped. Only words with matching endpoints become Strings.
struct GlideVocabulary: Sendable {
    @concurrent static func readIndexes(in bundle: Bundle) async -> GlideVocabulary {
        GlideVocabulary(portuguese: load("pt_br", in: bundle), english: load("en", in: bundle))
    }

    private let portuguese: [String: Data]
    private let english: [String: Data]

    private static func load(_ language: String, in bundle: Bundle) -> [String: Data] {
        guard let url = bundle.url(forResource: "Glide-\(language)", withExtension: "txt"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [:] }
        var result: [String: Data] = [:]
        for line in data.split(separator: 10) where line.count > 3 {
            result[String(decoding: line.prefix(2), as: UTF8.self)] = line.dropFirst(3)
        }
        return result
    }

    /// Use the two endpoint buckets only. A literal or tied best match vetoes the fallback.
    func correction(for lower: String) -> String? {
        guard (5...18).contains(lower.utf8.count), lower.utf8.allSatisfy({ (97...122).contains($0) }),
              let first = lower.first, let last = lower.last else { return nil }
        let pair = String([first, last])
        let typed = Array(lower.utf8)
        var best: String?
        var bestRank = Int.max
        for index in [portuguese, english] {
            guard let bucket = index[pair] else { continue }
            for bytes in bucket.split(separator: 32) where bytes.count >= typed.count - 1 {
                let word = String(decoding: bytes, as: UTF8.self)
                if word == lower { return nil }
                guard abs(word.count - typed.count) <= 1 else { continue }
                let folded = word.folding(options: .diacriticInsensitive, locale: nil)
                guard let rank = Self.matchRank(typed, Array(folded.utf8)) else { continue }
                if rank < bestRank {
                    best = word
                    bestRank = rank
                } else if rank == bestRank && best != word {
                    best = nil
                }
            }
        }
        return best
    }

    /// Prefer accent restoration and adjacent swaps. Reserve less specific edits for longer tokens.
    private static func matchRank(_ typed: [UInt8], _ word: [UInt8]) -> Int? {
        let n = min(typed.count, word.count)
        var i = 0
        while i < n && typed[i] == word[i] { i += 1 }
        if typed.count == word.count {
            if i == n { return 0 }
            if i + 1 < n, typed[i] == word[i + 1], typed[i + 1] == word[i],
               typed[(i + 2)...] == word[(i + 2)...] { return 1 }
            return n >= 7 && typed[(i + 1)...] == word[(i + 1)...] ? 3 : nil
        }
        let (short, long) = typed.count < word.count ? (typed, word) : (word, typed)
        guard long.count == n + 1, short[i...] == long[(i + 1)...] else { return nil }
        if i > 0 && long[i - 1] == long[i] { return 2 }
        return n >= 7 ? 3 : nil
    }

    func suggestions(path: [CGPoint], centers: [Character: CGPoint], language: SupportedLanguage) -> [String] {
        KeyboardGlideDecoder().suggestions(path: path, centers: centers,
                                           candidates: candidates(path: path, centers: centers, language: language))
    }

    /// Diagnostics only: candidate count plus each candidate's first failing decoder guard.
    func diagnose(path: [CGPoint], centers: [Character: CGPoint], language: SupportedLanguage) -> String {
        let words = candidates(path: path, centers: centers, language: language)
        let counts = KeyboardGlideDecoder().rejections(path: path, centers: centers, candidates: words)
        return "candidates=\(words.count) " + counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
    }

    private func candidates(path: [CGPoint], centers: [Character: CGPoint], language: SupportedLanguage) -> [String] {
        guard let start = path.first, let end = path.last,
              let q = centers["q"], let w = centers["w"] else { return [] }
        // Near a key edge the rest of the trace can disambiguate adjacent letters.
        let pitch = hypot(q.x - w.x, q.y - w.y)
        func nearby(_ point: CGPoint) -> [Character] {
            var ranked = centers.map { letter, center -> (key: Character, distance: CGFloat) in
                (letter, hypot(center.x - point.x, center.y - point.y))
            }
            ranked.sort { $0.distance == $1.distance ? $0.key < $1.key : $0.distance < $1.distance }
            // Only the decoder may reject the closest key, including lifts in a row gap.
            let count = ranked.count > 1 && ranked[1].distance <= pitch * 0.85 ? 2 : 1
            return ranked.prefix(count).map { $0.key }
        }
        let starts = nearby(start)
        let ends = nearby(end)
        let indexes = language == .en ? [english, portuguese] : [portuguese, english]
        var words: [String] = []
        for first in starts {
            for last in ends {
                let pair = String([first, last])
                for index in indexes {
                    guard let bucket = index[pair] else { continue }
                    words += bucket.split(separator: 32).map { String(decoding: $0, as: UTF8.self) }
                }
            }
        }
        return words
    }
}
