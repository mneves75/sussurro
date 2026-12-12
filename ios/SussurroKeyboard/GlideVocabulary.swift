import Foundation
import SussurroCore

/// The two small UTF-8 indexes stay mapped. Only words with matching endpoints become Strings.
struct GlideVocabulary: Sendable {
    @concurrent static func readIndexes() async -> GlideVocabulary {
        GlideVocabulary()
    }

    private let portuguese = load("pt_br")
    private let english = load("en")

    private static func load(_ language: String) -> [String: Data] {
        guard let url = Bundle.main.url(forResource: "Glide-\(language)", withExtension: "txt"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return [:] }
        var result: [String: Data] = [:]
        for line in data.split(separator: 10) where line.count > 3 {
            result[String(decoding: line.prefix(2), as: UTF8.self)] = line.dropFirst(3)
        }
        return result
    }

    func suggestions(path: [CGPoint], centers: [Character: CGPoint], language: SupportedLanguage) -> [String] {
        guard let start = path.first, let end = path.last else { return [] }
        func nearest(_ point: CGPoint) -> Character? {
            centers.min { a, b in
                hypot(a.value.x - point.x, a.value.y - point.y) < hypot(b.value.x - point.x, b.value.y - point.y)
            }?.key
        }
        guard let first = nearest(start), let last = nearest(end) else { return [] }
        let pair = String([first, last])
        let indexes = language == .en ? [english, portuguese] : [portuguese, english]
        let words = indexes.flatMap { index in
            index[pair]?.split(separator: 32).map { String(decoding: $0, as: UTF8.self) } ?? []
        }
        return KeyboardGlideDecoder().suggestions(path: path, centers: centers, candidates: words)
    }
}
