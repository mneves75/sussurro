import Foundation
import SussurroCore
import Testing

struct KeyboardGlideTests {
    private let decoder = KeyboardGlideDecoder()
    private let centers: [Character: CGPoint] = {
        var keys: [Character: CGPoint] = [:]
        for (row, letters) in ["qwertyuiop", "asdfghjkl", "zxcvbnm"].enumerated() {
            for (column, letter) in letters.enumerated() {
                let x = 20 + 34 * column + [0, 17, 51][row]
                keys[letter] = CGPoint(x: CGFloat(x), y: CGFloat(70 + 45 * row))
            }
        }
        return keys
    }()

    @Test func recognizesNoisyBilingualPathsAndPreservesSpelling() {
        let words = ["hero", "carro", "copo", "hello", "coração", "você", "café"]
        for (keys, expected) in [("helo", "hello"), ("coracao", "coração"), ("voce", "você"), ("cafe", "café")] {
            let path = keys.compactMap { centers[$0] }.flatMap { point in
                [CGPoint(x: point.x - 4, y: point.y + 2), CGPoint(x: point.x - 3, y: point.y + 3)]
            }
            #expect(decoder.suggestions(path: path, centers: centers, candidates: words).first == expected)
        }
    }

    @Test func aStraightSwipeRetainsCandidatePriorityForIndistinguishableWords() {
        let path = "tyuiio".compactMap { centers[$0] }
        let words = ["two", "too", "TOO", "tô", "to", "tó"]
        #expect(decoder.suggestions(path: path, centers: centers, candidates: words) == ["too", "tô", "to"])
    }

    @Test func rejectsUnrelatedPathsEvenWithMatchingEndpoints() {
        for keys in ["hqzo", "hhh", "hho"] {
            let path = keys.compactMap { centers[$0] }
            #expect(decoder.suggestions(path: path, centers: centers, candidates: ["hello", "hero"]).isEmpty)
        }
    }
}
