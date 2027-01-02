import Foundation

/// Deterministic, zero-weight English Inverse Text Normalization (ITN v2).
/// Ported from Feanor Labs `offline_itn.py` (Apache License 2.0):
/// https://huggingface.co/FeanorLabs/Kirinki-110M
///
/// Converts spoken numbers, decimals, versions, quarters, percentages, currencies, times,
/// month-ordinals, phone numbers, identifiers, slash paths, and unambiguous emails/domains.
public enum OfflineITNFormatter: Sendable {
    private static let units: [String: Int] = [
        "zero": 0, "oh": 0, "one": 1, "two": 2, "three": 3, "four": 4,
        "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
    ]
    private static let teens: [String: Int] = [
        "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14,
        "fifteen": 15, "sixteen": 16, "seventeen": 17, "eighteen": 18, "nineteen": 19,
    ]
    private static let tens: [String: Int] = [
        "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50,
        "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
    ]
    private static let scales: [String: Int] = [
        "hundred": 100, "thousand": 1_000, "million": 1_000_000, "billion": 1_000_000_000,
    ]
    private static let ordinalWords: [String: (Int, String)] = [
        "first": (1, "1st"), "second": (2, "2nd"), "third": (3, "3rd"), "fourth": (4, "4th"),
        "fifth": (5, "5th"), "sixth": (6, "6th"), "seventh": (7, "7th"), "eighth": (8, "8th"),
        "ninth": (9, "9th"), "tenth": (10, "10th"), "eleventh": (11, "11th"), "twelfth": (12, "12th"),
        "thirteenth": (13, "13th"), "fourteenth": (14, "14th"), "fifteenth": (15, "15th"),
        "sixteenth": (16, "16th"), "seventeenth": (17, "17th"), "eighteenth": (18, "18th"),
        "nineteenth": (19, "19th"), "twentieth": (20, "20th"), "thirtieth": (30, "30th"),
    ]
    /// Every word that can be part of a spoken number, except "oh", which is also an interjection.
    static let numberWords = Set(units.keys).union(teens.keys).union(tens.keys).union(scales.keys).union(ordinalWords.keys)
        .subtracting(["oh"])
    private static let unitNouns: Set<String> = [
        "seconds", "second", "minutes", "minute", "hours", "hour", "miles", "mile",
        "feet", "foot", "inches", "inch", "pounds", "grams", "kilograms", "meters",
        "kilometers", "gb", "mb", "kb", "tb", "ms", "hz", "khz", "px",
    ]
    private static let emailBlocklist: Set<String> = [
        "a", "an", "the", "is", "are", "was", "were", "be", "been", "to", "of", "in", "on",
        "for", "with", "by", "from", "or", "and", "but", "if", "it", "we", "he", "she", "they",
        "you", "i", "this", "that", "look", "looking", "meet", "meeting", "back", "live",
        "work", "working", "stay", "staying", "start", "starting", "end", "ending",
        "arrived", "arrive",
    ]
    private static let slashBlocklist: Set<String> = [
        "and", "or", "yes", "no", "true", "false", "he", "she", "they", "him", "her", "his",
        "it", "a", "an", "the", "to", "in", "on", "at", "for", "with", "by", "of", "is", "are",
        "was", "were", "be", "if", "so", "not", "this", "that", "either", "neither", "both",
    ]
    private static let timeFollowBlocklist: Set<String> = unitNouns.union([
        "hundred", "thousand", "million", "billion", "percent", "dollars", "dollar",
        "cents", "cent", "days", "day", "weeks", "week", "months", "month", "years", "year",
        "requests", "commits", "people", "items", "times", "blocks", "floors", "rooms",
        "street", "st", "avenue", "ave", "road", "rd", "lane", "ln", "court", "ct",
        "drive", "dr", "boulevard", "blvd", "way", "place", "pl",
    ])
    private static let scaleNextBlocklist: Set<String> = [
        "hundred", "thousand", "million", "billion", "percent", "dollars", "dollar",
    ]

    private static let digitWordPart = "(?:zero|oh|one|two|three|four|five|six|seven|eight|nine)"
    private static let nonzeroDigitPart = "(?:one|two|three|four|five|six|seven|eight|nine)"
    private static let tenTo99Part =
        "(?:ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|"
        + "(?:twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)(?:[\\s-]+(?:one|two|three|four|five|six|seven|eight|nine))?)"
    private static let minuteWordPart =
        "(?:oh\\s+(?:one|two|three|four|five|six|seven|eight|nine)|"
        + "ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|"
        + "(?:twenty|thirty|forty|fifty)(?:[\\s-]+(?:one|two|three|four|five|six|seven|eight|nine))?)"
    private static let hourWordPart = "(?:one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve)"
    private static let streetSuffixPart =
        "(?:Street|St|Avenue|Ave|Road|Rd|Lane|Ln|Court|Ct|Drive|Dr|Boulevard|Blvd|Way|Place|Pl|Parkway|Pkwy|Circle|Cir|Trail|Trl)"
    private static let scalePart = "(?:hundred|thousand|million|billion)"
    private static let numberWordPart =
        "(?:zero|one|two|three|four|five|six|seven|eight|nine|"
        + "ten|eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|"
        + "twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety|hundred|thousand|million|billion)"
    /// "a few thousand" and "half a million" are quantities, not digits, and no number starts in the middle of another.
    private static let numPhrasePart =
        "(?<!\\b(?:few|several|couple|many|some|half|quarter|point|hundred|thousand|million|billion)\\s)"
        + "(?<!\\b\(scalePart)\\sand\\s)"
        + "(?:a\\s+(?=\(scalePart)\\b)|(?<!\\b(?:a|of)\\s)(?<!\\d\\s)(?=\(scalePart)\\b)|(?!\(scalePart)\\b))"
        + numRunPart
    private static let numRunPart = "\(numberWordPart)(?:[\\s-]+(?:and[\\s-]+)?\(numberWordPart))*"
    private static let digitRunOrPairPart =
        "(?:\(digitWordPart)(?:[\\s,-]+\(digitWordPart)){2,7}|"
        + "\(tenTo99Part)[\\s-]+(?:oh\\s+\(nonzeroDigitPart)|\(tenTo99Part))|"
        + "\(nonzeroDigitPart)[\\s-]+(?:oh\\s+\(nonzeroDigitPart)|\(tenTo99Part)))"
    private static let fracPart =
        "(?:(?:zero|oh|one|two|three|four|five|six|seven|eight|nine)(?:\\s+(?:zero|oh|one|two|three|four|five|six|seven|eight|nine))*|\(numRunPart))"
    /// Lowercase "may" and "march" are verbs: "you may first want to check".
    private static let monthPart =
        "(?:january|february|(?-i:March)|april|(?-i:May)|june|july|august|september|october|november|december)"
    private static let ordKeysPart = ordinalWords.keys.sorted { $0.count > $1.count }.joined(separator: "|")

    private static let emailRE = compile(
        "\\b([A-Za-z][A-Za-z0-9._-]{1,30})\\s+at\\s+([A-Za-z][A-Za-z0-9-]{1,30})\\s+dot\\s+(com|org|net|io|ai|dev|app|edu|gov|co)\\b",
        caseInsensitive: true
    )
    private static let domainRE = compile(
        "(?<!@)\\b([A-Za-z][A-Za-z0-9_-]{1,30})(?:\\s+dot\\s+([A-Za-z][A-Za-z0-9_-]{1,30}))?\\s+dot\\s+(com|org|net|io|ai|co|dev|app|edu|gov|ts|tsx|js|jsx|py|swift|rs|go|json|yaml|yml|toml|md|sql|sh|html|css)\\b",
        caseInsensitive: true
    )
    private static let doctorRE = compile("\\bDoctor\\s+([A-Z][A-Za-z'-]{1,30})\\b", caseInsensitive: false)
    private static let phone10RE = compile(
        "\\b" + Array(repeating: "(\(digitWordPart))", count: 10).joined(separator: "(?:[\\s,-]+)") + "\\b",
        caseInsensitive: true
    )
    private static let phone7RE = compile(
        "\\b(number(?:\\s+is)?|phone(?:\\s+is)?|fax(?:\\s+is)?|call|text|dial)\\s+"
            + Array(repeating: "(\(digitWordPart))", count: 7).joined(separator: "(?:[\\s,-]+)") + "\\b",
        caseInsensitive: true
    )
    private static let hashIDRE = compile("\\b(?:hash|(?<!\\b(?:a|per|\(numberWordPart))\\s)pound)\\s+(\(digitRunOrPairPart)|\(numPhrasePart))\\b", caseInsensitive: true)
    private static let labeledIDRE = compile(
        "\\b(invoice|order|ticket|issue|case|confirmation|ext|extension|pin|port|code)\\s+(?:(number|hash|pound)\\s+)?(\(digitRunOrPairPart))\\b",
        caseInsensitive: true
    )
    private static let quarterRE = compile("\\b(Q)\\s+(one|two|three|four)\\b", caseInsensitive: false)
    private static let labeledSmallIntRE = compile(
        "\\b(version|build|terminal|gate|tier|phase|step|part|chapter|room|floor)\\s+(one|two|three|four|five|six|seven|eight|nine)\\b(?![\\s-]+(?:\(numberWordPart)|oh|point)\\b)",
        caseInsensitive: true
    )
    private static let versionDecRE = compile("\\b(v)\\s+(\(numPhrasePart))((?:\\s+point\\s+\(fracPart))+)\\b", caseInsensitive: true)
    private static let versionIntRE = compile("\\b(v)\\s+(one|two|three|four|five|six|seven|eight|nine|ten)\\b", caseInsensitive: true)
    private static let decPercentRE = compile("\\b(\(numPhrasePart))\\s+point\\s+(\(fracPart))\\s+percent\\b", caseInsensitive: true)
    private static let intPercentRE = compile("\\b(\(numPhrasePart))\\s+percent\\b", caseInsensitive: true)
    private static let dollarsCentsRE = compile("\\b(\(numPhrasePart))\\s+dollars?(?:\\s+and)?\\s+(\(numPhrasePart))\\s+cents?\\b", caseInsensitive: true)
    private static let decScaleDollarsRE = compile("\\b(\(numPhrasePart))\\s+point\\s+(\(fracPart))\\s+(thousand|million|billion)\\s+dollars?\\b", caseInsensitive: true)
    /// Only "from" and "between" make the first number an amount: "the red one to twenty dollars" has one amount.
    private static let dollarsRE = compile(
        "\\b(?:((?:from|between)\\s+)(\(numPhrasePart))((?:\(numberBoundary)\\s+and|\\s+(?:to|or))\\s+))?(\(numPhrasePart))\\s+dollars?\\b",
        caseInsensitive: true
    )
    private static let decimalRE = compile("\\b(\(numPhrasePart))((?:\\s+point\\s+\(fracPart))+)\\b", caseInsensitive: true)
    private static let timeMinRE = compile("\\b(\(hourWordPart))\\s+(\(minuteWordPart))\\s*(a\\.?m\\.?|p\\.?m\\.?)\\b", caseInsensitive: true)
    private static let timeHourRE = compile("\\b(\(hourWordPart))\\s+(a\\.?m\\.?|p\\.?m\\.?)\\b", caseInsensitive: true)
    private static let prepTimeHMRE = compile("\\b(at|around|by|until|till|before|after)\\s+(\(hourWordPart))\\s+(\(minuteWordPart))\\b", caseInsensitive: true)
    private static let prepTimeHRE = compile("\\b(at|around)\\s+(\(hourWordPart))(?=[.,?!]|$)", caseInsensitive: true)
    private static let streetAddrRE = compile("\\b(\(digitRunOrPairPart))\\s+([A-Z][a-z]+(?:\\s+[A-Z][a-z]+)?\\s+\(streetSuffixPart))\\b", caseInsensitive: false)
    private static let digitRun3PlusRE = compile("\\b(\(digitWordPart)(?:[\\s-]+\(digitWordPart)){2,7})\\b", caseInsensitive: true)
    private static let monthOrdRE = compile("\\b(\(monthPart))\\s+(?:the\\s+)?((?:twenty|thirty)[\\s-]+(?:first|second|third|fourth|fifth|sixth|seventh|eighth|ninth)|\(ordKeysPart))\\b", caseInsensitive: true)
    private static let compoundOrdRE = compile("\\b(twenty|thirty|forty|fifty|sixty|seventy|eighty|ninety)[\\s-]+(first|second|third|fourth|fifth|sixth|seventh|eighth|ninth)\\b", caseInsensitive: true)
    private static let standaloneNumRE = compile("\\b(\(numPhrasePart))\\b", caseInsensitive: true)
    private static let slashPathRE = compile("\\b([A-Za-z][A-Za-z0-9_-]{1,24})\\s+slash\\s+(\\d{2,4}|[A-Za-z0-9_-]{2,24})\\b", caseInsensitive: true)
    private static let splitSepRE = compile("[\\s,-]+", caseInsensitive: false)
    private static let wordRE = compile("[a-z]+", caseInsensitive: true)
    private static let numberRunRE = compile(
        "\\b(?:a\\s+(?=\(scalePart)\\b))?\(numberWordPart)(?:[\\s-]+(?:and[\\s-]+)?(?:a\\s+(?=\(scalePart)\\b))?\(numberWordPart))+\\b",
        caseInsensitive: true
    )
    /// "nine hundred and ninety nine billion and ..." down to the last unit.
    private static let maxNumberWords = 26
    /// The ASCII unit separator: no pattern here matches across it, and it never leaves `format`.
    private static let numberBoundary = "\u{1F}"
    private static let nextWordRE = compile("^([a-z]+)\\b", caseInsensitive: true)
    private static let orToAfterRE = compile("^(?:or|to)\\s+(?:one|two|three|four|five|six|seven|eight|nine|ten)\\b(?![\\s-]+\(scalePart)\\b)", caseInsensitive: true)
    private static let orToBeforeRE = compile("(?<!\(numberWordPart)[\\s-])(?<!\\band\\s)\\b(?:one|two|three|four|five|six|seven|eight|nine)\\s+(?:or|to)$", caseInsensitive: true)

    private static func compile(_ pattern: String, caseInsensitive: Bool) -> NSRegularExpression {
        let options: NSRegularExpression.Options = caseInsensitive ? [.caseInsensitive] : []
        do {
            return try NSRegularExpression(pattern: pattern, options: options)
        } catch {
            preconditionFailure("Invalid OfflineITNFormatter regex: \(pattern) -> \(error)")
        }
    }

    private struct TriggerFlags {
        var numberWords = 0
        var digitWords = 0
        var hasOrdinal = false
        var hasAt = false
        var hasDot = false
        var hasDoctor = false
        var hasHashPound = false
        var hasLabeledID = false
        var hasQ = false
        var hasLabeledSmall = false
        var hasV = false
        var hasPercent = false
        var hasDollar = false
        var hasCent = false
        var hasPoint = false
        var hasMeridiem = false
        var hasTimePrep = false
        var hasStreet = false
        var hasMonth = false
        var hasSlash = false
        var hasUnitSep = false

        @inline(__always) var hasNumber: Bool { numberWords > 0 }
        @inline(__always) var any: Bool {
            numberWords > 0 || digitWords > 0 || hasOrdinal || hasDot || hasDoctor || hasSlash
        }
    }

    private static let trigBitNumber: UInt32 = 1 << 0
    private static let trigBitDigit: UInt32 = 1 << 1
    private static let trigBitOrdinal: UInt32 = 1 << 2
    private static let trigBitPoint: UInt32 = 1 << 3
    private static let trigBitPercent: UInt32 = 1 << 4
    private static let trigBitDollar: UInt32 = 1 << 5
    private static let trigBitCent: UInt32 = 1 << 6
    private static let trigBitHashPound: UInt32 = 1 << 7
    private static let trigBitSlash: UInt32 = 1 << 8
    private static let trigBitDoctor: UInt32 = 1 << 9
    private static let trigBitLabeledID: UInt32 = 1 << 10
    private static let trigBitLabeledSmall: UInt32 = 1 << 11
    private static let trigBitTimePrep: UInt32 = 1 << 12
    private static let trigBitStreet: UInt32 = 1 << 13
    private static let trigBitMonth: UInt32 = 1 << 14

    private struct TriggerSlot {
        var lo: UInt64 = 0
        var hi: UInt32 = 0
        var mask: UInt32 = 0
    }

    /// Flat 512-slot open-addressed ASCII table (8 KB, L1-resident) for zero-allocation lookup of 4...12 byte ITN trigger words.
    private static let triggerTable: [TriggerSlot] = {
        let size = 512
        let mask = size - 1
        var table = [TriggerSlot](repeating: TriggerSlot(), count: size)
        func insert(_ word: String, _ bit: UInt32) {
            let bytes = Array(word.utf8)
            guard bytes.count >= 4, bytes.count <= 12 else { return }
            var lo: UInt64 = 0
            var hi: UInt32 = 0
            for idx in 0..<bytes.count {
                if idx < 8 {
                    lo |= UInt64(bytes[idx]) << UInt64(idx * 8)
                } else {
                    hi |= UInt32(bytes[idx]) << UInt32((idx - 8) * 8)
                }
            }
            var slot = Int(((lo ^ (lo >> 33) ^ UInt64(hi) &* 0x9E37_79B1) &* 0xFF51_AFD7_ED55_8CCD) >> 55) & mask
            while table[slot].mask != 0 {
                if table[slot].lo == lo && table[slot].hi == hi {
                    table[slot].mask |= bit
                    return
                }
                slot = (slot + 1) & mask
            }
            table[slot] = TriggerSlot(lo: lo, hi: hi, mask: bit)
        }
        for w in units.keys where w != "oh" { insert(w, trigBitNumber | trigBitDigit) }
        for w in teens.keys { insert(w, trigBitNumber) }
        for w in tens.keys { insert(w, trigBitNumber) }
        for w in scales.keys { insert(w, trigBitNumber) }
        for w in ordinalWords.keys { insert(w, trigBitOrdinal) }
        insert("point", trigBitPoint)
        insert("percent", trigBitPercent)
        insert("dollar", trigBitDollar)
        insert("dollars", trigBitDollar)
        insert("cent", trigBitCent)
        insert("cents", trigBitCent)
        insert("hash", trigBitHashPound)
        insert("pound", trigBitHashPound)
        insert("slash", trigBitSlash)
        insert("doctor", trigBitDoctor)
        for w in ["invoice", "order", "ticket", "issue", "case", "confirmation", "ext", "extension", "pin", "port", "code"] {
            insert(w, trigBitLabeledID)
        }
        for w in ["version", "build", "terminal", "gate", "tier", "phase", "step", "part", "chapter", "room", "floor"] {
            insert(w, trigBitLabeledSmall)
        }
        for w in ["at", "around", "by", "until", "till", "before", "after"] {
            insert(w, trigBitTimePrep)
        }
        for w in ["street", "st", "avenue", "ave", "road", "rd", "lane", "ln", "court", "ct",
                  "drive", "dr", "boulevard", "blvd", "way", "place", "pl", "parkway", "pkwy", "circle", "cir", "trail", "trl"] {
            insert(w, trigBitStreet)
        }
        for w in ["january", "february", "march", "april", "may", "june",
                  "july", "august", "september", "october", "november", "december"] {
            insert(w, trigBitMonth)
        }
        return table
    }()

    /// Single zero-allocation UTF-8 scan computing sound necessary trigger flags for all 28 ITN rules.
    /// Plain English prose without numbers, domains, titles, or slashes exits in < 0.2 µs instead of running 28 regexes.
    private static func scanTriggers(_ text: String) -> TriggerFlags {
        var flags = TriggerFlags()
        var copy = text
        triggerTable.withUnsafeBufferPointer { tblBuf in
            guard let tbl = tblBuf.baseAddress else { return }
            let tblMask = 511
            copy.withUTF8 { raw in
                guard let base = raw.baseAddress else { return }
                let n = raw.count
                var i = 0
                var wordBuf = (UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0),
                               UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0), UInt8(0))
                withUnsafeMutableBytes(of: &wordBuf) { wRaw in
                    let wp = wRaw.baseAddress!.assumingMemoryBound(to: UInt8.self)
                    while i < n {
                        let b = base[i]
                        if b == 0x1F { flags.hasUnitSep = true; i += 1; continue }
                        let isUpper = b >= 65 && b <= 90
                        let isLower = b >= 97 && b <= 122
                        guard isUpper || isLower else { i += 1; continue }

                        let start = i
                        var len = 0
                        while i < n {
                            let c = base[i]
                            if c >= 65 && c <= 90 {
                                if len < 16 { wp[len] = c | 0x20 }
                                len += 1
                                i += 1
                            } else if c >= 97 && c <= 122 {
                                if len < 16 { wp[len] = c }
                                len += 1
                                i += 1
                            } else {
                                break
                            }
                        }

                        // Catch attached "a.m" / "p.m" (including "thirtya.m.") and attached "thirtyam" / "fivepm".
                        if len <= 16, i + 1 < n, base[i] == 46, (base[i + 1] | 0x20) == 109 {
                            let lastC = wp[len - 1]
                            if lastC == 97 || lastC == 112 { flags.hasMeridiem = true }
                        }
                        if len == 1 {
                            let c0 = wp[0]
                            if c0 == 113 && base[start] == 81 { flags.hasQ = true } // 'Q'
                            else if c0 == 118 { flags.hasV = true } // 'v' / 'V'
                            continue
                        }
                        if len >= 4 && len <= 16 && wp[len - 1] == 109 && (wp[len - 2] == 97 || wp[len - 2] == 112) {
                            flags.hasMeridiem = true
                        }
                        guard len <= 12 else { continue }
                        let c0 = wp[0], c1 = wp[1]
                        switch len {
                        case 2:
                            if c0 == 111 && c1 == 104 { flags.digitWords += 1 } // oh
                            else if c0 == 97 && c1 == 116 { flags.hasAt = true; flags.hasTimePrep = true } // at
                            else if (c0 == 97 || c0 == 112) && c1 == 109 { flags.hasMeridiem = true } // am, pm
                            else if c0 == 98 && c1 == 121 { flags.hasTimePrep = true } // by
                            else if (c0 == 115 && c1 == 116) || (c0 == 114 && c1 == 100) || (c0 == 108 && c1 == 110)
                                 || (c0 == 99 && c1 == 116) || (c0 == 100 && c1 == 114) || (c0 == 112 && c1 == 108) {
                                flags.hasStreet = true
                            }
                        case 3:
                            let c2 = wp[2]
                            if c0 == 111 && c1 == 110 && c2 == 101 { flags.numberWords += 1; flags.digitWords += 1 } // one
                            else if c0 == 116 && c1 == 119 && c2 == 111 { flags.numberWords += 1; flags.digitWords += 1 } // two
                            else if c0 == 115 && c1 == 105 && c2 == 120 { flags.numberWords += 1; flags.digitWords += 1 } // six
                            else if c0 == 116 && c1 == 101 && c2 == 110 { flags.numberWords += 1 } // ten
                            else if c0 == 100 && c1 == 111 && c2 == 116 { flags.hasDot = true } // dot
                            else if (c0 == 101 && c1 == 120 && c2 == 116) || (c0 == 112 && c1 == 105 && c2 == 110) {
                                flags.hasLabeledID = true
                            } else if c0 == 109 && c1 == 97 && c2 == 121 { flags.hasMonth = true } // may
                            else if (c0 == 97 && c1 == 118 && c2 == 101) || (c0 == 119 && c1 == 97 && c2 == 121)
                                 || (c0 == 99 && c1 == 105 && c2 == 114) || (c0 == 116 && c1 == 114 && c2 == 108) {
                                flags.hasStreet = true
                            }
                        default:
                            // Zero-pad tail bytes [len..<12] so packed (lo: UInt64, hi: UInt32) matches table keys directly.
                            for z in len..<12 { wp[z] = 0 }
                            let lo = wRaw.loadUnaligned(fromByteOffset: 0, as: UInt64.self)
                            let hi = wRaw.loadUnaligned(fromByteOffset: 8, as: UInt32.self)
                            var slot = Int(((lo ^ (lo >> 33) ^ UInt64(hi) &* 0x9E37_79B1) &* 0xFF51_AFD7_ED55_8CCD) >> 55) & tblMask
                            while true {
                                let entry = tbl[slot]
                                if entry.mask == 0 { break }
                                if entry.lo == lo && entry.hi == hi {
                                    let m = entry.mask
                                    if (m & trigBitNumber) != 0 { flags.numberWords += 1 }
                                    if (m & trigBitDigit) != 0 { flags.digitWords += 1 }
                                    if (m & trigBitOrdinal) != 0 { flags.hasOrdinal = true }
                                    if (m & trigBitPoint) != 0 { flags.hasPoint = true }
                                    if (m & trigBitPercent) != 0 { flags.hasPercent = true }
                                    if (m & trigBitDollar) != 0 { flags.hasDollar = true }
                                    if (m & trigBitCent) != 0 { flags.hasCent = true }
                                    if (m & trigBitHashPound) != 0 { flags.hasHashPound = true }
                                    if (m & trigBitSlash) != 0 { flags.hasSlash = true }
                                    if (m & trigBitDoctor) != 0 { flags.hasDoctor = true }
                                    if (m & trigBitLabeledID) != 0 { flags.hasLabeledID = true }
                                    if (m & trigBitLabeledSmall) != 0 { flags.hasLabeledSmall = true }
                                    if (m & trigBitTimePrep) != 0 { flags.hasTimePrep = true }
                                    if (m & trigBitStreet) != 0 { flags.hasStreet = true }
                                    if (m & trigBitMonth) != 0 { flags.hasMonth = true }
                                    break
                                }
                                slot = (slot + 1) & tblMask
                            }
                        }
                    }
                }
            }
        }
        return flags
    }

    public static func format(_ text: String) -> String {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return text }
        let flags = scanTriggers(text)
        guard flags.any else {
            return flags.hasUnitSep ? text.replacingOccurrences(of: numberBoundary, with: "") : text
        }

        let didSeparate = flags.numberWords >= 2
        var out = didSeparate ? separateNumbers(text) : text

        // 1. Emails, standalone domains/files, titles
        if flags.hasAt && flags.hasDot {
            out = replace(out, with: emailRE) { match, ns in
                let user = group(match, 1, in: ns)
                let domain = group(match, 2, in: ns)
                let tld = group(match, 3, in: ns)
                guard !emailBlocklist.contains(user.lowercased()), !emailBlocklist.contains(domain.lowercased()) else {
                    return group(match, 0, in: ns)
                }
                return "\(user.lowercased())@\(domain.lowercased()).\(tld.lowercased())"
            }
        }
        if flags.hasDot {
            out = replace(out, with: domainRE) { match, ns in
                let p1 = group(match, 1, in: ns)
                let p2 = optionalGroup(match, 2, in: ns)
                let ext = group(match, 3, in: ns)
                guard !emailBlocklist.contains(p1.lowercased()) else { return group(match, 0, in: ns) }
                if let p2, emailBlocklist.contains(p2.lowercased()) { return group(match, 0, in: ns) }
                var parts = [p1.lowercased()]
                if let p2 { parts.append(p2.lowercased()) }
                parts.append(ext.lowercased())
                return parts.joined(separator: ".")
            }
        }
        if flags.hasDoctor {
            out = replace(out, with: doctorRE) { match, ns in "Dr. \(group(match, 1, in: ns))" }
        }

        // 1b. Phone numbers
        if flags.digitWords >= 10 {
            out = replace(out, with: phone10RE) { match, ns in
                let digits = (1...10).compactMap { units[group(match, $0, in: ns).lowercased()].map(String.init) }.joined()
                guard digits.count == 10 else { return group(match, 0, in: ns) }
                let a = digits.prefix(3), b = digits.dropFirst(3).prefix(3), c = digits.suffix(4)
                return "(\(a)) \(b)-\(c)"
            }
        }
        if flags.digitWords >= 7 {
            out = replace(out, with: phone7RE) { match, ns in
                let prefix = group(match, 1, in: ns)
                let digits = (2...8).compactMap { units[group(match, $0, in: ns).lowercased()].map(String.init) }.joined()
                guard digits.count == 7 else { return group(match, 0, in: ns) }
                return "\(prefix) \(digits.prefix(3))-\(digits.suffix(4))"
            }
        }

        // 1c. Identifiers, quarters, labeled small integers
        if flags.hasHashPound && (flags.hasNumber || flags.digitWords > 0) {
            out = replace(out, with: hashIDRE) { match, ns in
                guard let parsed = parseDigitRunOrPair(group(match, 1, in: ns)) else { return group(match, 0, in: ns) }
                return "#\(parsed)"
            }
        }
        if flags.hasLabeledID && (flags.hasNumber || flags.digitWords > 0) {
            out = replace(out, with: labeledIDRE) { match, ns in
                let label = group(match, 1, in: ns)
                let sepKW = optionalGroup(match, 2, in: ns)?.lowercased()
                let numRaw = group(match, 3, in: ns)
                guard let parsed = parseDigitRunOrPair(numRaw) else { return group(match, 0, in: ns) }
                return (sepKW == "hash" || sepKW == "pound") ? "\(label) #\(parsed)" : "\(label) \(parsed)"
            }
        }
        if flags.hasQ && flags.digitWords > 0 {
            out = replace(out, with: quarterRE) { match, ns in
                let n = units[group(match, 2, in: ns).lowercased()] ?? 0
                return "\(group(match, 1, in: ns))\(n)"
            }
        }
        if flags.hasLabeledSmall && flags.digitWords > 0 {
            out = replace(out, with: labeledSmallIntRE) { match, ns in
                let n = units[group(match, 2, in: ns).lowercased()] ?? 0
                return "\(group(match, 1, in: ns)) \(n)"
            }
        }

        // 2. Version strings
        if flags.hasV && flags.hasNumber {
            if flags.hasPoint {
                out = replace(out, with: versionDecRE) { match, ns in
                    parseDottedPhrase(group(match, 2, in: ns), group(match, 3, in: ns)).map { "v\($0)" } ?? group(match, 0, in: ns)
                }
            }
            out = replace(out, with: versionIntRE) { match, ns in
                guard let val = parseNumberWords(group(match, 2, in: ns)) else { return group(match, 0, in: ns) }
                return "v\(val)"
            }
        }

        // 3. Percentages
        if flags.hasPercent && flags.hasNumber {
            if flags.hasPoint {
                out = replace(out, with: decPercentRE) { match, ns in
                    guard let dec = parseDecimalPhrase(group(match, 1, in: ns), group(match, 2, in: ns)) else {
                        return group(match, 0, in: ns)
                    }
                    return "\(dec)%"
                }
            }
            out = replace(out, with: intPercentRE) { match, ns in
                guard let val = parseNumberWords(group(match, 1, in: ns)) else { return group(match, 0, in: ns) }
                return "\(val)%"
            }
        }

        // 4. Currency
        if flags.hasDollar && flags.hasNumber {
            if flags.hasCent {
                out = replace(out, with: dollarsCentsRE) { match, ns in
                    guard let d = parseNumberWords(group(match, 1, in: ns)),
                          let c = parseNumberWords(group(match, 2, in: ns)),
                          (0...99).contains(c) else { return group(match, 0, in: ns) }
                    return formatCurrency(d, cents: c)
                }
            }
            if flags.hasPoint {
                out = replace(out, with: decScaleDollarsRE) { match, ns in
                    guard let dec = parseDecimalPhrase(group(match, 1, in: ns), group(match, 2, in: ns)) else {
                        return group(match, 0, in: ns)
                    }
                    return "$\(dec) \(group(match, 3, in: ns).lowercased())"
                }
            }
            out = replace(out, with: dollarsRE) { match, ns in
                let high = group(match, 4, in: ns)
                guard let highValue = parseNumberWords(high) else { return group(match, 0, in: ns) }
                guard let low = optionalGroup(match, 2, in: ns) else { return formatCurrency(highValue) }
                // "between two and three hundred dollars" may start at $2 or at $200, so "two" stays as spoken.
                let isClear = hasScale(low) || !hasScale(high)
                let lowText = isClear ? parseNumberWords(low).map { formatCurrency($0) } : nil
                return group(match, 1, in: ns) + (lowText ?? low) + group(match, 3, in: ns) + formatCurrency(highValue)
            }
        }

        // 5. Standalone decimals
        if flags.hasPoint && flags.hasNumber {
            out = replace(out, with: decimalRE) { match, ns in
                parseDottedPhrase(group(match, 1, in: ns), group(match, 2, in: ns)) ?? group(match, 0, in: ns)
            }
        }

        // 6. Times
        if flags.hasNumber && (flags.hasMeridiem || flags.hasTimePrep) {
            out = replaceTimes(out, hasMeridiem: flags.hasMeridiem, hasTimePrep: flags.hasTimePrep)
        }

        // 6b. Street addresses and digit runs (step 1 "Doctor" -> "Dr." can introduce a street suffix).
        if (flags.hasStreet || flags.hasDoctor) && (flags.hasNumber || flags.digitWords > 0) {
            out = replace(out, with: streetAddrRE) { match, ns in
                guard let parsed = parseDigitRunOrPair(group(match, 1, in: ns)) else { return group(match, 0, in: ns) }
                return "\(parsed) \(group(match, 2, in: ns))"
            }
        }
        if flags.digitWords >= 3 {
            out = replace(out, with: digitRun3PlusRE) { match, ns in
                let after = neighbors(of: match.range, in: ns).after
                if let nextW = firstGroup(after, with: nextWordRE), scaleNextBlocklist.contains(nextW) {
                    return group(match, 0, in: ns)
                }
                return parseDigitRunOrPair(group(match, 1, in: ns)) ?? group(match, 0, in: ns)
            }
        }

        // 7. Month-ordinals & compound ordinals
        if flags.hasOrdinal {
            if flags.hasMonth {
                out = replace(out, with: monthOrdRE) { match, ns in
                    guard let ord = parseOrdinal(group(match, 2, in: ns)) else { return group(match, 0, in: ns) }
                    return "\(group(match, 1, in: ns)) \(ord)"
                }
            }
            if flags.hasNumber {
                out = replace(out, with: compoundOrdRE) { match, ns in
                    // "a thirty second break" is a length of time.
                    let isDuration = group(match, 2, in: ns).lowercased() == "second"
                        && neighbors(of: match.range, in: ns).before.split(separator: " ").last == "a"
                    return isDuration ? group(match, 0, in: ns) : parseOrdinal(group(match, 0, in: ns)) ?? group(match, 0, in: ns)
                }
            }
        }

        // 8. Standalone numbers >= 10, years, and 2..9 before explicit units
        if flags.hasNumber {
            out = replace(out, with: standaloneNumRE) { match, ns in
                let raw = group(match, 0, in: ns)
                let lower = raw.lowercased()
                let (before, after) = neighbors(of: match.range, in: ns)

                if scales[lower] != nil || ["a hundred", "a thousand", "a million", "a billion"].contains(lower) {
                    return raw
                }
                if firstGroup(after, with: orToAfterRE) != nil || firstMatch(before, with: orToBeforeRE) {
                    return raw
                }
                if (lower == "a hundred" || lower == "one hundred") && after.hasPrefix("percent") {
                    return raw
                }
                guard let val = parseNumberWords(raw) else { return raw }
                let nextWord = firstGroup(after, with: nextWordRE)
                if val >= 10 {
                    let tokens = splitTokens(lower), tokenCount = tokens.count
                    if parseSpokenYear(tokens) != nil, nextWord == "year" || nextWord == "years" {
                        return raw  // "twenty ten year olds"
                    }
                    if (1900...2099).contains(val), tokenCount == 2 || tokenCount == 3 {
                        return String(val)
                    }
                    return formatInt(val)
                }
                if (2...9).contains(val), let nextWord, unitNouns.contains(nextWord) {
                    return String(val)
                }
                return raw
            }
        }

        // 9. Slash paths
        if flags.hasSlash {
            out = replace(out, with: slashPathRE) { match, ns in
                let lhs = group(match, 1, in: ns)
                let rhs = group(match, 2, in: ns)
                guard !slashBlocklist.contains(lhs.lowercased()), !slashBlocklist.contains(rhs.lowercased()) else {
                    return group(match, 0, in: ns)
                }
                return "\(lhs)/\(rhs)"
            }
        }

        return (didSeparate || flags.hasUnitSep) ? out.replacingOccurrences(of: numberBoundary, with: "") : out
    }

    /// The few words on each side of a match, never the whole text: a long dictation would then cost its length squared.
    private static func neighbors(of range: NSRange, in ns: NSString) -> (before: String, after: String) {
        let start = max(0, range.location - 48), end = NSMaxRange(range)
        func words(_ range: NSRange) -> String {
            ns.substring(with: range).trimmingCharacters(in: .whitespaces).lowercased()
        }
        return (words(NSRange(location: start, length: range.location - start)),
                words(NSRange(location: end, length: min(48, ns.length - end))))
    }

    /// Marks where one spoken number ends and the next begins, so "two hundred and three hundred" stays two numbers.
    private static func separateNumbers(_ text: String) -> String {
        replace(text, with: numberRunRE) { match, ns in
            let phrase = group(match, 0, in: ns) as NSString
            let words = wordRE.matches(in: phrase as String, range: NSRange(location: 0, length: phrase.length)).map(\.range)
            let tokens = words.map { phrase.substring(with: $0).lowercased() }
            let numbers = numberRanges(in: tokens, afterBetween: neighbors(of: match.range, in: ns).before.hasSuffix("between"))
            let marked = NSMutableString(string: phrase)
            for (number, next) in zip(numbers, numbers.dropFirst()).reversed() {
                // Side by side without "and", small numbers are a time, an ID or a year: "at two thirty".
                let joined = number.upperBound < next.lowerBound
                if joined || [number, next].allSatisfy({ tokens[$0].contains { scales[$0] != nil } }) {
                    marked.insert(numberBoundary, at: NSMaxRange(words[number.upperBound - 1]))
                }
            }
            return marked as String
        }
    }

    /// The numbers named by a run of number words: "two hundred and three hundred" -> [0..<2, 3..<5].
    private static func numberRanges(in tokens: [String], afterBetween: Bool) -> [Range<Int>] {
        if parseNumber(tokens[...]) != nil {
            // "between two hundred and ten" has two endpoints even in descending order.
            guard afterBetween else { return [0..<tokens.count] }
            let split = tokens.indices.first { i in
                tokens[i] == "and" && parseNumber(tokens[..<i]) != nil && parseNumber(tokens[(i + 1)...]) != nil
            }
            return split.map { [0..<$0, $0 + 1..<tokens.count] } ?? [0..<tokens.count]
        }
        var ranges: [Range<Int>] = []
        var start = 0
        while start < tokens.count {
            // The longest reading that leaves the next number whole: never "... and two | hundred" or "thirty | two".
            let end = (start + 1...min(start + maxNumberWords, tokens.count)).last { end in
                parseNumber(tokens[start..<end], hundredAfterAnd: false) != nil && (end == tokens.count
                    || (scales[tokens[end]] == nil && (tens[tokens[end - 1]] == nil || units[tokens[end]] == nil)))
            }
            if let end { ranges.append(start..<end) }
            start = end ?? start + 1
        }
        return ranges
    }

    static func isScale(_ word: String) -> Bool { scales[word] != nil }

    private static func hasScale(_ phrase: String) -> Bool { splitTokens(phrase.lowercased()).contains(where: isScale) }

    /// Exactly one number, with or without a decimal part: false for "one hundred and two hundred".
    static func isOneNumber(_ words: [String], after prefix: String?, before next: String?) -> Bool {
        if prefix == "between", words.contains("and") {
            let tokens = splitTokens(words.joined(separator: " "))
            guard numberRanges(in: tokens, afterBetween: true).count == 1 else { return false }
        }
        // In "at seven, actually eight thirty", the replacement inherits the time preposition.
        if let prefix, words.count > 1, !timeFollowBlocklist.contains(next ?? "") {
            let phrase = ([prefix] + words).joined(separator: " ")
            let full = NSRange(phrase.startIndex..., in: phrase)
            if prepTimeHMRE.firstMatch(in: phrase, range: full)?.range == full { return true }
        }
        let parts = words.split(separator: "point", omittingEmptySubsequences: false)
        return parts.allSatisfy { part in
            !part.isEmpty && (part.count == 1 && part.contains { $0.contains(where: \.isNumber) }
                || part.allSatisfy { units[$0] != nil } && (part.count == 1 || parts.count > 1)
                || parseNumberWords(part.joined(separator: " ")) != nil)
        }
    }

    public static func parseNumberWords(_ phrase: String) -> Int? {
        parseNumber(splitTokens(phrase.lowercased())[...])
    }

    /// Reads exactly one English cardinal or spoken year. Scales fall from left to right and "and" only follows a scale,
    /// so words that hold two numbers return nil instead of a number nobody said. "two thousand and five hundred" is one
    /// number on its own; among several, `hundredAfterAnd: false` lets that "and" start the next one.
    private static func parseNumber(_ tokens: ArraySlice<String>, hundredAfterAnd: Bool = true) -> Int? {
        if tokens.elementsEqual(["zero"]) { return 0 }
        if let year = parseSpokenYear(Array(tokens)) { return year }
        var total = 0
        var group = 0            // the part below the next scale
        var room = 100           // the next plain number must be smaller than this
        var lastScale = Int.max
        var afterAnd = false
        for (i, token) in zip(tokens.indices, tokens) {
            if let value = tens[token] ?? teens[token] ?? units[token], value > 0 {
                guard value < room else { return nil }
                group += value
                room = tens[token] == nil ? 0 : 10
            } else if token == "a", i == tokens.startIndex, tokens.count > 1 {
                guard scales[tokens[i + 1]] != nil else { return nil }
            } else if let scale = scales[token] {
                if total + group == 0, i - tokens.startIndex <= 1 { group = 1 }  // "a hundred", "hundred and fifty"
                guard group > 0, scale < lastScale else { return nil }
                if scale == 100 {
                    guard group < 100, hundredAfterAnd || !afterAnd else { return nil }
                    group *= 100
                } else {
                    total += group * scale
                    group = 0
                    lastScale = scale
                }
                room = 100
                afterAnd = false
            } else if token == "and", i > tokens.startIndex, i + 1 < tokens.endIndex {
                guard scales[tokens[i - 1]] != nil else { return nil }
                afterAnd = true
            } else {
                return nil
            }
        }
        return total + group > 0 ? total + group : nil
    }

    /// "twenty twenty six" -> 2026, "nineteen oh five" -> 1905
    private static func parseSpokenYear(_ tokens: [String]) -> Int? {
        guard (2...3).contains(tokens.count), let century = ["nineteen": 1900, "twenty": 2000][tokens[0]] else { return nil }
        if tokens.count == 2 { return (tens[tokens[1]] ?? teens[tokens[1]]).map { century + $0 } }
        guard let unit = units[tokens[2]], unit > 0 else { return nil }
        return tokens[1] == "oh" ? century + unit : tens[tokens[1]].map { century + $0 + unit }
    }

    private static func replaceTimes(_ text: String, hasMeridiem: Bool, hasTimePrep: Bool) -> String {
        var out = text
        if hasMeridiem {
            out = replace(out, with: timeMinRE) { match, ns in
                guard let h = parseNumberWords(group(match, 1, in: ns)), (1...12).contains(h),
                      let minText = parseMinute(group(match, 2, in: ns)) else { return group(match, 0, in: ns) }
                let mer = group(match, 3, in: ns).replacingOccurrences(of: ".", with: "").uppercased()
                return "\(h):\(minText) \(mer)"
            }
            out = replace(out, with: timeHourRE) { match, ns in
                guard let h = parseNumberWords(group(match, 1, in: ns)), (1...12).contains(h) else { return group(match, 0, in: ns) }
                let mer = group(match, 2, in: ns).replacingOccurrences(of: ".", with: "").uppercased()
                return "\(h) \(mer)"
            }
        }
        if hasTimePrep {
            out = replace(out, with: prepTimeHMRE) { match, ns in
                let after = neighbors(of: match.range, in: ns).after
                if let nextW = firstGroup(after, with: nextWordRE), timeFollowBlocklist.contains(nextW) {
                    return group(match, 0, in: ns)
                }
                if after.hasPrefix("a.m") || after.hasPrefix("p.m") || after.hasPrefix("am") || after.hasPrefix("pm") {
                    return group(match, 0, in: ns)
                }
                guard let h = parseNumberWords(group(match, 2, in: ns)), (1...12).contains(h),
                      let minText = parseMinute(group(match, 3, in: ns)) else { return group(match, 0, in: ns) }
                return "\(group(match, 1, in: ns)) \(h):\(minText)"
            }
            out = replace(out, with: prepTimeHRE) { match, ns in
                guard let h = parseNumberWords(group(match, 2, in: ns)), (1...12).contains(h) else { return group(match, 0, in: ns) }
                return "\(group(match, 1, in: ns)) \(h)"
            }
        }
        return out
    }

    private static func parseMinute(_ phrase: String) -> String? {
        let toks = splitTokens(phrase.lowercased())
        if toks.count == 2, toks[0] == "oh", let u = units[toks[1]], toks[1] != "oh" {
            return String(format: "%02d", u)
        }
        guard let v = parseNumberWords(phrase), (0...59).contains(v) else { return nil }
        return String(format: "%02d", v)
    }

    /// One "point" is a decimal; more make a version ("two point one point three" -> 2.1.3), read one number at a time.
    private static func parseDottedPhrase(_ whole: String, _ rest: String) -> String? {
        let parts = rest.lowercased().components(separatedBy: "point").dropFirst()
        if parts.count == 1, let fraction = parts.first { return parseDecimalPhrase(whole, fraction) }
        let numbers = ([whole] + parts).map { splitTokens($0) == ["oh"] ? 0 : parseNumberWords($0) }
        return numbers.contains(nil) ? nil : numbers.compactMap { $0.map(String.init) }.joined(separator: ".")
    }

    private static func parseDecimalPhrase(_ intPart: String, _ fracPart: String) -> String? {
        guard let intVal = parseNumberWords(intPart) else { return nil }
        let fracTokens = splitTokens(fracPart.lowercased())
        guard !fracTokens.isEmpty else { return nil }
        if fracTokens.allSatisfy({ units[$0] != nil }) {
            let digits = fracTokens.compactMap { units[$0].map(String.init) }.joined()
            return "\(intVal).\(digits)"
        }
        if let fracVal = parseNumberWords(fracPart), (0..<1000).contains(fracVal) {
            return "\(intVal).\(fracVal)"
        }
        return nil
    }

    private static func parseOrdinal(_ text: String) -> String? {
        let clean = splitTokens(text.lowercased()).joined(separator: " ")
        if let entry = ordinalWords[clean] { return entry.1 }
        let parts = clean.split(separator: " ").map(String.init)
        if parts.count == 2, let t = tens[parts[0]], let o = ordinalWords[parts[1]] {
            return ordinalSuffix(t + o.0)
        }
        return nil
    }

    private static func ordinalSuffix(_ n: Int) -> String {
        if (11...13).contains(n % 100) { return "\(n)th" }
        return switch n % 10 {
        case 1: "\(n)st"
        case 2: "\(n)nd"
        case 3: "\(n)rd"
        default: "\(n)th"
        }
    }

    private static func parseDigitRunOrPair(_ phrase: String) -> String? {
        let tokens = splitTokens(phrase.lowercased())
        guard !tokens.isEmpty else { return nil }
        if tokens.count >= 3, tokens.allSatisfy({ units[$0] != nil }) {
            return tokens.compactMap { units[$0].map(String.init) }.joined()
        }
        func parse10to99(_ toks: ArraySlice<String>) -> Int? {
            if toks.count == 1, let v = teens[toks[toks.startIndex]] ?? tens[toks[toks.startIndex]] { return v }
            if toks.count == 2, let t = tens[toks[toks.startIndex]],
               let u = units[toks[toks.startIndex + 1]], toks[toks.startIndex + 1] != "oh" {
                return t + u
            }
            return nil
        }
        func parseSecondPair(_ toks: ArraySlice<String>) -> String? {
            if toks.count == 2, toks[toks.startIndex] == "oh",
               let u = units[toks[toks.startIndex + 1]], toks[toks.startIndex + 1] != "oh" {
                return "0\(u)"
            }
            if let v = parse10to99(toks) { return String(format: "%02d", v) }
            return nil
        }
        if let u = units[tokens[0]], tokens[0] != "oh", let sec = parseSecondPair(tokens[1...]) {
            return "\(u)\(sec)"
        }
        for split in [1, 2] where split < tokens.count {
            if let first = parse10to99(tokens[..<split]), let sec = parseSecondPair(tokens[split...]) {
                return "\(first)\(sec)"
            }
        }
        return parseNumberWords(phrase).map(String.init)
    }

    private static func formatInt(_ n: Int) -> String {
        guard abs(n) >= 10_000 else { return String(n) }
        return formatWithCommas(n)
    }

    private static func formatCurrency(_ n: Int, cents: Int? = nil) -> String {
        if let cents {
            let formatted = n >= 10_000 ? formatWithCommas(n) : String(n)
            return "$\(formatted).\(String(format: "%02d", cents))"
        }
        if n >= 1_000_000_000, n % 1_000_000_000 == 0 { return "$\(n / 1_000_000_000) billion" }
        if n >= 1_000_000, n % 1_000_000 == 0 { return "$\(n / 1_000_000) million" }
        return n >= 1_000 ? "$\(formatWithCommas(n))" : "$\(n)"
    }

    private static func formatWithCommas(_ value: Int) -> String {
        let sign = value < 0 ? "-" : ""
        let chars = Array(String(abs(value)))
        var out = ""
        out.reserveCapacity(chars.count + chars.count / 3 + 1)
        for (idx, ch) in chars.enumerated() {
            if idx > 0 && (chars.count - idx) % 3 == 0 { out.append(",") }
            out.append(ch)
        }
        return sign + out
    }

    private static func splitTokens(_ text: String) -> [String] {
        let ns = text as NSString
        let matches = splitSepRE.matches(in: text, range: NSRange(location: 0, length: ns.length))
        var out: [String] = []
        var cursor = 0
        for m in matches {
            if m.range.location > cursor {
                out.append(ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor)))
            }
            cursor = m.range.location + m.range.length
        }
        if cursor < ns.length {
            out.append(ns.substring(from: cursor))
        }
        return out.filter { !$0.isEmpty }
    }

    private static func replace(
        _ input: String,
        with regex: NSRegularExpression,
        transform: (NSTextCheckingResult, NSString) -> String
    ) -> String {
        let ns = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return input }
        let mutable = NSMutableString(string: input)
        for match in matches.reversed() {
            let replacement = transform(match, ns)
            mutable.replaceCharacters(in: match.range, with: replacement)
        }
        return mutable as String
    }

    private static func group(_ match: NSTextCheckingResult, _ index: Int, in ns: NSString) -> String {
        let range = match.range(at: index)
        guard range.location != NSNotFound else { return "" }
        return ns.substring(with: range)
    }

    private static func optionalGroup(_ match: NSTextCheckingResult, _ index: Int, in ns: NSString) -> String? {
        let range = match.range(at: index)
        guard range.location != NSNotFound else { return nil }
        return ns.substring(with: range)
    }

    private static func firstGroup(_ text: String, with regex: NSRegularExpression) -> String? {
        let ns = text as NSString
        guard let m = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return m.numberOfRanges > 1 ? optionalGroup(m, 1, in: ns) : group(m, 0, in: ns)
    }

    private static func firstMatch(_ text: String, with regex: NSRegularExpression) -> Bool {
        let ns = text as NSString
        return regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) != nil
    }
}
