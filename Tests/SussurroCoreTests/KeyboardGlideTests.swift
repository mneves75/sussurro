import Foundation
import SussurroCore
import Testing

struct KeyboardGlideTests {
    private struct Recording: Sendable {
        var centers: [Character: CGPoint] = [:]
        var strokes: [(word: String, path: [CGPoint])] = []
    }

    private static let repository = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let portuguese = shipped("Lexicon-pt_br")
    private static let lexicon = KeyboardLexicon(portuguese: portuguese, english: shipped("Lexicon-en"))
    /// Swipes by people whose strokes had no part in fitting the decoder. See THIRD_PARTY_NOTICES.md.
    private static let recording = read("Scripts/keyboard-replay/swipes.tsv")

    private static func shipped(_ list: String) -> Data {
        (try? Data(contentsOf: repository.appending(path: "ios/SussurroKeyboard/\(list).txt"))) ?? Data()
    }

    private static func read(_ file: String) -> Recording {
        func point(_ text: Substring) -> CGPoint {
            let numbers = text.split(separator: ",").compactMap { Double($0) }
            return CGPoint(x: numbers[0], y: numbers[1])
        }
        let text = (try? String(contentsOf: repository.appending(path: file), encoding: .utf8)) ?? ""
        return text.split(separator: "\n").reduce(into: Recording()) { recording, line in
            let fields = line.split(separator: "\t"), values = fields[2].split(separator: " ")
            if fields[0] == "keys" {
                for value in values { recording.centers[value.first!] = point(value.dropFirst(2)) }
            } else {
                recording.strokes.append((String(fields[1]), values.map(point)))
            }
        }
    }

    private static func plain(_ word: String) -> String {
        word.lowercased().folding(options: .diacriticInsensitive, locale: nil).filter(\.isLetter)
    }

    /// The straight line through the keys of a word.
    private func line(_ keys: String) -> [CGPoint] { keys.compactMap { Self.recording.centers[$0] } }

    private func words(_ path: [CGPoint], after context: String = "", primary: SupportedLanguage = .pt, personal: [String] = []) -> [String] {
        KeyboardGlideDecoder().words(along: path, centers: Self.recording.centers, lexicon: Self.lexicon, after: context,
                                     primary: primary, personal: personal)
    }

    /// A debug build needs a second for each. `Scripts/keyboard-replay/swipes.py` decodes all 500 recordings.
    @Test func recordedSwipesFindTheirWords() async throws {
        let strokes = Self.recording.strokes.enumerated().filter { $0.offset.isMultiple(of: 20) }.map(\.element)
        try #require(strokes.count == 25)
        let places = await withTaskGroup(of: Int?.self) { group in
            for stroke in strokes {
                group.addTask {
                    let found = words(stroke.path, primary: .en)
                    #expect(!found.isEmpty, "Nothing for \(stroke.word)")
                    return found.map(Self.plain).firstIndex(of: Self.plain(stroke.word))
                }
            }
            return await group.reduce(into: [Int?]()) { $0.append($1) }
        }
        let first = places.count { $0 == 0 }, offered = places.count { $0 != nil }
        print("[SWIPES] first=\(first) offered=\(offered) of \(strokes.count)")
        #expect(first >= 18)
        #expect(offered >= 21)
    }

    @Test func brazilianWordsKeepTheirSpelling() {
        for (keys, expected) in [("flamengo", "Flamengo"), ("coracao", "coração"), ("voce", "você"), ("futebol", "futebol"),
                                 ("churasco", "churrasco"), ("palmeiras", "Palmeiras"), ("corinthians", "Corinthians"), ("pizaria", "pizzaria")] {
            #expect(words(line(keys)).first == expected, "Swiped \(keys)")
        }
    }

    @Test func theTextBeforeTheCursorPicksTheLanguage() {
        for primary in [SupportedLanguage.pt, .en] {
            #expect(words(line("ate"), after: "Eles vão ficar ", primary: primary).first == "até")
            #expect(words(line("ate"), after: "She already ", primary: primary).first == "ate")
        }
    }

    @Test func personalWordsAreSwipedToo() {
        #expect(words(line("zylkor"), personal: ["Zylkor"]).first == "Zylkor")
        #expect(!words(line("zylkor")).contains("Zylkor"))
    }

    @Test func vulgarWordsAreNeverOffered() throws {
        let vulgar = String(decoding: Self.portuguese, as: UTF8.self).split(separator: "\n")
            .filter { $0.dropFirst().first == "f" }.compactMap { $0.dropFirst(3).split(separator: " ").first }.prefix(8).map(String.init)
        try #require(vulgar.count == 8)
        for word in vulgar {
            let offered = words(line(Self.plain(word)), personal: [word])
            #expect(!offered.contains { $0.lowercased() == word }, "A path offered a vulgar word")
        }
    }

    @Test func missingListsOfferNothing() {
        let empty = KeyboardLexicon(portuguese: Data(), english: Data())
        let decoder = KeyboardGlideDecoder()
        #expect(decoder.words(along: line("casa"), centers: Self.recording.centers, lexicon: empty, primary: .pt).isEmpty)
        #expect(decoder.words(along: line("casa"), centers: [:], lexicon: Self.lexicon, primary: .pt).isEmpty)
        #expect(words([CGPoint(x: 10, y: 10)]).isEmpty)
    }
}
