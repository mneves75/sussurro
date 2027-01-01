import CoreGraphics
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

    private static let centers: [Character: CGPoint] = {
        var map: [Character: CGPoint] = [:]
        for (y, (row, offset)) in [("qwertyuiop", 0.0), ("asdfghjkl", 0.35), ("zxcvbnm", 0.85)].enumerated() {
            for (x, ch) in row.enumerated() {
                map[ch] = CGPoint(x: Double(x) + offset, y: Double(y))
            }
        }
        return map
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

    @Test("A mapped index answers like a fresh build across lookups, touch beam and glide")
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

        // Verify spatial touch beam + glide decoding match between built and mapped lexicons.
        let taps = "nindo".compactMap { Self.centers[$0] }
        let rBuilt = built.ranking(after: ""[...], primary: .pt)
        let rMapped = mapped.ranking(after: ""[...], primary: .pt)
        let tbBuilt = built.touchBeamCandidates(taps: taps, token: "nindo", ranking: rBuilt,
                                                centers: Self.centers, parameters: .default)
        let tbMapped = mapped.touchBeamCandidates(taps: taps, token: "nindo", ranking: rMapped,
                                                  centers: Self.centers, parameters: .default)
        #expect(tbBuilt.matches.map(\.word) == tbMapped.matches.map(\.word))

        let decoder = KeyboardGlideDecoder()
        for word in ["coracao", "flamengo", "voce", "keyboard"] {
            let stroke = word.compactMap { Self.centers[$0] }
            #expect(decoder.words(along: stroke, centers: Self.centers, lexicon: built, primary: .pt)
                    == decoder.words(along: stroke, centers: Self.centers, lexicon: mapped, primary: .pt),
                    "glide(\(word))")
        }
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

        let first = await KeyboardLexicon.indexed(portuguese: lists.pt, english: lists.en, at: file)
        await (try #require(first.save)).value
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
            == ["KeyboardIndex", "KeyboardIndex.live.tmp"])

        let second = await KeyboardLexicon.indexed(portuguese: lists.pt, english: lists.en, at: file)
        #expect(second.save == nil, "a saved index is mapped, not rebuilt and rewritten")
        let queries = ["casa", "cas", "voce", "the", "iphone", "kakashi", "droga", "damn", "xyz"]
        #expect(Self.answers(second.lexicon, queries) == Self.answers(first.lexicon, queries))
        #expect(!second.lexicon.allowsSuggestion("droga") && !second.lexicon.allowsSuggestion("damn"))
    }

    @Test("A damaged, truncated, symlinked or structurally tampered file is ignored and replaced")
    func damagedFilesAndStructuralTampering() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "KeyboardIndex"), lists = Self.small
        #expect(lists.save(lists.build(), file))
        let good = try Data(contentsOf: file)
        let header = lists.key.count + 16

        // Symlink to valid cache file -> rejected by O_NOFOLLOW.
        let link = folder.appending(path: "LinkIndex")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        #expect(lists.map(link) == nil)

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
        let rebuilt = await KeyboardLexicon.indexed(portuguese: lists.pt, english: lists.en, at: file)
        await (try #require(rebuilt.save)).value
        #expect(try Data(contentsOf: file) == good)

        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        #expect(lists.map(file) == nil, "a folder at the path")

        // Valid CRC-32 + header + BOTH languages, with positive control and targeted structural tampering.
        let pt = Data("c0 casa\nXf xpto\n".utf8)
        let en = Data("h0 home\nXf xyz\n".utf8)
        let key = try #require(KeyboardIndexFile.key(portuguese: pt, english: en))
        func writeTampered(bucketValue: UInt32 = 0, edgeValue: UInt32 = 0, zeroLengthWord: Bool = false) -> URL {
            let url = folder.appending(path: "Tampered-\(UUID().uuidString)")
            _ = KeyboardIndexFile.write(to: url, key: key) { writer in
                func appendLang(letter: UInt8, word: String, hiddenWord: String, tamper: Bool) {
                    let lineTable: [UInt32] = [UInt32(letter), 0x200, Float(1).bitPattern, 3, UInt32(word.utf8.count)]
                    lineTable.withUnsafeBufferPointer { writer.append($0) }
                    Array(hiddenWord.utf8).withUnsafeBufferPointer { writer.append($0) }
                    let bytes = Array(word.utf8)
                    bytes.withUnsafeBufferPointer { writer.append($0) } // utf8Pool
                    bytes.withUnsafeBufferPointer { writer.append($0) } // codes
                    let n = (tamper && zeroLengthWord) ? 2 : 1
                    let offsets: [UInt32] = (tamper && zeroLengthWord) ? [0, 0, UInt32(bytes.count)] : [0, UInt32(bytes.count)]
                    offsets.withUnsafeBufferPointer { writer.append($0) }
                    let wordLoc: [UInt32] = (tamper && zeroLengthWord)
                        ? [0, (0 << 8) | UInt32(bytes.count)]
                        : [(0 << 8) | UInt32(bytes.count)]
                    wordLoc.withUnsafeBufferPointer { writer.append($0) }
                    let ranks = [Float](repeating: 0, count: n)
                    ranks.withUnsafeBufferPointer { writer.append($0) }
                    let flags = [UInt8](repeating: 4, count: n)
                    flags.withUnsafeBufferPointer { writer.append($0) }
                    let scanRank = (0..<n).map(UInt32.init)
                    scanRank.withUnsafeBufferPointer { writer.append($0) }
                    var buckets = [UInt32](repeating: 0, count: 16)
                    if tamper { buckets[0] = bucketValue }
                    buckets.withUnsafeBufferPointer { writer.append($0) }
                    let hasBadEdge = tamper && edgeValue != 0
                    let firstEdge: [UInt32] = [0, hasBadEdge ? 1 : 0]
                    firstEdge.withUnsafeBufferPointer { writer.append($0) }
                    let edges: [UInt32] = hasBadEdge ? [edgeValue] : []
                    edges.withUnsafeBufferPointer { writer.append($0) }
                    let depth: [UInt8] = [0]
                    depth.withUnsafeBufferPointer { writer.append($0) }
                    let term: [UInt32] = [0]
                    term.withUnsafeBufferPointer { writer.append($0) }
                    let subRange: [UInt64] = [UInt64(n) << 32]
                    subRange.withUnsafeBufferPointer { writer.append($0) }
                }
                appendLang(letter: UInt8(ascii: "c"), word: "casa", hiddenWord: "xpto", tamper: true)
                appendLang(letter: UInt8(ascii: "h"), word: "home", hiddenWord: "xyz", tamper: false)
            }
            return url
        }
        // Positive control: untouched two-language file written by this helper loads cleanly.
        #expect(KeyboardLexicon(mapping: writeTampered(), key: key, portuguese: pt, english: en) != nil)
        #expect(KeyboardLexicon(mapping: writeTampered(bucketValue: 99), key: key, portuguese: pt, english: en) == nil)
        #expect(KeyboardLexicon(mapping: writeTampered(edgeValue: (UInt32(UInt8(ascii: "c")) << 24) | 99), key: key, portuguese: pt, english: en) == nil)
        #expect(KeyboardLexicon(mapping: writeTampered(zeroLengthWord: true), key: key, portuguese: pt, english: en) == nil)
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
        let next = await KeyboardLexicon.indexed(portuguese: new.pt, english: new.en, at: file)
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

        // Where each of the 30 arrays starts: a line table, the excluded words and 13 index arrays per language.
        let strides = Array(repeating: [4, 1, 1, 1, 4, 4, 4, 1, 4, 4, 4, 4, 1, 4, 8], count: 2).flatMap { $0 }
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
    }

    @Test("A partial dictionary is not saved, and a failed save still gives a dictionary")
    func partialAndUnwritable() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "KeyboardIndex"), lists = Self.small
        for (pt, en) in [(lists.pt, Data()), (Data(), lists.en), (Data(), Data())] {
            let partial = await KeyboardLexicon.indexed(portuguese: pt, english: en, at: file)
            #expect(partial.save == nil && !partial.lexicon.isReady)
        }
        #expect(!FileManager.default.fileExists(atPath: file.path))

        let missing = folder.appending(path: "none/KeyboardIndex")
        #expect(!lists.save(lists.build(), missing))
        let result = await KeyboardLexicon.indexed(portuguese: lists.pt, english: lists.en, at: missing)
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
            let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            print("Keyboard index bytes=\(bytes), built heap delta=\(afterBuild - start), mapped heap delta=\(afterMap - afterBuild)")
            #expect(afterBuild - start > 9_000_000, "\(afterBuild - start)")
            #expect(afterMap - afterBuild < 4_000_000, "\(afterMap - afterBuild)")
        }
    }
}
