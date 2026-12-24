import Foundation
import SussurroCore

/// The bundled word lists stay mapped. Only words that match become Strings.
struct GlideVocabulary: Sendable {
    let lexicon: KeyboardLexicon
    private let decoder: KeyboardGlideDecoder

    @concurrent static func readIndexes(in bundle: Bundle) async -> GlideVocabulary {
        func file(_ name: String) -> Data {
            bundle.url(forResource: name, withExtension: "txt").flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) } ?? Data()
        }
        let lexicon = KeyboardLexicon(portuguese: file("Lexicon-pt_br"), english: file("Lexicon-en"))
        return GlideVocabulary(lexicon: lexicon, decoder: KeyboardGlideDecoder(portuguese: file("Glide-pt_br"), english: file("Glide-en"),
                                                                              lexicon: lexicon))
    }

    func suggestions(path: [CGPoint], centers: [Character: CGPoint], language: SupportedLanguage) -> [String] {
        decoder.suggestions(path: path, centers: centers, language: language)
    }
}
