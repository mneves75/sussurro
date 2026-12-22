import Foundation

/// Reviews what `Kirinki-Edit-14M` wants to delete before any word is lost.
///
/// The tagger drops hesitations and restarts well. On corrections ("three, no, four people") the published weights often
/// keep what the speaker took back and delete its replacement. This guard leaves a correction two possible endings: the
/// replacement alone, or every word as spoken. Measurements are in `docs/ios-benchmarks.md`.
struct SpokenCorrectionGuard {
    /// Consecutive correction phrases, with the empty words after them: "wait, no, uh,".
    private struct Cue {
        var range: Range<Int>
        /// False for a lone "I mean", which corrects or says nothing.
        var retracts: Bool
        /// "one, two, wait, three" is a pause as often as a correction.
        var isPause: Bool
    }

    private static let retractions = [
        ["i'm", "sorry"], ["scratch", "that"], ["make", "that"], ["or", "rather"],
        ["no"], ["wait"], ["sorry"], ["oops"], ["rather"], ["actually"],
    ]
    private static let hesitations: Set = ["", "um", "uh", "er", "erm", "ah", "hmm", "uhm", "well"]
    private static let signs: Set = ["minus", "negative", "plus", "positive"]
    private static let determiners: Set = ["this", "that", "the", "which", "each", "every", "any", "some", "no", "another", "a"]

    private let words: [String]
    private let keys: [String]
    /// Words that carry nothing: "um", "well", "you know".
    private let isEmpty: [Bool]
    private var numbers: [Range<Int>] = []
    private var cues: [Cue] = []

    static func review(words: [String], labels: [Int]) -> [Int] {
        words.count == labels.count ? SpokenCorrectionGuard(words).review(labels) : labels
    }

    private init(_ words: [String]) {
        let keys = words.map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: ",.?!")).lowercased().replacingOccurrences(of: "’", with: "'")
        }
        self.words = words
        self.keys = keys
        isEmpty = keys.indices.map { i in
            Self.hesitations.contains(keys[i]) || keys[i...].starts(with: ["you", "know"]) || keys[...i].suffix(2) == ["you", "know"]
        }
        numbers = numberRanges()
        cues = correctionCues()
    }

    private func review(_ proposed: [Int]) -> [Int] {
        let delete = KirinkiEditCore.labelDelete, keep = KirinkiEditCore.labelKeepIdentity
        var labels = proposed
        var settled = IndexSet()

        // A correction between two numbers that the tagger touched: the first number and the cue go, the second stays whole.
        for cue in cues where !cue.isPause {
            guard let old = numbers.last(where: { $0.upperBound <= cue.range.lowerBound }),
                  let new = numbers.first(where: { $0.lowerBound >= cue.range.upperBound }),
                  onlyTheNumberChanges(from: old, across: cue.range, to: new), isOneClearCorrection(from: old, to: new),
                  (old.lowerBound..<new.upperBound).contains(where: { labels[$0] == delete && !isEmpty[$0] })
            else { continue }
            let start = old.lowerBound - (new.lowerBound - cue.range.upperBound)  // "at three, no, at four" keeps the first "at"
            let end = labels[new.upperBound...].firstIndex { $0 != delete } ?? labels.endIndex
            for i in start..<end where labels[i] == delete { labels[i] = keep }
            for i in old.lowerBound..<new.lowerBound { labels[i] = delete }
            settled.insert(integersIn: start..<end)
        }

        // Any other deletion must leave corrections and numbers readable, or the words come back.
        var start = 0
        while let first = labels[start...].firstIndex(of: delete) {
            let end = labels[first...].firstIndex { $0 != delete } ?? labels.endIndex
            start = end
            for span in IndexSet(first..<end).subtracting(settled).rangeView where !allows(removing: span, from: labels) {
                for i in span where !isEmpty[i] { labels[i] = keep }
                if span.lowerBound > 0 { restorePunctuation(&labels[span.lowerBound - 1]) }
            }
        }

        // Punctuation never moves inside a number, and two numbers never run together: "twenty, twenty five".
        for number in numbers {
            for i in number.dropLast() { restorePunctuation(&labels[i]) }
        }
        let kept = numbers.filter { labels[$0.lowerBound] != delete }
        for (number, next) in zip(kept, kept.dropFirst()) where !isOnePausedNumber(number, next) {
            guard labels[number.upperBound..<next.lowerBound].allSatisfy({ $0 == delete }) else { continue }
            restorePunctuation(&labels[number.upperBound - 1])
            guard !endsPhrase(number.upperBound - 1) else { continue }
            for i in (number.upperBound..<next.lowerBound).prefix(while: { isEmpty[$0] }) { labels[i] = keep }
        }
        moveSentenceCapitals(&labels)
        return labels
    }

    /// "Um, meet me" becomes "Meet me": the word that now opens the sentence takes the capital of the one that left.
    private func moveSentenceCapitals(_ labels: inout [Int]) {
        var opensSentence = true, lostCapital = false
        for i in words.indices {
            let (caseMode, punctuation) = KirinkiEditCore.decodeLabel(labels[i])
            if caseMode == .delete {
                lostCapital = lostCapital || (opensSentence && words[i].first?.isUppercase == true)
                continue
            }
            if lostCapital, opensSentence, caseMode == .asIs, words[i] == words[i].lowercased() {
                labels[i] += KirinkiEditCore.punctuationModeCount
            }
            opensSentence = Self.endsSentence(punctuation == "orig" ? words[i] : punctuation)
            lostCapital = false
        }
    }

    /// "three people, no, four people", "at three, no, at four": every word but the number is said twice.
    private func onlyTheNumberChanges(from old: Range<Int>, across cue: Range<Int>, to new: Range<Int>) -> Bool {
        let after = (old.upperBound..<cue.lowerBound).filter { !isEmpty[$0] }.map { keys[$0] }
        let before = keys[cue.upperBound..<new.lowerBound]
        return keys[new.upperBound...].starts(with: after)
            && keys[..<old.lowerBound].suffix(before.count) == before
            && isOneClause(old.lowerBound..<cue.lowerBound)
    }

    /// One number replaces one number. An addend, a sign said once or a second correction could each mean something else:
    /// "one hundred and two hundred, no, three hundred", "minus fifty, no, sixty", "three, no, four, no, five".
    private func isOneClearCorrection(from old: Range<Int>, to new: Range<Int>) -> Bool {
        let isChained = cues.contains { cue in
            cue.range.upperBound <= old.lowerBound && isOneClause(cue.range.upperBound..<old.lowerBound)
                && numbers.contains { $0.upperBound <= cue.range.lowerBound && isOneClause($0.lowerBound..<cue.range.lowerBound) }
                || new.upperBound <= cue.range.lowerBound && isOneClause(new.lowerBound..<cue.range.lowerBound)
                && numbers.contains { cue.range.upperBound <= $0.lowerBound && isOneClause(cue.range.upperBound..<$0.lowerBound) }
        }
        return !isChained && isSigned(old) == isSigned(new)
            && [old, new].allSatisfy {
                OfflineITNFormatter.isOneNumber(
                    Array(unsigned($0)), after: keys[safe: old.lowerBound - 1], before: keys[safe: $0.upperBound]
                )
            }
    }

    private func isSigned(_ number: Range<Int>) -> Bool { Self.signs.contains(keys[number.lowerBound]) }

    private func unsigned(_ number: Range<Int>) -> ArraySlice<String> { keys[number].dropFirst(isSigned(number) ? 1 : 0) }

    private func isOneClause(_ range: Range<Int>) -> Bool {
        !words[range].contains(where: Self.endsSentence)
    }

    /// "twenty, uh, five" is twenty five said slowly, "fifty, uh, two hundred" is two numbers.
    private func isOnePausedNumber(_ number: Range<Int>, _ next: Range<Int>) -> Bool {
        let pause = number.upperBound..<next.lowerBound
        guard !pause.isEmpty, pause.allSatisfy({ isEmpty[$0] }),
              let joined = value(unsigned(number) + keys[next]), let first = value(unsigned(number)) else { return false }
        return OfflineITNFormatter.isScale(keys[next.lowerBound]) || joined == first + (value(keys[next]) ?? 0)
    }

    private func value(_ number: ArraySlice<String>) -> Int? {
        OfflineITNFormatter.parseNumberWords(number.joined(separator: " "))
    }

    /// Empty words and restarts may go. A correction takes the words before its cue, never the words after it, and a number
    /// only leaves when the correction supplies another one.
    private func allows(removing span: Range<Int>, from labels: [Int]) -> Bool {
        let lost = numbers.filter { $0.overlaps(span) }
        // "two thousand people and six" must not become 2,006, nor "forty people, no, fifty chairs" "forty fifty chairs".
        if !span.allSatisfy({ isEmpty[$0] }),
           let before = numbers.last(where: { $0.upperBound <= span.lowerBound }), let after = numbers.first(where: { $0.lowerBound >= span.upperBound }),
           (before.upperBound..<after.lowerBound).allSatisfy({ labels[$0] == KirinkiEditCore.labelDelete || keys[$0] == "and" }) {
            return false
        }
        guard let cue = cues.last(where: { $0.range.lowerBound <= span.upperBound && $0.range.upperBound + 2 >= span.lowerBound }) else {
            return lost.isEmpty
        }
        let next = span.upperBound < keys.count ? keys[span.upperBound] : nil
        if let after = span.first(where: { $0 >= cue.range.upperBound && !isEmpty[$0] }), keys[after] != next {
            return false  // words after the cue would go, and they are not said again
        }
        if cue.range.upperBound <= span.lowerBound { return lost.isEmpty }
        guard let next, span.lowerBound <= cue.range.lowerBound, cue.range.upperBound <= span.upperBound else {
            return false  // half a cue, or nothing left to replace the words
        }
        if (span.lowerBound..<cue.range.lowerBound).allSatisfy({ isEmpty[$0] }) {
            // The cue alone: "John, wait, no, Mary" must not become "John Mary". A sentence may drop its opening "I mean".
            return !cue.retracts && lost.isEmpty && (span.lowerBound == 0 || Self.endsSentence(words[span.lowerBound - 1]))
        }
        if keys[span.lowerBound] != next, keys[..<span.lowerBound].suffix(4).contains(next) {
            return false  // "at the front [door, wait,] the back door" leaves half of what was taken back
        }
        guard let number = lost.first else {
            // The edit may start inside a name: "New [York, no,] Los Angeles".
            let first = span.lowerBound
            return first == 0 || endsPhrase(first - 1)
                || words[first - 1].first?.isUppercase != true || words[first].first?.isUppercase != true
        }
        return lost.count == 1 && span.lowerBound <= number.lowerBound && number.upperBound <= cue.range.lowerBound
            && numbers.first { $0.lowerBound >= span.upperBound }.map {
                $0.lowerBound - span.upperBound <= 4 && isOneClearCorrection(from: number, to: $0)
                    && $0.allSatisfy { labels[$0] != KirinkiEditCore.labelDelete }
            } == true
    }

    private static func endsSentence(_ word: String) -> Bool {
        word.last.map { ".?!".contains($0) } ?? false
    }

    /// Keeps the label's letter case and gives the word its own punctuation back.
    private func restorePunctuation(_ label: inout Int) {
        if label != KirinkiEditCore.labelDelete { label -= (label - KirinkiEditCore.labelKeepIdentity) % KirinkiEditCore.punctuationModeCount }
    }

    // MARK: - Reading the words

    private func numberRanges() -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        var start = 0
        while start < keys.count {
            // "minus fifty" is one amount, sign included.
            let first = Self.signs.contains(keys[start]) && !endsPhrase(start) && isNumber(start + 1) ? start + 1 : start
            var end = first
            while isNumber(end), end == first || !endsPhrase(end - 1) {
                end += 1
                // "point", "oh" and "and" belong to a number only between number words.
                if ["point", "oh", "and"].contains(keys[safe: end]), !endsPhrase(end - 1), !endsPhrase(end), isNumber(end + 1) { end += 1 }
            }
            if end > first { ranges.append(start..<end) }
            start = max(end, start + 1)
        }
        return ranges
    }

    private func isNumber(_ i: Int) -> Bool {
        guard let key = keys[safe: i], !key.isEmpty else { return false }
        if key == "one", i > 0, Self.determiners.contains(keys[i - 1]) {  // "that one", but not "that one hundred"
            return keys[safe: i + 1].map { $0 == "point" || OfflineITNFormatter.numberWords.contains($0) } ?? false
        }
        return key.contains(where: \.isNumber) || key.split(separator: "-").allSatisfy { OfflineITNFormatter.numberWords.contains(String($0)) }
    }

    private func endsPhrase(_ i: Int) -> Bool {
        words[i].last.map { ",.?!".contains($0) } ?? false
    }

    private func correctionCues() -> [Cue] {
        var found: [Cue] = []
        var start = 0
        while start < keys.count {
            var end = start
            var phrases: [[String]] = []
            while let phrase = cuePhrase(at: end) {
                phrases.append(phrase)
                end += phrase.count
                while end < keys.count, isEmpty[end] { end += 1 }
            }
            if !phrases.isEmpty {
                let retracting = phrases.filter { $0 != ["i", "mean"] }
                found.append(Cue(range: start..<end, retracts: !retracting.isEmpty,
                                 isPause: !retracting.isEmpty && retracting.allSatisfy { $0 == ["wait"] }))
            }
            start = max(end, start + 1)
        }
        return found
    }

    private func cuePhrase(at i: Int) -> [String]? {
        guard i < keys.count else { return nil }
        let isNoOne = keys[i] == "no" && !endsPhrase(i) && keys[safe: i + 1] == "one" && !isNumber(i + 1)
        return isNoOne ? nil : (Self.retractions + [["i", "mean"]]).first { keys[i...].starts(with: $0) }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
