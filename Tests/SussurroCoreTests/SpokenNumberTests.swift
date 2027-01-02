import Darwin
@testable import SussurroCore
import Testing

/// 0.9.0 to 0.9.2 could write a number nobody said. These tests hold the correction guard and the number formatter to one
/// rule: every number in the final text was spoken, and one is missing only when the speaker corrected it.
struct SpokenNumberTests {
    private static func finalText(_ words: [String], _ labels: [Int]) -> String {
        let reviewed = SpokenCorrectionGuard.review(words: words, labels: labels)
        return OfflineITNFormatter.format(KirinkiEditCore.applyLabels(words: words, labels: reviewed))
    }

    /// Labels recorded from the published Kirinki-Edit-14M weights.
    @Test(arguments: [
        // 0.9.2: "build 4.4 point three", "$55,560", "1.5 people", "build 2025", "2035 people"
        ("This started in build four point two wait, no, four point three.", [1, 1, 1, 1, 1, 1, 0, 0, 0, 1, 1, 1],
         "This started in build 4.3."),
        ("The budget is five hundred fifty, wait five hundred sixty dollars.", [1, 1, 1, 1, 1, 2, 0, 1, 1, 1, 1],
         "The budget is 550, wait $560."),
        ("We need one point five, wait, no, two point five people for the event.", [1, 1, 1, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 1],
         "We need 2.5 people for the event."),
        ("This started in build twenty, twenty five.", [1, 1, 1, 1, 2, 1, 1], "This started in build 20, 25."),
        ("We need twenty five people, actually, thirty five people for the event.", [1, 1, 1, 0, 0, 0, 1, 1, 1, 1, 1, 1],
         "We need 35 people for the event."),
        // 0.9.2 kept the word taken back, or only its cue.
        ("The launch is Friday, or rather Monday.", [1, 1, 1, 1, 0, 0, 0], "The launch is Friday, or rather Monday."),
        ("Let's meet on Tuesday, scratch that, Wednesday at noon.", [1, 1, 1, 0, 1, 1, 1, 1, 1],
         "Let's meet on Tuesday, scratch that, Wednesday at noon."),
        // Hesitations still go.
        ("It was twenty, uh, five years ago.", [1, 1, 2, 0, 1, 1, 1], "It was 25 years ago."),
        ("The two of us and, well, three friends.", [1, 1, 1, 1, 2, 0, 1, 1], "The two of us and three friends."),
    ])
    func recordedModelLabelsEndInOneOfTwoWays(spoken: String, labels: [Int], expected: String) {
        #expect(Self.finalText(spoken.split(separator: " ").map(String.init), labels) == expected)
    }

    /// Ranges, names, signs and times can change meaning when the editor deletes only part of a phrase.
    private static let corrections: [(String, [Int], String)] = [
        ("We need between two hundred and ten, no, three hundred tickets.", [7],
         "We need between 200 and 10, no, 300 tickets."),
        ("We need between two hundred and ten, no, three hundred tickets.", [3, 4, 5, 6, 7],
         "We need between 200 and 10, no, 300 tickets."),
        ("Send it to New York, no, Los Angeles.", [4, 5], "Send it to New York, no, Los Angeles."),
        ("Meet me at seven, actually eight thirty.", [4], "Meet me at 8:30."),
        ("We need seven, actually eight thirty people.", [3], "We need seven, actually eight thirty people."),
        ("Add one hundred and two hundred, no, three hundred.", [6], "Add 100 and 200, no, 300."),
        ("Add one hundred and two hundred, no, three hundred.", [1, 2, 3, 4, 5, 6], "Add 100 and 200, no, 300."),
        ("The balance is minus fifty, no, sixty dollars.", [5], "The balance is minus 50, no, $60."),
        ("The balance is minus fifty, no, sixty dollars.", [3, 4, 5], "The balance is minus 50, no, $60."),
        ("The balance is minus fifty, no, minus sixty dollars.", [4, 5, 6], "The balance is minus $60."),
        ("Meet me at three, no, four, no, five.", [4, 6], "Meet me at 3, no, four, no, five."),
        ("Meet me at three, no, four, no, five.", [3, 4], "Meet me at 3, no, four, no, five."),
        ("Meet me at three, no, four. No, wait for me.", [3, 4], "Meet me at 4. No, wait for me."),
    ]

    @Test(arguments: corrections)
    func correctionsKeepCompletePhrases(spoken: String, deleted: [Int], expected: String) {
        let words = spoken.split(separator: " ").map(String.init)
        #expect(Self.finalText(words, words.indices.map { deleted.contains($0) ? 0 : 1 }) == expected)
    }

    /// Only "from" and "between" show that the first number is an amount too.
    @Test(arguments: [
        ("We cut the price of the red one to twenty dollars.", "We cut the price of the red one to $20."),
        ("Raise plan five to ten dollars.", "Raise plan five to $10."),
        ("It costs from five to ten dollars.", "It costs from $5 to $10."),
        ("Between fifty and ten dollars.", "Between $50 and $10."),
        ("It costs between two and three hundred dollars.", "It costs between two and $300."),
        ("We need between two hundred and ten tickets.", "We need between 200 and 10 tickets."),
        ("Between two hundred and ten percent.", "Between 200 and 10%."),
        ("Between two hundred and ten and three hundred people.", "Between 210 and 300 people."),
        ("Give me a thirty second break.", "Give me a 30 second break."),
        ("The twenty second of March works.", "The 22nd of March works."),
        ("There were twenty ten year olds at the party.", "There were twenty ten year olds at the party."),
        ("The twenty ten report is ready.", "The 2010 report is ready."),
        ("I lost a pound two weeks ago.", "I lost a pound two weeks ago."),
        ("The baby weighed six pound five.", "The baby weighed six pound five."),
        ("See pound forty two.", "See #42."),
    ])
    func formatterWritesOnlySpokenAmounts(spoken: String, expected: String) {
        #expect(OfflineITNFormatter.format(spoken) == expected)
    }

    /// If the span could contain a second operand, a sign or an earlier correction, keep the original words.
    @Test(arguments: [
        ("We need five and six no seven today.", [5]),
        ("Between twenty and thirty, no, forty dollars.", [3, 4]),
        ("Set the temperature to negative five no six degrees.", [4, 5, 6]),
        ("Set the temperature to positive five no six degrees.", [4, 5, 6]),
        ("Meet me at three, no, four, no, five.", [3, 4, 5, 6]),
    ])
    func ambiguousCorrectionsKeepAllOperands(_ text: String, _ deleted: [Int]) {
        let words = text.split(separator: " ").map(String.init)
        let proposed = words.indices.map { deleted.contains($0) ? KirinkiEditCore.labelDelete : KirinkiEditCore.labelKeepIdentity }
        let reviewed = SpokenCorrectionGuard.review(words: words, labels: proposed)
        #expect(KirinkiEditCore.applyLabels(words: words, labels: reviewed) == text)
    }

    @Test func anyLabelsKeepEachNumberOrReplaceIt() {
        var rng = SplitMix64(seed: 2026122201)
        let cues = ["no,", "wait, no,", "sorry,", "actually", "scratch that,", "I mean,", "make that", "or rather", "oops,"]
        for _ in 0..<250 {
            // Between two numbers: a correction, a pause that may join them ("twenty, uh, five"), ordinary words, or "and".
            enum Link { case correction, pause, words, addend }
            var numbers: [Int] = [], links: [Link] = [], text = "We need"
            for index in 0..<(1 + rng.nextInt(3)) {
                var number = 0
                repeat { number = Self.number(&rng) } while numbers.contains { abs($0) == number }
                if index > 0 {
                    // "forty and two hundred" can only be two numbers, "two hundred and forty" is one.
                    let previous = abs(numbers[index - 1]), isAddend = previous < 100 || (100..<1_000).contains(previous) && (100..<1_000).contains(number)
                    let link: Link = [.correction, .correction, .pause, isAddend ? .addend : .words][rng.nextInt(4)]
                    let joint = switch link {
                    case .correction: [",", " people,", ""][rng.nextInt(3)] + " " + cues[rng.nextInt(cues.count)]
                    case .pause: [", um,", " uh", ", you know,"][rng.nextInt(3)]
                    case .words: [" or", " to", " people and", " people, then", ","][rng.nextInt(5)]
                    case .addend: " and"
                    }
                    links.append(link)
                    text += joint
                }
                let isNegative = rng.nextInt(4) == 0
                numbers.append(isNegative ? -number : number)
                text += (isNegative ? " minus " : " ") + Self.spell(number, &rng)
            }
            let words = (text + " chairs today.").split(separator: " ").map(String.init)
            let deleteShare = 1 + rng.nextInt(9)
            let labels = words.map { _ in rng.nextInt(10) < deleteShare ? 0 : 1 + rng.nextInt(KirinkiEditCore.numLabels - 1) }
            let out = Self.finalText(words, labels)

            // Read from the end, because a correction keeps the later number.
            var written = Self.digits(in: out), index = numbers.count - 1, isIntact = true
            while index >= 0 {
                if written.last == numbers[index] {
                    written.removeLast()
                } else if index > 0, links[index - 1] == .pause, numbers[index] > 0,
                          written.last == numbers[index - 1] + numbers[index] * numbers[index - 1].signum() {
                    written.removeLast()
                    index -= 1
                } else if index == links.count || links[index] != .correction {
                    isIntact = false
                }
                index -= 1
            }
            #expect(isIntact && written.isEmpty, "\(numbers) in \"\(words.joined(separator: " "))\" \(labels) became \"\(out)\"")
        }
    }

    @Test func anyLabelsApplyACorrectionWhollyOrNotAtAll() {
        var rng = SplitMix64(seed: 2026122202)
        for cue in ["no,", "wait, no,", "sorry,", "scratch that,", "I mean,", "or rather"] {
            let words = "Send it to Ana, \(cue) Bruno before lunch.".split(separator: " ").map(String.init)
            for _ in 0..<40 {
                let labels = words.map { _ in rng.nextInt(2) == 0 ? 0 : 1 + rng.nextInt(KirinkiEditCore.numLabels - 1) }
                let out = Self.finalText(words, labels)
                let left = Set(out.lowercased().split { !$0.isLetter })
                let cueIsWhole = left.isSuperset(of: cue.lowercased().split { !$0.isLetter })
                let cueIsGone = left.isDisjoint(with: cue.lowercased().split { !$0.isLetter })
                #expect(left.contains("bruno") && (left.contains("ana") ? cueIsWhole : cueIsGone),
                        "\"\(words.joined(separator: " "))\" \(labels) became \"\(out)\"")
            }
        }
    }

    @Test func formatterKeepsNeighboringNumbersApart() {
        var rng = SplitMix64(seed: 2026122203)
        for _ in 0..<200 {
            let pair = [Self.number(&rng), Self.number(&rng)].sorted()
            guard pair[0] < pair[1] else { continue }
            let low = Self.spell(pair[0], &rng), high = Self.spell(pair[1], &rng)
            let text = [
                "We expect between \(low) and \(high) people.", "Bring \(high) or \(low) people.", "It takes \(low) to \(high) people.",
                "We saw \(low) and \(high) people.", "We sold \(high) cars and \(low) bikes.", "Between \(low) and \(high) dollars.",
                "Between \(low) and \(high) percent.",
            ][rng.nextInt(7)]
            let out = OfflineITNFormatter.format(text)
            #expect(Self.digits(in: out).sorted() == pair, "\"\(text)\" became \"\(out)\"")
        }
    }

    /// Reading the whole text around every number makes a ten-minute dictation take seconds.
    @Test func formattingCostGrowsWithLengthNotItsSquare() {
        func cost(copies: Int) -> UInt64 {
            let text = String(repeating: "We expect between two hundred and three hundred people at ten to twenty dollars. ", count: copies)
            return (0..<3).map { _ in
                let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                _ = OfflineITNFormatter.format(text)
                return clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start
            }.min() ?? 0
        }
        _ = cost(copies: 1)
        #expect(cost(copies: 60) < 8 * cost(copies: 15))
    }

    @Test func itnFastTriggerScanPreservesEdgeCases() {
        let plain = "Just ordinary English prose without digits or special tokens."
        #expect(OfflineITNFormatter.format(plain) == plain)
        #expect(OfflineITNFormatter.format("a\u{1F}b") == "ab")
        #expect(OfflineITNFormatter.format("Meet at seven thirtyam.") == "Meet at 7:30 AM.")
        #expect(OfflineITNFormatter.format("Meet at eight thirtya.m. sharp.") == "Meet at 8:30 AM. sharp.")
        #expect(OfflineITNFormatter.format("Doctor Smith checked src slash main and Q four v two point one.") == "Dr. Smith checked src/main and Q4 v2.1.")
        #expect(OfflineITNFormatter.format("Email alex at example dot com or visit docs dot swift dot org.") == "Email alex@example.com or visit docs.swift.org.")
        #expect(OfflineITNFormatter.format("Order forty two on one twenty three Main Street on March twenty first.") == "Order 42 on 123 Main Street on March 21st.")
        #expect(OfflineITNFormatter.format("one twenty Main Doctor Smith") == "120 Main Dr. Smith")
    }

    // MARK: - Spoken numbers, written independently of the parser under test

    /// Always at least 21, so the formatter writes digits.
    private static func number(_ rng: inout SplitMix64) -> Int {
        switch rng.nextInt(3) {
        case 0: 21 + rng.nextInt(79)
        case 1: (1 + rng.nextInt(9)) * 100 + rng.nextInt(2) * (1 + rng.nextInt(99))
        default: (21 + rng.nextInt(900)) * 1_000 + rng.nextInt(2) * (1 + rng.nextInt(9)) * 100
        }
    }

    private static func spell(_ n: Int, _ rng: inout SplitMix64) -> String {
        let small = ["", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen",
                     "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
        let tens = ["twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
        if n < 20 { return small[n] }
        if n < 100 { return tens[n / 10 - 2] + (n % 10 == 0 ? "" : ["-", " "][rng.nextInt(2)] + small[n % 10]) }
        let (size, name) = n < 1_000 ? (100, "hundred") : (1_000, "thousand")
        let head = "\(spell(n / size, &rng)) \(name)"
        return n % size == 0 ? head : head + ["", " and"][n % size < 100 ? rng.nextInt(2) : 0] + " " + spell(n % size, &rng)
    }

    private static func digits(in text: String) -> [Int] {
        text.replacing(",", with: "").replacing(#/[Mm]inus\s/#, with: "-").split { !$0.isNumber && $0 != "-" }.compactMap { Int($0) }
    }
}
