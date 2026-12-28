import Foundation
@testable import SussurroCore
import Testing

/// Guards the indexed `WordBeamIndex` lookup and range-DFS neighbor search against the original linear `scan`
/// algorithms on the real shipped word lists.
@Suite("RankedWords index equivalence")
struct RankedWordsIndexTests {
    private static let ptData = Data(shipped("Lexicon-pt_br").utf8)
    private static let enData = Data(shipped("Lexicon-en").utf8)

    private static func shipped(_ name: String) -> String {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return (try? String(contentsOf: root.appending(path: "ios/SussurroKeyboard/\(name).txt"), encoding: .utf8)) ?? ""
    }

    private static func refLength(_ typed: [UInt8], in word: UnsafeRawBufferPointer, anyAccent: Bool) -> Int? {
        var index = 0
        for key in typed {
            guard let letter = RankedWords.letter(in: word, at: &index),
                  letter == key || (anyAccent && TypingDistance.plain(letter) == key) else { return nil }
        }
        return index
    }

    private static func refMatch(_ rw: RankedWords, _ typed: [UInt8], anyAccent: Bool) -> RankedWords.Match? {
        guard let first = typed.first else { return nil }
        var found: RankedWords.Match?
        rw.scan(first) { bytes, line, index in
            if refLength(typed, in: bytes, anyAccent: anyAccent) == bytes.count {
                let isVulgar = line.octave == 15
                found = RankedWords.Match(word: String(decoding: bytes, as: UTF8.self),
                                          rank: isVulgar ? RankedWords.unlisted : line.rank(of: index),
                                          isReviewed: line.isReviewed, isOffered: line.isOffered, isVulgar: isVulgar)
            }
            return found == nil
        }
        return found
    }

    private static func refCompletions(_ rw: RankedWords, _ typed: [UInt8], limit: Int) -> [String] {
        guard limit > 0, !typed.isEmpty else { return [] }
        var found: [String] = []
        rw.scan(typed[0], onlyOffered: true) { bytes, _, _ in
            if refLength(typed, in: bytes, anyAccent: true) != nil { found.append(String(decoding: bytes, as: UTF8.self)) }
            return found.count < limit
        }
        return found
    }

    private static func refNeighbors(_ rw: RankedWords, _ typed: [UInt8]) -> [String] {
        guard !typed.isEmpty else { return [] }
        var letters: [UInt8] = []
        var found: [String] = []
        rw.scan(typed[0]) { bytes, _, _ in
            if (-1...4).contains(bytes.count - typed.count) {
                RankedWords.spell(bytes, into: &letters)
                if TypingDistance.isOneSlip(typed, letters) { found.append(String(decoding: bytes, as: UTF8.self)) }
            }
            return true
        }
        guard typed.count > 2 else { return found }
        let starts = [[typed[1], typed[0]] + typed[2...]] + TypingDistance.neighbors(of: typed[0]).map { [$0] + typed[1...] }
        return found + (starts.map { refMatch(rw, $0, anyAccent: true)?.word } + [rw.derived(typed)?.word]).compactMap { $0 }
    }

    @Test func matchAndCompletionsMatchLinearScanOnShippedLists() {
        let pt = RankedWords(Self.ptData)
        let en = RankedWords(Self.enData)
        var pool: [String] = ["casa", "mundo", "coração", "voce", "está", "faca", "maçã", "são", "iPhone", "hello", "world"]
        for line in String(decoding: Self.ptData, as: UTF8.self).split(separator: "\n").prefix(220) {
            for word in line.dropFirst(3).split(separator: " ") where word.count >= 2 { pool.append(String(word).lowercased()) }
        }
        var rng = 0x9E37_79B9_7F4A_7C15 as UInt64
        func nextInt(_ upper: Int) -> Int {
            rng &+= 0x9E3779B97F4A7C15
            var z = rng
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return Int((z ^ (z >> 31)) % UInt64(upper))
        }
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz".utf8)
        for i in 0..<900 {
            var keys = TypingDistance.keys(pool[nextInt(pool.count)]) ?? []
            guard !keys.isEmpty else { continue }
            switch i % 5 {
            case 0: keys = Array(keys.prefix(max(1, nextInt(keys.count))))
            case 1: if keys.count > 2 { keys.swapAt(0, 1) }
            case 2: keys.removeLast()
            case 3: keys[0] = alphabet[nextInt(26)]
            default: break
            }
            let rw = i % 2 == 0 ? pt : en
            for anyAccent in [false, true] {
                let got = rw.match(keys, anyAccent: anyAccent)
                let expected = Self.refMatch(rw, keys, anyAccent: anyAccent)
                #expect(got?.word == expected?.word)
                #expect(got?.isOffered == expected?.isOffered)
                #expect(got?.isReviewed == expected?.isReviewed)
                #expect(got?.isVulgar == expected?.isVulgar)
                if let got, let expected { #expect(abs(got.rank - expected.rank) < 0.0001) }
            }
            if i < 250 {
                let prefix = Array(keys.prefix(min(keys.count, 2 + nextInt(3))))
                #expect(rw.completions(for: prefix, limit: 8).map(\.word) == Self.refCompletions(rw, prefix, limit: 8))
            }
        }
    }

    @Test func neighborsMatchLinearScanOnShippedLists() {
        let pt = RankedWords(Self.ptData)
        let en = RankedWords(Self.enData)
        var pool: [String] = []
        for line in String(decoding: Self.ptData, as: UTF8.self).split(separator: "\n").prefix(350) {
            for word in line.dropFirst(3).split(separator: " ") where word.count >= 3 && word.count <= 12 {
                pool.append(String(word).lowercased())
            }
        }
        var rng = 0x243F_6A88_85A3_08D3 as UInt64
        func nextInt(_ upper: Int) -> Int {
            rng &+= 0x9E3779B97F4A7C15
            var z = rng
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return Int((z ^ (z >> 31)) % UInt64(upper))
        }
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz".utf8)
        for i in 0..<320 {
            var keys = TypingDistance.keys(pool[nextInt(pool.count)]) ?? []
            guard keys.count > 2 else { continue }
            switch i % 4 {
            case 0:
                let a = nextInt(keys.count - 1)
                let b = nextInt(keys.count - 1)
                keys.swapAt(a, b)
            case 1: keys[0] = alphabet[nextInt(26)]
            case 2: keys.removeLast()
            default:
                let pos = nextInt(keys.count)
                keys[pos] = alphabet[nextInt(26)]
            }
            let rw = i % 2 == 0 ? pt : en
            #expect(rw.neighbors(of: keys).map(\.word) == Self.refNeighbors(rw, keys))
        }
    }

    @Test func contextRankingMatchesOriginalSplitOnSeparatorsAndSpaces() {
        let lex = KeyboardLexicon(portuguese: Self.ptData, english: Self.enData)
        let ptRW = RankedWords(Self.ptData)
        let enRW = RankedWords(Self.enData)
        let samples = [
            "", " ", "   ", "eu acho que ", "para a ", "in the ", "I think ", "hello world  ", "...",
            "' ' ''", "a", "a ", "the cat's ", "it's a test.", "one  two\tthree\n", "1234 abc def  ",
            "palavra", "palavra1", "a-b c_d", "olá mundo ", "consequências eletrodinâmicas palavras",
            "\r\n", "the cat\r\n", "\r\n\r\nhello\r\n", "one\r\ntwo\r\nthree\r\n", "x\r\n\r\n",
        ]
        var extras: [String] = []
        for base in samples {
            extras.append(base)
            extras.append(String(repeating: base, count: 3))
        }
        for text in extras {
            for primary in [SupportedLanguage.pt, SupportedLanguage.en] {
                let got = lex.ranking(after: text[...], primary: primary)
                let tail = text.suffix(48)[...]
                let words = tail.split { !$0.isLetter && $0 != "'" && $0 != "’" }.suffix(2)
                let lead = words.compactMap { TypingDistance.keys($0) }.reduce(0) {
                    $0 + (enRW.rank(of: $1, anyAccent: true) - ptRW.rank(of: $1, anyAccent: true))
                }
                let isClear = abs(lead) >= 4
                let expectedFirst: SupportedLanguage = isClear ? (lead > 0 ? .pt : .en) : primary
                #expect(got.first == expectedFirst, "context=\(text) primary=\(primary)")
                #expect(got.isClear == isClear, "context=\(text)")
            }
        }
    }

    @Test func scratchDistanceMatchesFreshBufferDistance() {
        let pairs: [([UInt8], [UInt8])] = [
            (Array("mundo".utf8), Array("mundo".utf8)),
            (Array("mundo".utf8), Array("mndo".utf8)),
            (Array("teh".utf8), Array("the".utf8)),
            (Array("woul".utf8), Array("would".utf8)),
            (Array("writting".utf8), Array("writing".utf8)),
        ]
        var a: [Double] = [], b: [Double] = [], c: [Double] = []
        for _ in 0..<40 {
            for (typed, word) in pairs {
                let fresh = TypingDistance.cost(typed, word)
                let reused = TypingDistance.cost(typed, word, scratchA: &a, scratchB: &b, scratchC: &c)
                #expect(abs(fresh - reused) < 0.000001, "\(typed) vs \(word): \(fresh) != \(reused)")
            }
        }
    }
}
