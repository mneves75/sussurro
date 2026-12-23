import Foundation
import SussurroCore

/// The bundled word lists stay mapped. Only words that match become Strings.
struct GlideVocabulary: Sendable {
    @concurrent static func readIndexes(in bundle: Bundle) async -> GlideVocabulary {
        GlideVocabulary(portuguese: load("pt_br", in: bundle), english: load("en", in: bundle),
                        lexicon: KeyboardLexicon(portuguese: file("Lexicon-pt_br", in: bundle), english: file("Lexicon-en", in: bundle)))
    }

    private let portuguese: [String: Data]
    private let english: [String: Data]
    let lexicon: KeyboardLexicon

    private static func file(_ name: String, in bundle: Bundle) -> Data {
        bundle.url(forResource: name, withExtension: "txt").flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) } ?? Data()
    }

    private static func load(_ language: String, in bundle: Bundle) -> [String: Data] {
        var result: [String: Data] = [:]
        for line in file("Glide-\(language)", in: bundle).split(separator: 10) where line.count > 3 {
            result[String(decoding: line.prefix(2), as: UTF8.self)] = line.dropFirst(3)
        }
        return result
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
        guard lexicon.isReady, let start = path.first, let end = path.last,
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
                    for bytes in bucket.split(separator: 32) {
                        let word = String(decoding: bytes, as: UTF8.self)
                        if lexicon.allowsSuggestion(word) { words.append(word) }
                    }
                }
            }
        }
        return words
    }
}
