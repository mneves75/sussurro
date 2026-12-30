import Foundation
import SussurroCore
import Testing

struct KeyboardGlidePolicyTests {
    private let centers: [Character: CGPoint] = {
        var centers: [Character: CGPoint] = [:]
        for (row, keys) in ["qwertyuiop", "asdfghjkl", "zxcvbnm"].enumerated() {
            for (col, key) in keys.enumerated() { centers[key] = CGPoint(x: col, y: row) }
        }
        return centers
    }()

    @Test func geometricEvidenceReordersOnlyWhenContextIsUnclear() throws {
        // Two synthetic spellings. The more common one ends one key short.
        let words = KeyboardLexicon(portuguese: Data("q0 qt\nm0 meu\nXf xpto".utf8),
                                    english: Data("q5 qy\nXf xyz".utf8))
        let stroke = try [#require(centers["q"]), #require(centers["y"])]
        func decode(_ decoder: KeyboardGlideDecoder, after: String = "") -> [String] {
            decoder.words(along: stroke, centers: centers, lexicon: words, after: after, primary: .pt)
        }
        let trial = KeyboardGlideDecoder(languagePolicy: .geometry)
        #expect(decode(KeyboardGlideDecoder()) == ["qt", "qy"])
        #expect(decode(trial) == ["qy", "qt"])
        #expect(decode(trial, after: "meu ") == ["qt", "qy"])
    }

    @Test func identicalPathsKeepTheSelectedPriority() {
        let words = KeyboardLexicon(portuguese: Data("a2 até\nXf xpto".utf8),
                                    english: Data("a2 ate\nXf xyz".utf8))
        let stroke = "ate".compactMap { centers[$0] }
        let trial = KeyboardGlideDecoder(languagePolicy: .geometry)
        #expect(trial.words(along: stroke, centers: centers, lexicon: words, primary: .pt).first == "até")
        #expect(trial.words(along: stroke, centers: centers, lexicon: words, primary: .en).first == "ate")
    }
}
