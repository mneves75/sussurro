import Foundation
import SussurroCore
import Testing

struct KeyboardGlideTests {
    private let decoder = KeyboardGlideDecoder()
    private let centers: [Character: CGPoint] = {
        var keys: [Character: CGPoint] = [:]
        for (row, letters) in ["qwertyuiop", "asdfghjkl", "zxcvbnm"].enumerated() {
            for (column, letter) in letters.enumerated() {
                let x = 20 + 39 * column + [0, 19, 58][row]
                keys[letter] = CGPoint(x: CGFloat(x), y: CGFloat(26 + 52 * row))
            }
        }
        return keys
    }()

    @Test func recognizesNoisyBilingualPathsAndPreservesSpelling() {
        let words = ["olá", "olha", "olga", "hero", "carro", "copo", "hello", "coração", "você", "café"]
        for (keys, expected) in [("ola", "olá"), ("helo", "hello"), ("coracao", "coração"), ("voce", "você"), ("cafe", "café")] {
            let path = keys.compactMap { centers[$0] }.flatMap { point in
                [CGPoint(x: point.x - 4, y: point.y + 2), CGPoint(x: point.x - 3, y: point.y + 3)]
            }
            #expect(decoder.suggestions(path: path, centers: centers, candidates: words).first == expected)
        }
    }

    @Test func aStraightSwipeRetainsCandidatePriorityForIndistinguishableWords() {
        let greeting = "ola".compactMap { centers[$0] }.flatMap { [$0, CGPoint(x: $0.x + 3, y: $0.y - 3)] }
        #expect(decoder.suggestions(path: greeting, centers: centers, candidates: ["olá", "olha", "olga"]).first == "olá")
        let path = "tyuiio".compactMap { centers[$0] }
        let words = ["two", "too", "TOO", "tô", "to", "tó"]
        #expect(decoder.suggestions(path: path, centers: centers, candidates: words) == ["too", "tô", "to"])
    }

    @Test func equivalentGlidesFollowEveryPriorityOrder() {
        let words = ["too", "tô", "to"]
        for first in words {
            for second in words where first != second {
                let order = [first, second] + words.filter { $0 != first && $0 != second }
                for repetitions in 1...6 {
                    let path = ("tyu" + String(repeating: "i", count: repetitions) + "o").compactMap { centers[$0] }
                    let actual = decoder.suggestions(path: path, centers: centers, candidates: order)
                    #expect(actual == order)
                }
            }
        }
    }

    @Test func rejectsUnrelatedPathsEvenWithMatchingEndpoints() {
        for keys in ["hqzo", "hhh", "hho"] {
            let path = keys.compactMap { centers[$0] }
            #expect(decoder.suggestions(path: path, centers: centers, candidates: ["hello", "hero"]).isEmpty)
        }
    }
}
