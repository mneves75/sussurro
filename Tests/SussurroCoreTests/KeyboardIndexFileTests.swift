import CoreGraphics
import Foundation
@testable import SussurroCore
import Testing

@Suite("Keyboard memory-mapped index")
struct KeyboardIndexFileTests {
    private static let root = URL(filePath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    private static let ptData = (try? Data(contentsOf: root.appending(path: "ios/SussurroKeyboard/Lexicon-pt_br.txt"))) ?? Data()
    private static let enData = (try? Data(contentsOf: root.appending(path: "ios/SussurroKeyboard/Lexicon-en.txt"))) ?? Data()

    private static let centers: [Character: CGPoint] = {
        var map: [Character: CGPoint] = [:]
        for (y, (row, offset)) in [("qwertyuiop", 0.0), ("asdfghjkl", 0.35), ("zxcvbnm", 0.85)].enumerated() {
            for (x, ch) in row.enumerated() {
                map[ch] = CGPoint(x: Double(x) + offset, y: Double(y))
            }
        }
        return map
    }()

    @Test func mappedLexiconMatchesColdBuiltAcrossLookupsAndDecoders() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kbidx-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("KeyboardIndex")

        let first = KeyboardLexicon.indexed(portuguese: Self.ptData, english: Self.enData, at: file)
        let saveTask = try #require(first.save, "Cold launch must schedule index persistence")
        await saveTask.value
        #expect(FileManager.default.fileExists(atPath: file.path))

        let second = KeyboardLexicon.indexed(portuguese: Self.ptData, english: Self.enData, at: file)
        #expect(second.save == nil, "Warm launch must map the cached file without rebuilding")

        let built = first.lexicon
        let mapped = second.lexicon
        #expect(mapped.isReady)

        let probes = [
            "rápido", "coração", "você", "também", "café", "país", "amanhã", "não", "está",
            "keyboard", "tomorrow", "dictionary", "autocorrect", "iPhone", "Flamengo",
            "caralho", "fuck", "amgs", "qq", "transcri", "rapidp", "nindo", "zxqvw"
        ]
        for primary in [SupportedLanguage.pt, .en] {
            let rBuilt = built.ranking(after: "Eu gosto de "[...], primary: primary)
            let rMapped = mapped.ranking(after: "Eu gosto de "[...], primary: primary)
            #expect(rBuilt.first == rMapped.first && rBuilt.isClear == rMapped.isClear)
            for word in probes {
                #expect(built.contains(word) == mapped.contains(word), "contains(\(word))")
                #expect(built.allowsSuggestion(word) == mapped.allowsSuggestion(word), "allowsSuggestion(\(word))")
                #expect(built.allowsSystemSuggestion(word, in: primary) == mapped.allowsSystemSuggestion(word, in: primary),
                        "allowsSystemSuggestion(\(word))")
                #expect(rBuilt.rank(of: word) == rMapped.rank(of: word), "rank(\(word))")
                #expect(rBuilt.completions(for: word).map(\.word) == rMapped.completions(for: word).map(\.word),
                        "completions(\(word))")
                let nBuilt = rBuilt.neighbors(of: word).map(\.word).sorted()
                let nMapped = rMapped.neighbors(of: word).map(\.word).sorted()
                #expect(nBuilt == nMapped, "neighbors(\(word))")
            }
        }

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

    @Test func indexFileRejectsCorruptionTruncationKeyMismatchAndSymlinks() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("kbidx-neg-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let pt = Data("c0 casa\nXf xpto\n".utf8)
        let en = Data("h0 home\nXf xyz\n".utf8)
        let key = try #require(KeyboardIndexFile.key(portuguese: pt, english: en))
        let file = dir.appendingPathComponent("KeyboardIndex")
        let built = KeyboardLexicon(portuguese: pt, english: en)
        #expect(built.save(to: file, key: key, portuguese: pt, english: en))
        #expect(KeyboardLexicon(mapping: file, key: key, portuguese: pt, english: en) != nil)

        // Different source bytes -> different key -> rejected cleanly.
        let otherKey = try #require(KeyboardIndexFile.key(portuguese: Data("c0 caso\nXf xpto\n".utf8), english: en))
        #expect(KeyboardLexicon(mapping: file, key: otherKey, portuguese: pt, english: en) == nil)

        // Symlink to valid cache file -> rejected by O_NOFOLLOW.
        let link = dir.appendingPathComponent("LinkIndex")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        #expect(KeyboardLexicon(mapping: link, key: key, portuguese: pt, english: en) == nil)

        // Single bit-flip in payload -> rejected by CRC-32.
        var bytes = try Data(contentsOf: file)
        let last = bytes.count - 1
        bytes[last] ^= 0x01
        let flipped = dir.appendingPathComponent("FlippedIndex")
        try bytes.write(to: flipped)
        #expect(KeyboardLexicon(mapping: flipped, key: key, portuguese: pt, english: en) == nil)

        // Truncation -> rejected by length check.
        let truncated = dir.appendingPathComponent("TruncatedIndex")
        try bytes.prefix(bytes.count / 2).write(to: truncated)
        #expect(KeyboardLexicon(mapping: truncated, key: key, portuguese: pt, english: en) == nil)

        // Valid CRC-32 + header + BOTH languages, with positive control and targeted structural tampering.
        func writeTampered(bucketValue: UInt32 = 0, edgeValue: UInt32 = 0, zeroLengthWord: Bool = false) -> URL {
            let url = dir.appendingPathComponent("Tampered-\(UUID().uuidString)")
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
        let validSynthetic = writeTampered()
        #expect(KeyboardLexicon(mapping: validSynthetic, key: key, portuguese: pt, english: en) != nil)
        let badBucket = writeTampered(bucketValue: 99)
        #expect(KeyboardLexicon(mapping: badBucket, key: key, portuguese: pt, english: en) == nil)
        let badEdge = writeTampered(edgeValue: (UInt32(UInt8(ascii: "c")) << 24) | 99)
        #expect(KeyboardLexicon(mapping: badEdge, key: key, portuguese: pt, english: en) == nil)
        let badZeroLen = writeTampered(zeroLengthWord: true)
        #expect(KeyboardLexicon(mapping: badZeroLen, key: key, portuguese: pt, english: en) == nil)
    }
}
