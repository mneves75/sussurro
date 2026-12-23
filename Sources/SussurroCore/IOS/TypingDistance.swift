import Foundation

/// How far a typed word is from an intended one. One wrong letter on a distant key costs 1.
enum TypingDistance {
    /// A double tap, a double letter typed once or a missing last letter. Anything cheaper only lacks accents.
    static let smallestSlip = 0.4
    private static let neighborCost = 0.55
    private static let unaccented = Array("aaaaaa.ceeeeiiii.nooooo..uuuuy.y".utf8)

    /// QWERTY key centers for a...z, one key apart.
    private static let centers: [(x: Double, y: Double)] = {
        var centers = Array(repeating: (x: 0.0, y: 0.0), count: 26)
        for (y, (row, offset)) in [("qwertyuiop", 0.0), ("asdfghjkl", 0.35), ("zxcvbnm", 0.85)].enumerated() {
            for (x, letter) in row.utf8.enumerated() { centers[Int(letter) - 97] = (Double(x) + offset, Double(y)) }
        }
        return centers
    }()

    /// Lowercase Latin-1 letters, or nil when the text has anything beyond words, spaces and hyphens.
    static func keys(_ text: some StringProtocol) -> [UInt8]? {
        var keys: [UInt8] = []
        for scalar in text.lowercased().precomposedStringWithCanonicalMapping.unicodeScalars {
            switch scalar {
            case "’": keys.append(UInt8(ascii: "'"))
            case "a"..."z", "à"..."ÿ", "'", "-", " ": keys.append(UInt8(scalar.value))
            default: return nil
            }
        }
        return keys
    }

    static func plain(_ letter: UInt8) -> UInt8 {
        letter >= 0xE0 ? unaccented[Int(letter) - 0xE0] : letter
    }

    /// Brazilian spellings that add one accent, one cedilla or both to a plain word: “mostrarão”, “pança”, “alcançará”.
    static func accentedForms(of text: String) -> [String] {
        let typed = Array(text.lowercased())
        guard typed.allSatisfy({ ("a"..."z").contains($0) }) else { return [] }
        func replacing(_ index: Int, in word: [Character], with letter: Character) -> [Character] {
            var word = word
            word[index] = letter
            return word
        }
        let cedillas = typed.indices.dropLast().filter { typed[$0] == "c" && "aou".contains(typed[$0 + 1]) }
            .map { replacing($0, in: typed, with: "ç") }
        return ([typed] + cedillas).flatMap { word in
            [word] + word.indices.reversed().flatMap { index in
                accents(on: word[index], before: word[(index + 1)...]).map { replacing(index, in: word, with: $0) }
            }
        }.dropFirst().map { String($0) }
    }

    /// The accents Brazilian spelling puts on a vowel, likeliest first.
    private static let accents: [Character: (usual: String, beforeNasal: String, inDiphthong: String)] = [
        "a": ("áã", "â", "ã"), "e": ("éê", "ê", "éê"), "i": ("í", "í", "í"), "o": ("óô", "ô", "õ"), "u": ("ú", "ú", "ú"),
    ]

    private static func accents(on letter: Character, before rest: ArraySlice<Character>) -> String {
        guard let accents = accents[letter] else { return "" }
        let next = rest.first
        // “Irônico” and “câmara”, but “refém” and “reféns” at the end of a word.
        if next == "m" || next == "n", rest.count > 1, rest.dropFirst() != ["s"] { return accents.beforeNasal }
        // “Mostrarão”, “mãe” and “lições”.
        return next == "e" || (letter == "a" && next == "o") ? accents.inDiphthong : accents.usual
    }

    /// Letters on the keys that touch this one.
    static func neighbors(of letter: UInt8) -> [UInt8] {
        (97...122).filter { $0 != letter && substitution(letter, $0) <= neighborCost }
    }

    /// How many letters `word` adds to the end of `typed`, or 0 when it changes any other. Accents do not count.
    static func missingEnding(of typed: [UInt8], in word: [UInt8]) -> Int {
        word.map(plain).starts(with: typed.map(plain)) ? word.count - typed.count : 0
    }

    /// Whether at most one swapped, missing, extra or wrong letter separates the words. Accents do not count.
    static func isOneSlip(_ typed: [UInt8], _ word: [UInt8]) -> Bool {
        let shorter = min(typed.count, word.count)
        let longer = max(typed.count, word.count)
        guard longer - shorter < 2 else { return false }
        var head = 0
        while head < shorter, plain(typed[head]) == plain(word[head]) { head += 1 }
        var tail = 0
        while tail < shorter - head, plain(typed[typed.count - 1 - tail]) == plain(word[word.count - 1 - tail]) { tail += 1 }
        if longer - head - tail < 2 { return true }
        return shorter == longer && longer - head - tail == 2
            && plain(typed[head]) == plain(word[head + 1]) && plain(typed[head + 1]) == plain(word[head])
    }

    /// Weighted Damerau–Levenshtein distance. Neighboring keys and lost accents cost less than distant keys.
    static func cost(_ typed: [UInt8], _ word: [UInt8]) -> Double {
        guard !typed.isEmpty, !word.isEmpty else { return Double(max(typed.count, word.count)) }
        // “Woul” is more likely “would” than “soul”.
        if missingEnding(of: typed, in: word) == 1 { return smallestSlip }
        // An accidental double tap (or skipped duplicate) is likelier than a neighboring
        // substitution, e.g. “writting” → “writing” rather than “writhing”.
        if abs(typed.count - word.count) == 1 {
            let (short, long) = typed.count < word.count ? (typed, word) : (word, typed)
            let i = short.indices.first { short[$0] != long[$0] } ?? short.count
            if i > 0, long[i - 1] == long[i], short[i...] == long[(i + 1)...] { return smallestSlip }
        }
        var beforeLast: [Double] = []
        var last = (0...word.count).map(Double.init)
        for i in 1...typed.count {
            var row = [Double(i)]
            for j in 1...word.count {
                var best = min(last[j] + 1, row[j - 1] + 1, last[j - 1] + substitution(typed[i - 1], word[j - 1]))
                if i > 1, j > 1, typed[i - 1] == word[j - 2], typed[i - 2] == word[j - 1] {
                    // A transposition preserves both letters, unlike a neighboring key substitution.
                    best = min(best, beforeLast[j - 2] + 0.5)
                }
                row.append(best)
            }
            (beforeLast, last) = (last, row)
        }
        return last[word.count]
    }

    private static func substitution(_ typed: UInt8, _ intended: UInt8) -> Double {
        if typed == intended { return 0 }
        let (a, b) = (plain(typed), plain(intended))
        // Accents are often left out. Typing one is deliberate.
        if a == b { return typed == a ? 0.15 : 0.6 }
        guard (97...122).contains(a), (97...122).contains(b) else { return 1 }
        let (from, to) = (centers[Int(a) - 97], centers[Int(b) - 97])
        let distance = hypot(from.x - to.x, from.y - to.y)
        return distance <= 1.25 ? neighborCost : distance <= 2.1 ? 0.8 : 1
    }
}
