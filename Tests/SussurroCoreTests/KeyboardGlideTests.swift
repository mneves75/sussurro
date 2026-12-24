import Foundation
import SussurroCore
import Testing

struct KeyboardGlideTests {
    private static let repository = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    private static let pitch = CGSize(width: 39, height: 52)
    private static let centers: [Character: CGPoint] = {
        var keys: [Character: CGPoint] = [:]
        for (row, (letters, offset)) in [("qwertyuiop", 0.0), ("asdfghjkl", 0.5), ("zxcvbnm", 1.5)].enumerated() {
            for (column, letter) in letters.enumerated() {
                keys[letter] = CGPoint(x: 20 + pitch.width * (Double(column) + offset), y: 26 + pitch.height * Double(row))
            }
        }
        return keys
    }()
    /// The lists that ship in the keyboard.
    private static let shipped: KeyboardGlideDecoder = {
        func list(_ name: String) -> Data { (try? Data(contentsOf: repository.appending(path: "ios/SussurroKeyboard/\(name).txt"))) ?? Data() }
        return decoder(portuguese: list("Glide-pt_br"), english: list("Glide-en"),
                       lexicon: KeyboardLexicon(portuguese: list("Lexicon-pt_br"), english: list("Lexicon-en")))
    }()

    private static func decoder(portuguese: Data, english: Data = Data(), lexicon: KeyboardLexicon? = nil) -> KeyboardGlideDecoder {
        let hidden = Data("Pf hidden\n".utf8)
        return KeyboardGlideDecoder(portuguese: portuguese, english: english, lexicon: lexicon ?? KeyboardLexicon(portuguese: hidden, english: hidden))
    }

    private func path(_ letters: String) -> [CGPoint] { letters.compactMap { Self.centers[$0] } }

    /// Real fingers on the shipped promotion rule, lists and decoder. `Scripts/glide-replay` runs the full recordings.
    @Test func recordedStrokesProduceTheirWord() throws {
        let sample = try String(contentsOf: Self.repository.appending(path: "Scripts/glide-replay/sample.tsv"), encoding: .utf8)
        var strokes = 0, first = 0, offered = 0
        for line in sample.split(separator: "\n") where line.hasPrefix("tune") {
            let fields = line.split(separator: "\t").map(String.init)
            let points = try fields[3].split(separator: " ").map { point in
                let numbers = try point.split(separator: ",").map { try #require(Double($0)) }
                // The recorded rows are 0.844 of the assumed height apart.
                return (at: CGPoint(x: 20 + Self.pitch.width * (numbers[0] - 0.5), y: 26 + Self.pitch.height * (numbers[1] - 0.447) / 0.844),
                        time: numbers[2] / 1000)
            }
            func key(at point: CGPoint) -> Character? {
                Self.centers.min { hypot($0.value.x - point.x, $0.value.y - point.y) < hypot($1.value.x - point.x, $1.value.y - point.y) }?.key
            }
            var stroke = KeyboardGlideStroke(at: points[0].at, time: points[0].time)
            for point in points.dropFirst() {
                stroke.move(to: point.at, time: point.time, pitch: Self.pitch, isOverAnotherLetter: key(at: point.at) != key(at: points[0].at))
            }
            strokes += 1
            guard stroke.isGlide else { continue }
            let words = Self.shipped.suggestions(path: stroke.path + [points[points.count - 1].at], centers: Self.centers, language: .en)
            #expect(!words.isEmpty, "Nothing for \(fields[2])")
            first += words.first?.lowercased() == fields[2] ? 1 : 0
            offered += words.contains { $0.lowercased() == fields[2] } ? 1 : 0
        }
        #expect(strokes == 100)
        // The full tuning set gives 75 and 87. The decoder before 0.12.0 gives 57 and 68.
        #expect(first >= 68 && offered >= 80, "\(first) first, \(offered) offered")
    }

    /// Before 0.12.0 a word needed keys more than 1.25 columns apart, so the short ones could not be swiped.
    /// Completions hide “dont” and “youre”, but swipes have no apostrophe.
    @Test func neighboringKeysAndContractionsCanBeSwiped() {
        for (language, words) in [(SupportedLanguage.pt, "de se esse as oi ok vc dez"), (.en, "as was we see saw try look ok dont youre")] {
            for word in words.split(separator: " ") {
                let drawn = path(String(word)).map { CGPoint(x: $0.x + 3, y: $0.y - 4) }
                #expect(Self.shipped.suggestions(path: drawn, centers: Self.centers, language: language).contains(String(word)), "\(word)")
            }
        }
    }

    @Test func swipesNeverOfferVulgarWords() {
        for (language, keys) in [(SupportedLanguage.pt, "puta"), (.pt, "merda"), (.en, "fuck"), (.en, "shit")] {
            let words = Self.shipped.suggestions(path: path(keys), centers: Self.centers, language: language)
            #expect(!words.isEmpty && !words.contains(keys))
        }
    }

    @Test func likelierWordsWinOnlyWhenThePathAllowsBoth() {
        let decoder = Self.decoder(portuguese: Data("ho 9 hello hero\noa 6 olá olha olga\nto 4 too tô to\n".utf8))
        func words(_ keys: String) -> [String] { decoder.suggestions(path: path(keys), centers: Self.centers, language: .pt) }
        #expect(words("helo").first == "hello" && words("hero").first == "hero")
        // “Olá” and “olha” share a path, and so do these three. The order of the list decides.
        #expect(words("ola").prefix(2) == ["olá", "olha"])
        #expect(words("tyuiiio") == ["too", "tô", "to"])
        // Overshooting the top row changes nothing.
        #expect(decoder.suggestions(path: path("helo") + [CGPoint(x: Self.centers["o"]!.x, y: -400)], centers: Self.centers, language: .pt).first == "hello")
        // An unlikely path still gives a word.
        #expect(!words("hqzo").isEmpty)
        #expect(words("h").isEmpty)
    }
}
