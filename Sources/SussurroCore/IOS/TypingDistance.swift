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
    static func keys(_ text: String) -> [UInt8]? {
        var out: [UInt8] = []
        return keys(text, into: &out) ? out : nil
    }

    static func keys(_ text: Substring) -> [UInt8]? {
        var out: [UInt8] = []
        return keys(text, into: &out) ? out : nil
    }

    static func keys(_ text: String, into out: inout [UInt8]) -> Bool {
        var local = text
        return local.withUTF8 { raw in keysBytes(raw, into: &out) }
    }

    static func keys(_ text: Substring, into out: inout [UInt8]) -> Bool {
        var local = text
        return local.withUTF8 { raw in keysBytes(raw, into: &out) }
    }

    /// One-pass pointer loop over contiguous UTF-8 bytes (no generic StringProtocol witnesses, no per-byte String.Index math).
    @inline(__always)
    private static func keysBytes(_ raw: UnsafeBufferPointer<UInt8>, into out: inout [UInt8]) -> Bool {
        out.removeAll(keepingCapacity: true)
        let count = raw.count
        out.reserveCapacity(count)
        var asciiOnly = true
        for i in 0..<count {
            let b = raw[i]
            if b < 0x80 {
                if b >= 65 && b <= 90 {
                    out.append(b + 32)
                } else if (b >= 97 && b <= 122) || b == 39 || b == 45 || b == 32 {
                    out.append(b)
                } else {
                    out.removeAll(keepingCapacity: true)
                    return false
                }
            } else {
                asciiOnly = false
                break
            }
        }
        if asciiOnly { return true }

        // Non-ASCII: decode via Swift lowercase (NFC unless combining marks present).
        out.removeAll(keepingCapacity: true)
        let textBytes = String(decoding: raw, as: UTF8.self)
        let lower = textBytes.lowercased()
        var hasCombining = false
        for scalar in lower.unicodeScalars where scalar.value >= 0x300 && scalar.value <= 0x36F {
            hasCombining = true
            break
        }
        let scalars = hasCombining ? lower.precomposedStringWithCanonicalMapping.unicodeScalars : lower.unicodeScalars
        for scalar in scalars {
            switch scalar {
            case "’": out.append(UInt8(ascii: "'"))
            case "a"..."z", "à"..."ÿ", "'", "-", " ": out.append(UInt8(scalar.value))
            default:
                out.removeAll(keepingCapacity: true)
                return false
            }
        }
        return !out.isEmpty
    }

    static func plain(_ letter: UInt8) -> UInt8 {
        letter >= 0xE0 ? unaccented[Int(letter) - 0xE0] : letter
    }

    /// Early-exit variant of `accentedForms` in the exact same order, stopping at the first match so
    /// common hits do not allocate dozens of intermediate arrays and strings on every keystroke.
    static func firstAccentedForm(of text: String, limit: Int = .max, where predicate: (String) -> Bool) -> String? {
        let typed = Array(text.lowercased())
        guard !typed.isEmpty else { return nil }
        for ch in typed where !(ch == "a" || ch == "b" || ch == "c" || ch == "d" || ch == "e" || ch == "f" || ch == "g"
                               || ch == "h" || ch == "i" || ch == "j" || ch == "k" || ch == "l" || ch == "m" || ch == "n"
                               || ch == "o" || ch == "p" || ch == "q" || ch == "r" || ch == "s" || ch == "t" || ch == "u"
                               || ch == "v" || ch == "w" || ch == "x" || ch == "y" || ch == "z") {
            return nil
        }
        var cedillas: [Int] = []
        for i in typed.indices.dropLast() {
            let n = typed[i + 1]
            if typed[i] == "c" && (n == "a" || n == "o" || n == "u") { cedillas.append(i) }
        }
        // Portuguese stress/diacritics only fall on the last three vowel nuclei (oxítona/paroxítona/proparoxítona).
        var vowelPositions: [Int] = []
        vowelPositions.reserveCapacity(6)
        var nuclei = 0
        var inVowelRun = false
        for pos in typed.indices.reversed() {
            let ch = typed[pos]
            let isVowel = ch == "a" || ch == "e" || ch == "i" || ch == "o" || ch == "u"
            if isVowel {
                if !inVowelRun {
                    nuclei += 1
                    inVowelRun = true
                }
                if nuclei <= 3 { vowelPositions.append(pos) }
            } else {
                inVowelRun = false
                if nuclei >= 3 { break }
            }
        }
        var buf = typed
        var checked = 0
        for baseIndex in 0...cedillas.count {
            if baseIndex > 0 {
                if baseIndex > 1 { buf[cedillas[baseIndex - 2]] = "c" }
                let cpos = cedillas[baseIndex - 1]
                buf[cpos] = "ç"
                checked += 1
                let bare = String(buf)
                if predicate(bare) { return bare }
                if checked >= limit { buf[cpos] = "c"; return nil }
            }
            for pos in vowelPositions {
                let marks = accents(on: buf[pos], before: buf[(pos + 1)...])
                if marks.isEmpty { continue }
                let orig = buf[pos]
                for mark in marks {
                    buf[pos] = mark
                    checked += 1
                    let s = String(buf)
                    if predicate(s) { buf[pos] = orig; return s }
                    if checked >= limit { buf[pos] = orig; if baseIndex > 0 { buf[cedillas[baseIndex - 1]] = "c" }; return nil }
                }
                buf[pos] = orig
            }
        }
        return nil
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
        if next == "m" || next == "n", rest.count > 1 {
            let second = rest[rest.index(after: rest.startIndex)]
            if !(rest.count == 2 && second == "s") { return accents.beforeNasal }
        }
        // “Mostrarão”, “mãe” and “lições”.
        return next == "e" || (letter == "a" && next == "o") ? accents.inDiphthong : accents.usual
    }

    /// Letters on the keys that touch this one (precomputed once; COW array return avoids per-key filtering).
    private static let neighborTable: [[UInt8]] = (97...122).map { l in
        (97...122).filter { $0 != l && substitutionTableValue(UInt8(l), UInt8($0)) <= neighborCost }
    }

    static func neighbors(of letter: UInt8) -> [UInt8] {
        guard letter >= 97, letter <= 122 else { return [] }
        return neighborTable[Int(letter) - 97]
    }

    /// True when two lowercase ASCII letters sit directly next to each other on the same QWERTY row.
    static func isHorizontalNeighbor(_ a: UInt8, _ b: UInt8) -> Bool {
        guard a >= 97, a <= 122, b >= 97, b <= 122, a != b else { return false }
        let ca = centers[Int(a) - 97], cb = centers[Int(b) - 97]
        return ca.y == cb.y && abs(ca.x - cb.x) <= 1.05
    }

    /// How many letters `word` adds to the end of `typed`, or 0 when it changes any other. Accents do not count.
    static func missingEnding(of typed: [UInt8], in word: [UInt8]) -> Int {
        guard word.count >= typed.count else { return 0 }
        for i in 0..<typed.count where plain(typed[i]) != plain(word[i]) { return 0 }
        return word.count - typed.count
    }

    /// Whether at most one swapped, missing, extra or wrong letter separates the words. Accents do not count.
    static func isOneSlip(_ typed: [UInt8], _ word: [UInt8]) -> Bool {
        typed.withUnsafeBufferPointer { t in
            word.withUnsafeBufferPointer { w in
                guard let tp = t.baseAddress, let wp = w.baseAddress else { return false }
                return isOneSlipRaw(tp, t.count, wp, w.count)
            }
        }
    }

    @inline(__always) static func isOneSlipRaw(_ typed: UnsafePointer<UInt8>, _ typedCount: Int,
                                               _ word: UnsafePointer<UInt8>, _ wordCount: Int) -> Bool {
        let shorter = min(typedCount, wordCount)
        let longer = max(typedCount, wordCount)
        guard longer - shorter < 2 else { return false }
        var head = 0
        while head < shorter, plain(typed[head]) == plain(word[head]) { head += 1 }
        var tail = 0
        while tail < shorter - head, plain(typed[typedCount - 1 - tail]) == plain(word[wordCount - 1 - tail]) { tail += 1 }
        if longer - head - tail < 2 { return true }
        return shorter == longer && longer - head - tail == 2
            && plain(typed[head]) == plain(word[head + 1]) && plain(typed[head + 1]) == plain(word[head])
    }

    /// Weighted Damerau–Levenshtein distance. Neighboring keys and lost accents cost less than distant keys.
    static func cost(_ typed: [UInt8], _ word: [UInt8]) -> Double {
        var a: [Double] = []
        var b: [Double] = []
        var c: [Double] = []
        return cost(typed, word, scratchA: &a, scratchB: &b, scratchC: &c)
    }

    /// Allocation-free overload reusing caller-provided row buffers for hot per-keystroke ranking loops.
    static func cost(_ typed: [UInt8], _ word: [UInt8], scratchA: inout [Double], scratchB: inout [Double],
                     scratchC: inout [Double]) -> Double {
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
        let width = word.count + 1
        if scratchA.count < width { scratchA = [Double](repeating: 0, count: max(width, 32)) }
        if scratchB.count < width { scratchB = [Double](repeating: 0, count: max(width, 32)) }
        if scratchC.count < width { scratchC = [Double](repeating: 0, count: max(width, 32)) }
        var result = 0.0
        scratchA.withUnsafeMutableBufferPointer { bufA in
            scratchB.withUnsafeMutableBufferPointer { bufB in
                scratchC.withUnsafeMutableBufferPointer { bufC in
                    var beforeLast = bufA
                    var last = bufB
                    var row = bufC
                    for j in 0..<width { last[j] = Double(j) }
                    asciiSubTable.withUnsafeBufferPointer { subBuf in
                    let subP = subBuf.baseAddress!
                    for i in 1...typed.count {
                        row[0] = Double(i)
                        let tByte = typed[i - 1]
                        let tPlain = plain(tByte)
                        let tAscii = (97...122).contains(tPlain) ? (Int(tPlain) - 97) * 26 : -1
                        for j in 1...word.count {
                            let wByte = word[j - 1]
                            let subCost: Double
                            if tByte == wByte {
                                subCost = 0
                            } else {
                                let wPlain = plain(wByte)
                                if tPlain == wPlain {
                                    subCost = tByte == tPlain ? 0.15 : 0.6
                                } else if tAscii >= 0, (97...122).contains(wPlain) {
                                    subCost = subP[tAscii + Int(wPlain) - 97]
                                } else {
                                    subCost = 1
                                }
                            }
                            var best = min(last[j] + 1, row[j - 1] + 1, last[j - 1] + subCost)
                            if i > 1, j > 1, tByte == word[j - 2], typed[i - 2] == wByte {
                                best = min(best, beforeLast[j - 2] + 0.5)
                            }
                            row[j] = best
                        }
                        (beforeLast, last, row) = (last, row, beforeLast)
                    }
                    }
                    result = last[word.count]
                }
            }
        }
        return result
    }

    /// Precomputed exact a–z key-pair substitution costs (676 Doubles = 5.4 KB, L1-cache resident,
    /// replacing a 512 KB 256×256 table with bit-identical results).
    private static let asciiSubTable: [Double] = {
        var t = [Double](repeating: 1, count: 26 * 26)
        for a in 0..<26 {
            for b in 0..<26 {
                t[a * 26 + b] = substitutionTableValue(UInt8(97 + a), UInt8(97 + b))
            }
        }
        return t
    }()

    private static func substitution(_ typed: UInt8, _ intended: UInt8) -> Double {
        if typed == intended { return 0 }
        let (a, b) = (plain(typed), plain(intended))
        if a == b { return typed == a ? 0.15 : 0.6 }
        guard (97...122).contains(a), (97...122).contains(b) else { return 1 }
        return asciiSubTable[(Int(a) - 97) * 26 + Int(b) - 97]
    }

    private static func substitutionTableValue(_ typed: UInt8, _ intended: UInt8) -> Double {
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
