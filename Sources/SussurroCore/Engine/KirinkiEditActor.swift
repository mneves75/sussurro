import CoreML
import Foundation

/// Pure-Swift BERT/Electra uncased WordPiece tokenizer matching HuggingFace `ElectraTokenizerFast`
/// for `Kirinki-Edit-14M` (Apache 2.0).
public struct WordPieceTokenizer: Sendable {
    public static let padID: Int32 = 0
    public static let unkID: Int32 = 100
    public static let clsID: Int32 = 101
    public static let sepID: Int32 = 102

    private let vocab: [String: Int32]

    public init(vocabURL: URL) throws {
        let text = try String(contentsOf: vocabURL, encoding: .utf8)
        self.init(lines: text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init))
    }

    public init(lines: [String]) {
        var table: [String: Int32] = [:]
        table.reserveCapacity(lines.count)
        for (idx, line) in lines.enumerated() {
            let trimmed = line.hasSuffix("\r") ? String(line.dropLast()) : line
            table[trimmed] = Int32(idx)
        }
        self.vocab = table
    }

    public func encodeWords(_ words: [String], seqLen: Int = 192) -> (inputIDs: [Int32], attentionMask: [Int32], wordFirstPos: [Int]) {
        guard seqLen >= 2 else {
            return ([], [], [Int](repeating: -1, count: words.count))
        }
        let maxSubwords = seqLen - 2
        var subwords: [Int32] = []
        subwords.reserveCapacity(min(maxSubwords, words.count * 2))
        var wordFirstPos = [Int](repeating: -1, count: words.count)
        var stop = false

        for (wid, rawWord) in words.enumerated() {
            for basic in Self.basicTokenize(rawWord) {
                for pid in tokenizeSubtoken(basic) {
                    if subwords.count >= maxSubwords {
                        stop = true
                        break
                    }
                    let pos = 1 + subwords.count
                    if wordFirstPos[wid] == -1 {
                        wordFirstPos[wid] = pos
                    }
                    subwords.append(pid)
                }
                if stop { break }
            }
            if stop { break }
        }

        var inputIDs = [Int32](repeating: Self.padID, count: seqLen)
        var attentionMask = [Int32](repeating: 0, count: seqLen)
        inputIDs[0] = Self.clsID
        attentionMask[0] = 1
        for i in subwords.indices {
            inputIDs[i + 1] = subwords[i]
            attentionMask[i + 1] = 1
        }
        let sepPos = min(seqLen - 1, 1 + subwords.count)
        inputIDs[sepPos] = Self.sepID
        attentionMask[sepPos] = 1
        return (inputIDs, attentionMask, wordFirstPos)
    }

    private func tokenizeSubtoken(_ token: String) -> [Int32] {
        guard !token.isEmpty else { return [] }
        let scalars = Array(token.unicodeScalars)
        guard scalars.count <= 100 else { return [Self.unkID] }
        var out: [Int32] = []
        var start = 0
        let n = scalars.count
        while start < n {
            var end = n
            var matched: Int32?
            while start < end {
                var sub = ""
                sub.unicodeScalars.append(contentsOf: scalars[start..<end])
                let candidate = start > 0 ? "##\(sub)" : sub
                if let id = vocab[candidate] {
                    matched = id
                    break
                }
                end -= 1
            }
            guard let id = matched else { return [Self.unkID] }
            out.append(id)
            start = end
        }
        return out
    }

    private static func basicTokenize(_ word: String) -> [String] {
        let lower = word.lowercased().decomposedStringWithCanonicalMapping
        var tokens: [String] = []
        var buf = ""
        for scalar in lower.unicodeScalars {
            let props = scalar.properties
            if props.generalCategory == .nonspacingMark { continue }
            let cp = scalar.value
            if cp == 0 || cp == 0xFFFD || isControl(props.generalCategory) || props.isWhitespace {
                if !buf.isEmpty { tokens.append(buf); buf.removeAll(keepingCapacity: true) }
                continue
            }
            if isBertPunct(scalar, category: props.generalCategory) {
                if !buf.isEmpty { tokens.append(buf); buf.removeAll(keepingCapacity: true) }
                tokens.append(String(scalar))
            } else {
                buf.unicodeScalars.append(scalar)
            }
        }
        if !buf.isEmpty { tokens.append(buf) }
        return tokens
    }

    private static func isControl(_ cat: Unicode.GeneralCategory) -> Bool {
        cat == .control || cat == .format || cat == .privateUse || cat == .surrogate || cat == .unassigned
    }

    private static func isBertPunct(_ scalar: Unicode.Scalar, category: Unicode.GeneralCategory) -> Bool {
        let cp = scalar.value
        if (33...47).contains(cp) || (58...64).contains(cp) || (91...96).contains(cp) || (123...126).contains(cp) {
            return true
        }
        switch category {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
             .initialPunctuation, .finalPunctuation, .otherPunctuation:
            return true
        default:
            return false
        }
    }
}

/// Pure, unit-testable label decoding, chunking, thresholding, and zero-hallucination
/// retention rules for `Kirinki-Edit-14M` (Apache 2.0).
public enum KirinkiEditCore: Sendable {
    public static let numLabels = 16
    public static let labelDelete = 0
    public static let labelKeepIdentity = 1
    public static let defaultDeleteThreshold: Double = 0.65

    public enum CaseMode: Equatable, Sendable {
        case delete, asIs, cap, lower
    }

    private static let caseModes: [CaseMode] = [.asIs, .cap, .lower]
    private static let punctModes: [String] = ["orig", "", ",", ".", "?"]
    /// Labels run through every punctuation mode for "as is", then "capital", then "lower case".
    static let punctuationModeCount = punctModes.count
    private static let repairCuePrefix: [String] = [
        "sorry", "actually", "wait", "no", "well", "rather", "oops",
    ]
    private static let repairTwoWordPrefix: Set<String> = ["i mean", "make that", "scratch that", "never mind"]

    public static func decodeLabel(_ label: Int) -> (CaseMode, String) {
        guard label > labelDelete, label < numLabels else { return (.delete, "") }
        let idx = label - 1
        return (caseModes[idx / punctuationModeCount], punctModes[idx % punctuationModeCount])
    }

    /// Every surviving word stem is strictly derived from the corresponding input word (zero hallucination).
    public static func applyLabels(words: [String], labels: [Int]) -> String {
        var out: [String] = []
        out.reserveCapacity(words.count)
        for (word, label) in zip(words, labels) {
            let (caseMode, punctMode) = decodeLabel(label)
            if caseMode == .delete { continue }
            let core: String
            let origPunct: String
            if let last = word.last, ",.?!".contains(last) {
                core = String(word.dropLast())
                origPunct = String(last)
            } else {
                core = word
                origPunct = ""
            }
            guard !core.isEmpty else { continue }
            let newCore: String
            switch caseMode {
            case .delete:
                continue
            case .cap:
                newCore = core.prefix(1).uppercased() + core.dropFirst()
            case .lower:
                let isPronounI = core == "I" || core.hasPrefix("I'")
                let isAcronym = core.count >= 2 && core == core.uppercased() && core.contains(where: \.isLetter)
                if isPronounI || isAcronym {
                    newCore = core
                } else {
                    newCore = core.prefix(1).lowercased() + core.dropFirst()
                }
            case .asIs:
                newCore = core
            }
            let newPunct = punctMode == "orig" ? origPunct : punctMode
            out.append(newCore + newPunct)
        }
        return out.joined(separator: " ")
    }

    public static func selectLabels(
        logits: [[Double]],
        wordFirstPos: [Int],
        seqLen: Int,
        deleteThreshold: Double
    ) -> [Int] {
        var preds: [Int] = []
        preds.reserveCapacity(wordFirstPos.count)
        for pos in wordFirstPos {
            guard pos >= 0, pos < seqLen, pos < logits.count, logits[pos].count == numLabels else {
                preds.append(labelKeepIdentity)
                continue
            }
            let row = logits[pos]
            var maxVal = -Double.infinity
            for v in row where v > maxVal { maxVal = v }
            var expVals = [Double](repeating: 0, count: numLabels)
            var sum = 0.0
            for i in 0..<numLabels {
                let e = exp(row[i] - maxVal)
                expVals[i] = e
                sum += e
            }
            guard sum > 0, sum.isFinite else {
                preds.append(labelKeepIdentity)
                continue
            }
            var bestIdx = 0
            var bestProb = -1.0
            for i in 0..<numLabels {
                let p = expVals[i] / sum
                if p > bestProb { bestProb = p; bestIdx = i }
            }
            if bestIdx == labelDelete && (expVals[0] / sum) < deleteThreshold {
                var bestKeep = 1
                var bestKeepProb = -1.0
                for i in 1..<numLabels {
                    let p = expVals[i] / sum
                    if p > bestKeepProb { bestKeepProb = p; bestKeep = i }
                }
                bestIdx = bestKeep
            }
            preds.append(bestIdx)
        }
        return preds
    }

    public static func chunkWords(_ words: [String], maxChunkWords: Int = 110) -> [[String]] {
        guard words.count > maxChunkWords else { return [words] }
        var sentences: [[String]] = []
        var cur: [String] = []
        for w in words {
            cur.append(w)
            if let last = w.last, ".?!".contains(last) {
                sentences.append(cur)
                cur.removeAll(keepingCapacity: true)
            }
        }
        if !cur.isEmpty { sentences.append(cur) }

        var merged: [[String]] = []
        for s in sentences {
            let head = s.prefix(2).joined(separator: " ")
                .trimmingCharacters(in: CharacterSet(charactersIn: ",.?!"))
                .lowercased()
            let firstWord = head.split(separator: " ").first.map(String.init) ?? ""
            let isRepair = repairCuePrefix.contains(firstWord) || repairTwoWordPrefix.contains(head)
            if !merged.isEmpty && isRepair && (merged[merged.count - 1].count + s.count <= maxChunkWords + 25) {
                merged[merged.count - 1].append(contentsOf: s)
            } else {
                merged.append(s)
            }
        }

        var chunks: [[String]] = []
        var buf: [String] = []
        for s in merged {
            if !buf.isEmpty && buf.count + s.count > maxChunkWords {
                chunks.append(buf)
                buf = s
            } else {
                buf.append(contentsOf: s)
            }
        }
        if !buf.isEmpty { chunks.append(buf) }

        var finalChunks: [[String]] = []
        for ch in chunks {
            if ch.count <= maxChunkWords + 25 {
                finalChunks.append(ch)
            } else {
                var i = 0
                while i < ch.count {
                    finalChunks.append(Array(ch[i..<min(ch.count, i + maxChunkWords)]))
                    i += maxChunkWords
                }
            }
        }
        return finalChunks
    }

    public static func acceptsCleanup(cleaned: String, raw: String, minRetainedShare: Double = 0.50) -> Bool {
        let rawCount = raw.unicodeScalars.reduce(into: 0) { acc, s in
            if s.properties.isAlphabetic || CharacterSet.decimalDigits.contains(s) { acc += 1 }
        }
        guard rawCount >= 60 else { return true }
        let cleanedCount = cleaned.unicodeScalars.reduce(into: 0) { acc, s in
            if s.properties.isAlphabetic || CharacterSet.decimalDigits.contains(s) { acc += 1 }
        }
        return Double(cleanedCount) >= Double(rawCount) * minRetainedShare
    }
}

/// Core ML actor running `KirinkiEdit.mlmodelc` (16-class word-edit tagger, ~6.8 MB, ~1.1 ms ANE)
/// plus optional deterministic `OfflineITNFormatter`.
public actor KirinkiEditActor {
    private struct EditConfig: Decodable {
        let seq_len: Int?
        let default_delete_threshold: Double?
    }

    private let modelURL: URL
    private let vocabURL: URL
    private let configURL: URL?
    private var model: MLModel?
    private var tokenizer: WordPieceTokenizer?
    private var seqLen: Int = 192
    private var deleteThreshold: Double = KirinkiEditCore.defaultDeleteThreshold
    private var activeComputeUnits: MLComputeUnits?

    public init(modelURL: URL, vocabURL: URL, configURL: URL? = nil) {
        self.modelURL = modelURL
        self.vocabURL = vocabURL
        self.configURL = configURL
    }

    public func unload() {
        model = nil
        tokenizer = nil
        activeComputeUnits = nil
    }

    public func edit(
        _ text: String,
        applyITN: Bool = true,
        deleteThreshold overrideThreshold: Double? = nil,
        computeUnits: MLComputeUnits = .cpuAndNeuralEngine
    ) throws -> (text: String, editMs: Double) {
        let stripped = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !stripped.isEmpty else { return (text, 0) }
        let words = stripped.split(whereSeparator: \.isWhitespace).map(String.init)
        if words.count <= 1 {
            return (applyITN ? OfflineITNFormatter.format(stripped) : stripped, 0)
        }

        try ensureLoaded(computeUnits: computeUnits)
        guard let model, let tokenizer else {
            return (applyITN ? OfflineITNFormatter.format(stripped) : stripped, 0)
        }

        let tau = overrideThreshold ?? deleteThreshold
        let chunks = words.count > 115 ? KirinkiEditCore.chunkWords(words, maxChunkWords: 110) : [words]
        var parts: [String] = []
        var totalMs = 0.0
        let clock = ContinuousClock()

        guard seqLen >= 2, seqLen <= 512 else {
            throw KirinkiCoreMLError.invalidModelOutput("unsupported edit seq_len \(seqLen)")
        }
        let inputIDsArray = try MLMultiArray(shape: [1, NSNumber(value: seqLen)], dataType: .int32)
        let attnMaskArray = try MLMultiArray(shape: [1, NSNumber(value: seqLen)], dataType: .int32)

        for ch in chunks {
            let (ids, mask, firstPos) = tokenizer.encodeWords(ch, seqLen: seqLen)
            writeInt32(ids, into: inputIDsArray)
            writeInt32(mask, into: attnMaskArray)

            let provider = try MLDictionaryFeatureProvider(dictionary: [
                "input_ids": MLFeatureValue(multiArray: inputIDsArray),
                "attention_mask": MLFeatureValue(multiArray: attnMaskArray),
            ])
            let t0 = clock.now
            let out = try model.prediction(from: provider)
            let dt = clock.now - t0
            totalMs += Double(dt.components.seconds) * 1000.0 + Double(dt.components.attoseconds) / 1e15

            guard let logitsArray = out.featureValue(for: "logits")?.multiArrayValue else {
                parts.append(ch.joined(separator: " "))
                continue
            }
            let logits = Self.readLogitsRows(logitsArray, positions: firstPos)
            let preds = KirinkiEditCore.selectLabels(
                logits: logits,
                wordFirstPos: firstPos,
                seqLen: seqLen,
                deleteThreshold: tau
            )
            let part = KirinkiEditCore.applyLabels(words: ch, labels: SpokenCorrectionGuard.review(words: ch, labels: preds))
            if !part.isEmpty {
                parts.append(part)
            }
        }

        var edited = parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if edited.isEmpty || !KirinkiEditCore.acceptsCleanup(cleaned: edited, raw: stripped) {
            edited = stripped
        }
        if applyITN {
            edited = OfflineITNFormatter.format(edited)
        }
        return (edited, totalMs)
    }

    private func ensureLoaded(computeUnits: MLComputeUnits) throws {
        if model != nil, activeComputeUnits == computeUnits { return }
        var configuredSeqLen: Int?
        var configuredThreshold: Double?
        if let configURL, let data = try? Data(contentsOf: configURL),
           let cfg = try? JSONDecoder().decode(EditConfig.self, from: data) {
            configuredSeqLen = cfg.seq_len
            configuredThreshold = cfg.default_delete_threshold
        }
        let config = MLModelConfiguration()
        config.computeUnits = computeUnits
        let loadedModel = try MLModel(contentsOf: modelURL, configuration: config)
        let inputShape = loadedModel.modelDescription.inputDescriptionsByName["input_ids"]?.multiArrayConstraint?.shape
        let fixedModelSeqLen = (inputShape?.count ?? 0) >= 2 ? inputShape?[1].intValue : nil
        let resolvedSeqLen = configuredSeqLen ?? fixedModelSeqLen ?? 192
        guard (2...512).contains(resolvedSeqLen) else {
            throw KirinkiCoreMLError.invalidModelOutput("unsupported edit seq_len \(resolvedSeqLen)")
        }
        if let fixedModelSeqLen, fixedModelSeqLen > 0, resolvedSeqLen != fixedModelSeqLen {
            throw KirinkiCoreMLError.invalidModelOutput("edit seq_len \(resolvedSeqLen) does not match model shape \(fixedModelSeqLen)")
        }
        tokenizer = try WordPieceTokenizer(vocabURL: vocabURL)
        seqLen = resolvedSeqLen
        deleteThreshold = configuredThreshold ?? KirinkiEditCore.defaultDeleteThreshold
        model = loadedModel
        activeComputeUnits = computeUnits
    }

    private func writeInt32(_ values: [Int32], into array: MLMultiArray) {
        let s1 = array.strides.count > 1 ? array.strides[1].intValue : 1
        if array.dataType == .int32 && s1 == 1 {
            let ptr = array.dataPointer.assumingMemoryBound(to: Int32.self)
            for i in 0..<min(values.count, seqLen) { ptr[i] = values[i] }
        } else {
            for i in 0..<min(values.count, seqLen) {
                array[[0, NSNumber(value: i)]] = NSNumber(value: values[i])
            }
        }
    }

    /// Reads only the rows referenced by `positions`, honoring non-contiguous strides and Float16/Float32/Double storage.
    private static func readLogitsRows(_ array: MLMultiArray, positions: [Int]) -> [[Double]] {
        guard array.shape.count == 3 else { return [] }
        let seqCount = array.shape[1].intValue
        let classes = array.shape[2].intValue
        let s1 = array.strides[1].intValue
        let s2 = array.strides[2].intValue
        var rows = [[Double]](repeating: [], count: seqCount)

        for pos in positions where pos >= 0 && pos < seqCount && rows[pos].isEmpty {
            var row = [Double](repeating: 0, count: classes)
            let base = pos * s1
            switch array.dataType {
            case .float16:
                let ptr = array.dataPointer.assumingMemoryBound(to: Float16.self)
                for c in 0..<classes { row[c] = Double(ptr[base + c * s2]) }
            case .float32:
                let ptr = array.dataPointer.assumingMemoryBound(to: Float.self)
                for c in 0..<classes { row[c] = Double(ptr[base + c * s2]) }
            case .double:
                let ptr = array.dataPointer.assumingMemoryBound(to: Double.self)
                for c in 0..<classes { row[c] = ptr[base + c * s2] }
            default:
                for c in 0..<classes {
                    row[c] = array[[0, NSNumber(value: pos), NSNumber(value: c)]].doubleValue
                }
            }
            rows[pos] = row
        }
        return rows
    }
}
