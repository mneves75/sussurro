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

    /// If the span could contain a second operand, a sign or an earlier correction, keep the original words.
    @Test(arguments: [
        ("Add one hundred and two hundred, no, three hundred.", [6]),
        ("We need five and six no seven today.", [5]),
        ("Between twenty and thirty, no, forty dollars.", [3, 4]),
        ("The balance is minus fifty, no, sixty dollars.", [5]),
        ("Set the temperature to negative five no six degrees.", [4, 5, 6]),
        ("Meet me at three, no, four, no, five.", [4, 6]),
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
            // Between two numbers: a correction, a pause that may join them ("twenty, uh, five"), or ordinary words.
            enum Link { case correction, pause, words }
            var numbers: [Int] = [], links: [Link] = [], text = "We need"
            for index in 0..<(1 + rng.nextInt(3)) {
                if index > 0 {
                    let link: Link = [.correction, .correction, .pause, .words][rng.nextInt(4)]
                    let joint = switch link {
                    case .correction: [",", " people,", ""][rng.nextInt(3)] + " " + cues[rng.nextInt(cues.count)]
                    case .pause: [", um,", " uh", ", you know,"][rng.nextInt(3)]
                    case .words: [" or", " to", " people and", " people, then", ","][rng.nextInt(5)]
                    }
                    links.append(link)
                    text += joint
                }
                var number = 0
                repeat { number = Self.number(&rng) } while numbers.contains(number)
                numbers.append(number)
                text += " " + Self.spell(number, &rng)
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
                } else if index > 0, links[index - 1] == .pause, written.last == numbers[index - 1] + numbers[index] {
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
        text.replacing(",", with: "").split { !$0.isNumber }.compactMap { Int($0) }
    }
}
