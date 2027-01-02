import Darwin
import Foundation
@testable import SussurroCore
import Testing
import zlib

/// The saved keyboard index must give what a fresh build gives, and anything else at its path must be ignored.
@Suite("Saved keyboard index")
struct KeyboardIndexFileTests {
    private struct Lists {
        let pt: Data, en: Data
        var key: Data { KeyboardIndexFile.key(portuguese: pt, english: en)! }
        func build() -> KeyboardLexicon { KeyboardLexicon(portuguese: pt, english: en) }
        func map(_ file: URL) -> KeyboardLexicon? { KeyboardLexicon(mapping: file, key: key, portuguese: pt, english: en) }
        @discardableResult
        func save(_ lexicon: KeyboardLexicon, _ file: URL) -> Bool { lexicon.save(to: file, key: key, portuguese: pt, english: en) }
    }

    private static let small = Lists(
        pt: Data("a1 casa coisa\nb2 claro carro\nc3 você coração\nD4 Caíque\ne?kakashi\nbf droga\n".utf8),
        en: Data("t1 the that\nw2 with was\nI3 iPhone\naf damn\n".utf8))

    private static let shipped: Lists = {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func list(_ name: String) -> Data {
            (try? Data(contentsOf: root.appending(path: "ios/SussurroKeyboard/\(name).txt"))) ?? Data()
        }
        return Lists(pt: list("Lexicon-pt_br"), en: list("Lexicon-en"))
    }()

    private static func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "keyboard-index-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func answers(_ lexicon: KeyboardLexicon, _ queries: [String]) -> [String] {
        var out: [String] = []
        for first in [SupportedLanguage.pt, .en] {
            let ranking = lexicon.ranking(after: ""[...], primary: first)
            for query in queries {
                let spelled = lexicon.spelling(of: query)
                out.append(ranking.completions(for: query, limit: 32).map { "\($0.word) \($0.rank) \($0.isOffered)" }.joined())
                out.append(ranking.neighbors(of: query).map { "\($0.word) \($0.rank) \($0.isOffered)" }.joined())
                out.append("\(ranking.rank(of: query)) \(spelled.match?.word ?? "") \(spelled.isWord) \(lexicon.contains(query)) \(lexicon.allowsSuggestion(query)) \(lexicon.allowsSystemSuggestion(query, in: .pt)) \(lexicon.allowsSystemSuggestion(query, in: .en)) \(lexicon.portugueseExactExists(query)) \(lexicon.portugueseAccentRestore(for: query)?.match.word ?? "")")
            }
        }
        return out
    }

    @Test("A mapped index answers like a fresh build and saves the same bytes")
    func mappedEqualsBuilt() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let lists = Self.shipped, built = lists.build()
        let first = folder.appending(path: "first"), second = folder.appending(path: "second"), third = folder.appending(path: "third")
        #expect(lists.save(built, first))
        #expect(lists.save(lists.build(), second))
        let mapped = try #require(lists.map(first))
        #expect(lists.save(mapped, third))
        let bytes = try Data(contentsOf: first)
        #expect(try Data(contentsOf: second) == bytes, "two builds must write the same bytes")
        #expect(try Data(contentsOf: third) == bytes, "every array and line must survive the round trip")
        #expect(mapped.isReady)

        let queries = ["a", "vc", "você", "voce", "mostrarao", "transcri", "cafezinho", "iphones", "usa", "Sla", "mother's",
                       "encontra-se", "meu pais", "oque", "mascara", "audio", "cafe", "irma", "dms", "thw", "teh", "zzzzzz", "", "👍", String(repeating: "ção", count: 90)]
        #expect(Self.answers(mapped, queries) == Self.answers(built, queries))
    }

    @Test("A launch saves the index and the next one maps it")
    func savedThenMapped() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "KeyboardIndex"), lists = Self.small
        // A keyboard that was killed while writing left the first file behind. Another keyboard is writing the second.
        for (name, age) in [("KeyboardIndex.dead.tmp", 7_200.0), ("KeyboardIndex.live.tmp", 0)] {
            let path = folder.appending(path: name).path
            try Data("half".utf8).write(to: URL(filePath: path))
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: path)
        }

        let first = KeyboardLexicon.indexed(portuguese: lists.pt, english: lists.en, at: file)
        await (try #require(first.save)).value
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
            == ["KeyboardIndex", "KeyboardIndex.live.tmp"])

        let second = KeyboardLexicon.indexed(portuguese: lists.pt, english: lists.en, at: file)
        #expect(second.save == nil, "a saved index is mapped, not rebuilt and rewritten")
        let queries = ["casa", "cas", "voce", "the", "iphone", "kakashi", "droga", "damn", "xyz"]
        #expect(Self.answers(second.lexicon, queries) == Self.answers(first.lexicon, queries))
        #expect(second.lexicon.allowsSuggestion("droga") && second.lexicon.allowsSuggestion("damn"))
    }

    @Test("A damaged, truncated or foreign file is ignored and replaced")
    func damagedFiles() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "KeyboardIndex"), lists = Self.small
        #expect(lists.save(lists.build(), file))
        let good = try Data(contentsOf: file)
        let header = lists.key.count + 16

        var bad: [Data] = [Data(), Data("not an index".utf8), Data(repeating: 0, count: good.count),
                           Data(repeating: 0xFF, count: good.count), good + Data([0])]
        for length in [1, 8, header - 1, header, header + 8, good.count / 2, good.count - 1] { bad.append(good.prefix(length)) }
        // Every byte of the header and the arrays. Only the four bytes after the checksum hold nothing.
        for at in good.indices where !(header - 4..<header).contains(at) {
            var flipped = good
            flipped[at] ^= 0x01
            bad.append(flipped)
        }
        for (number, data) in bad.enumerated() {
            try data.write(to: file)
            #expect(lists.map(file) == nil, "case \(number), \(data.count) bytes")
        }
        let rebuilt = KeyboardLexicon.indexed(portuguese: lists.pt, english: lists.en, at: file)
        await (try #require(rebuilt.save)).value
        #expect(try Data(contentsOf: file) == good)

        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        #expect(lists.map(file) == nil, "a folder at the path")
    }

    @Test("An index of other lists is stale")
    func staleLists() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "KeyboardIndex"), old = Self.small
        #expect(old.save(old.build(), file))
        // The same length, with two words in the other order: rank is what corrections go by.
        let new = Lists(pt: Data(String(decoding: old.pt, as: UTF8.self).replacing("casa coisa", with: "coisa casa").utf8), en: old.en)
        #expect(new.pt.count == old.pt.count)
        #expect(new.map(file) == nil)
        let next = KeyboardLexicon.indexed(portuguese: new.pt, english: new.en, at: file)
        await (try #require(next.save)).value
        #expect(Self.answers(try #require(new.map(file)), ["co", "ca"]) == Self.answers(new.build(), ["co", "ca"]))
        #expect(old.map(file) == nil)
    }

    @Test("Sizes and places that do not fit are refused even with a matching checksum")
    func lyingSizes() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "KeyboardIndex"), lists = Self.small
        #expect(lists.save(lists.build(), file))
        let good = try Data(contentsOf: file)
        let key = lists.key.count, header = key + 16

        func signed(_ data: Data) -> Data {
            var data = data
            let payload = data.dropFirst(header)
            let crc = payload.withUnsafeBytes { UInt32(crc32_z(0, $0.bindMemory(to: Bytef.self).baseAddress, $0.count)) }
            withUnsafeBytes(of: UInt64(payload.count)) { data.replaceSubrange(key..<key + 8, with: $0) }
            withUnsafeBytes(of: UInt64(crc)) { data.replaceSubrange(key + 8..<header, with: $0) }
            return data
        }
        func refused(_ data: Data, _ what: String) throws {
            try signed(data).write(to: file)
            #expect(lists.map(file) == nil, "\(what)")
        }
        try signed(good).write(to: file)
        #expect(lists.map(file) != nil, "the helper signs as the writer does")

        // Where each of the 42 arrays starts: a line table, the excluded words and 19 index arrays per language.
        let strides = Array(repeating: [4, 1, 1, 1, 4, 4, 4, 1, 4, 4, 4, 4, 1, 4, 8, 4, 4, 1, 4, 4, 4], count: 2).flatMap { $0 }
        var at = header, counts: [(offset: Int, count: UInt64)] = []
        for stride in strides {
            let count = good.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt64.self) }
            counts.append((at, count))
            at += 8 + (Int(count) * stride + 7) & ~7
        }
        #expect(at == good.count)

        for (number, section) in counts.enumerated() {
            for lie in [UInt64.max, UInt64.max / 8 + 1, 1 << 40, UInt64(good.count), section.count + 8] {
                var data = good
                withUnsafeBytes(of: lie) { data.replaceSubrange(section.offset..<section.offset + 8, with: $0) }
                try refused(data, "array \(number) claims \(lie)")
            }
        }
        // The first line of the table: letter, shape, spacing, start and length in the word list.
        for (field, value) in [(0, UInt32(256)), (3, UInt32(lists.pt.count + 1)), (3, .max), (4, UInt32(lists.pt.count + 1)), (4, .max)] {
            var data = good
            let offset = header + 8 + field * 4
            withUnsafeBytes(of: value) { data.replaceSubrange(offset..<offset + 4, with: $0) }
            try refused(data, "line field \(field) = \(value)")
        }
        try refused(good + Data(repeating: 0, count: 8), "bytes after the last array")
        try refused(good.prefix(header), "no arrays")

        // Corrupt internal invariants of the v2 glide columns (with valid CRC-32) and verify refusal.
        let gBucketData = counts[15].offset + 8
        let gPathOffData = counts[16].offset + 8
        let gPathsData = counts[17].offset + 8
        let gMinRankData = counts[18].offset + 8
        let gWordOffData = counts[19].offset + 8
        let gWordsData = counts[20].offset + 8
        let ptWordCount = UInt32(counts[5].count)

        var badBucketOrder = good
        withUnsafeBytes(of: UInt32(1)) { badBucketOrder.replaceSubrange((gBucketData + 4)..<(gBucketData + 8), with: $0) }
        try refused(badBucketOrder, "non-monotonic glideBucketOffsets")

        var badShortPath = good
        withUnsafeBytes(of: UInt32(1)) { badShortPath.replaceSubrange((gPathOffData + 4)..<(gPathOffData + 8), with: $0) }
        try refused(badShortPath, "glide path shorter than 2 letters")

        var badLetterCode = good
        badLetterCode[gPathsData] = 26
        try refused(badLetterCode, "glide path letter code >= 26")

        var badMinRank = good
        withUnsafeBytes(of: Float.nan.bitPattern) { badMinRank.replaceSubrange(gMinRankData..<(gMinRankData + 4), with: $0) }
        try refused(badMinRank, "non-finite glidePathMinRank")

        var badEmptyWords = good
        withUnsafeBytes(of: UInt32(0)) { badEmptyWords.replaceSubrange((gWordOffData + 4)..<(gWordOffData + 8), with: $0) }
        try refused(badEmptyWords, "empty glidePathWordOffsets range")

        var badWordIndex = good
        withUnsafeBytes(of: ptWordCount) { badWordIndex.replaceSubrange(gWordsData..<(gWordsData + 4), with: $0) }
        try refused(badWordIndex, "out-of-range glideWordIndices entry")

        let wordLocData = counts[5].offset + 8
        let utf8PoolLen = UInt32(counts[2].count)
        var badWordLoc = good
        withUnsafeBytes(of: (utf8PoolLen << 8) | 1) { badWordLoc.replaceSubrange(wordLocData..<(wordLocData + 4), with: $0) }
        try refused(badWordLoc, "wordLoc span past utf8Pool end")
    }

    @Test("A partial dictionary is not saved, and a failed save still gives a dictionary")
    func partialAndUnwritable() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "KeyboardIndex"), lists = Self.small
        for partial in [KeyboardLexicon.indexed(portuguese: lists.pt, english: Data(), at: file),
                        KeyboardLexicon.indexed(portuguese: Data(), english: Data(), at: file)] {
            #expect(partial.save == nil && !partial.lexicon.isReady)
        }
        #expect(!FileManager.default.fileExists(atPath: file.path))

        let missing = folder.appending(path: "none/KeyboardIndex")
        #expect(!lists.save(lists.build(), missing))
        let result = KeyboardLexicon.indexed(portuguese: lists.pt, english: lists.en, at: missing)
        await (try #require(result.save)).value
        #expect(result.lexicon.isReady && result.lexicon.contains("casa"))
    }

    @Test("A mapped index keeps its arrays out of the heap")
    func mappedMemory() throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "KeyboardIndex"), lists = Self.shipped
        func inUse() -> Int {
            var total = malloc_statistics_t()
            malloc_zone_statistics(nil, &total)
            return total.size_in_use
        }
        lists.save(lists.build(), file)
        let start = inUse()
        let built = lists.build()
        let afterBuild = inUse()
        let mapped = try #require(lists.map(file))
        let afterMap = inUse()
        withExtendedLifetime((built, mapped)) {
            // About 13 MB of arrays against the visited stamps, lines and excluded words.
            #expect(afterBuild - start > 9_000_000, "\(afterBuild - start)")
            #expect(afterMap - afterBuild < 4_000_000, "\(afterMap - afterBuild)")
        }
    }
}
