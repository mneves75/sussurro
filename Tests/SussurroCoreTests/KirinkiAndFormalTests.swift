import Foundation
import Synchronization
@testable import SussurroCore
import Testing

struct KirinkiAndFormalTests {
    // MARK: - 1. KeyboardCaptureOwnership (TLA+ + negative control)

    @Test func keyboardCaptureOwnershipInvariantsAndTraceConform() throws {
        var machine = KeyboardCaptureOwnership(recordTrace: true)
        #expect(machine.holdsAllInvariants)

        var rng = SplitMix64(seed: 2026121901)
        for _ in 0..<250 {
            let id = 1 + rng.nextInt(2)
            switch rng.nextInt(7) {
            case 0: machine.acquireIdle(by: id, recordTrace: true)
            case 1: machine.beginCapture(by: id, recordTrace: true)
            case 2: machine.endCapture(by: id, recordTrace: true)
            case 3: machine.park(by: id, recordTrace: true)
            case 4: machine.evictForMemoryWarning(by: id, recordTrace: true)
            case 5: machine.ownerDidDeinit(id, recordTrace: true)
            default: machine.dropTerminated(by: rng.nextInt(3) == 0 ? nil : id, recordTrace: true)
            }
            #expect(machine.holdsAllInvariants)
        }
        try checkTraceConformance(machine.trace, specName: "KeyboardCaptureOwnership")
    }

    @Test func keyboardCaptureOwnershipNegativeCounterexampleRejected() throws {
        struct BadStep: Encodable {
            let action: String?
            let state: KeyboardCaptureOwnership.TraceObservation
        }
        let badTrace = [
            BadStep(action: nil, state: .init(owner: 0, isCapturing: false)),
            BadStep(action: "BeginCapture", state: .init(owner: 0, isCapturing: true)),
        ]
        try checkTraceRejected(badTrace, specName: "KeyboardCaptureOwnership")
    }

    // MARK: - 2. EngineRoutingMachine (TLA+ + negative control)

    @Test func engineRoutingMachineInvariantsAndTraceConform() throws {
        var machine = EngineRoutingMachine(recordTrace: true)
        #expect(machine.holdsAllInvariants)

        var rng = SplitMix64(seed: 2026121902)
        let variants: [EngineRoutingMachine.Variant] = [.cohereMetal, .cohereCoreML, .kirinki]
        for _ in 0..<300 {
            switch rng.nextInt(11) {
            case 0: machine.apply(.switchVariant(variants[rng.nextInt(variants.count)]), recordTrace: true)
            case 1: machine.apply(.beginConfigure(variants[rng.nextInt(variants.count)]), recordTrace: true)
            case 2: machine.apply(.commitConfigure(gen: machine.pendingConfigGen), recordTrace: true)
            case 3: machine.apply(.dropStaleConfigure(gen: machine.pendingConfigGen), recordTrace: true)
            case 4: machine.apply(.setKirinkiInstalled(rng.nextInt(2) == 0), recordTrace: true)
            case 5: machine.apply(.setPreferKirinkiForEN(rng.nextInt(2) == 0), recordTrace: true)
            case 6: machine.apply(.beginInfer(lang: rng.nextInt(2) == 0 ? .en : .other), recordTrace: true)
            case 7: machine.apply(.endInfer, recordTrace: true)
            case 8: machine.apply(.beginRemoval(rng.nextInt(2) == 0 ? .coreML : .kirinki), recordTrace: true)
            case 9: machine.apply(.endRemoval, recordTrace: true)
            default: machine.apply(.unloadAll, recordTrace: true)
            }
            #expect(machine.holdsAllInvariants)
            // Hard rule: non-English languages NEVER resolve to Kirinki.
            #expect(machine.resolvedBackend(for: SupportedLanguage.pt) != .kirinki)
            #expect(machine.resolvedBackend(for: SupportedLanguage.es) != .kirinki)
            #expect(machine.resolvedBackend(for: SupportedLanguage.auto) != .kirinki)
        }
        try checkTraceConformance(machine.trace, specName: "EngineRouting")
    }

    @Test func engineRoutingNegativeCounterexampleRejected() throws {
        struct BadStep: Encodable {
            let action: String?
            let state: EngineRoutingMachine.TraceObservation
        }
        let badTrace = [
            BadStep(action: nil, state: .init(
                activeVariant: "cohereMetal", loadedBackend: "none", inferBackend: "none",
                inferLang: "none", removing: "none", kirinkiInstalled: false,
                preferKirinkiForEN: true, switchGen: 0, pendingConfigGen: 0
            )),
            BadStep(action: "BeginInfer", state: .init(
                activeVariant: "kirinki", loadedBackend: "kirinki", inferBackend: "kirinki",
                inferLang: "other", removing: "none", kirinkiInstalled: true,
                preferKirinkiForEN: true, switchGen: 0, pendingConfigGen: 0
            )),
        ]
        try checkTraceRejected(badTrace, specName: "EngineRouting")
    }

    // MARK: - 3. ModelInstallLifecycleMachine (TLA+ + negative control)

    @Test func modelInstallLifecycleInvariantsAndTraceConform() throws {
        var machine = ModelInstallLifecycleMachine(recordTrace: true)
        #expect(machine.holdsAllInvariants)

        var rng = SplitMix64(seed: 2026121903)
        for _ in 0..<250 {
            let op = 1 + rng.nextInt(2)
            switch rng.nextInt(11) {
            case 0: machine.apply(.beginDownload(op: op), recordTrace: true)
            case 1: machine.apply(.beginLocalVerify(op: op), recordTrace: true)
            case 2: machine.apply(.startVerify, recordTrace: true)
            case 3: machine.apply(.markVerifiedAndUnpack, recordTrace: true)
            case 4: machine.apply(.startCompile, recordTrace: true)
            case 5: machine.apply(.startPublish, recordTrace: true)
            case 6: machine.apply(.writeMarker, recordTrace: true)
            case 7: machine.apply(.beginRemoval(op: op), recordTrace: true)
            case 8: machine.apply(.finish, recordTrace: true)
            case 9: machine.apply(.setOverrideReadOnly(rng.nextInt(2) == 0), recordTrace: true)
            default: machine.apply(.setDictationActive(rng.nextInt(2) == 0), recordTrace: true)
            }
            #expect(machine.holdsAllInvariants)
        }
        try checkTraceConformance(machine.trace, specName: "ModelInstallLifecycle")
    }

    @Test func modelInstallLifecycleNegativeCounterexampleRejected() throws {
        struct BadStep: Encodable {
            let action: String?
            let state: ModelInstallLifecycleMachine.TraceObservation
        }
        let badTrace = [
            BadStep(action: nil, state: .init(
                phase: "idle", activeOp: 0, overrideReadOnly: true,
                dictationActive: false, verified: false, markerWritten: false
            )),
            BadStep(action: "BeginDownload", state: .init(
                phase: "downloading", activeOp: 1, overrideReadOnly: true,
                dictationActive: false, verified: false, markerWritten: false
            )),
        ]
        try checkTraceRejected(badTrace, specName: "ModelInstallLifecycle")
    }

    // MARK: - 4. Kirinki-110M Language Guard, Memory Budget & Edit-14M Properties

    @Test func kirinkiActorRejectsAllNonEnglishLanguages() async throws {
        let missingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-kirinki-missing-\(UUID().uuidString)", isDirectory: true)
        let actor = KirinkiCoreMLActor(modelDirectoryURL: missingDir, requireMarker: true)
        for lang in SupportedLanguage.allCases where lang != .en {
            await #expect(throws: KirinkiCoreMLError.unsupportedLanguage(lang)) {
                try await actor.transcribe(
                    samples: [0.1, 0.2, 0.1],
                    language: lang,
                    mode: .clean,
                    timestamps: false,
                    quantization: .int4,
                    encoder: .neuralEngine
                )
            }
        }
        #expect(KeyboardMemoryBudget.allowsKirinkiTranscription(headroomBytes: 20 * 1_048_576, memoryWarned: false, memoryWarnedAgo: nil, audioSeconds: 10))
        #expect(!KeyboardMemoryBudget.allowsKirinkiTranscription(headroomBytes: 12 * 1_048_576, memoryWarned: false, memoryWarnedAgo: nil, audioSeconds: 10))
        #expect(!KeyboardMemoryBudget.allowsKirinkiTranscription(headroomBytes: 50 * 1_048_576, memoryWarned: true, memoryWarnedAgo: nil, audioSeconds: 10))
        #expect(!KeyboardMemoryBudget.allowsKirinkiTranscription(headroomBytes: 50 * 1_048_576, memoryWarned: false, memoryWarnedAgo: 30, audioSeconds: 10))
        #expect(!KeyboardMemoryBudget.allowsKirinkiTranscription(headroomBytes: 50 * 1_048_576, memoryWarned: false, memoryWarnedAgo: nil, audioSeconds: 61))
    }

    @Test func kirinkiEditCoreNonHallucinationRetentionAndThresholdMonotonicity() {
        var rng = SplitMix64(seed: 2026121904)
        let pool = ["Um", "hello,", "world.", "build", "API", "I", "I'm", "actually", "sorry", "four", "three?", "meet", "team"]
        for _ in 0..<200 {
            let wordCount = 1 + rng.nextInt(20)
            let words = (0..<wordCount).map { _ in pool[rng.nextInt(pool.count)] }
            let inputStems = Set(words.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ",.?!")).lowercased() })
            let positions = Array(1...wordCount)
            var logits = [[Double]](repeating: [Double](repeating: 0, count: KirinkiEditCore.numLabels), count: wordCount + 2)
            for p in positions {
                for c in 0..<KirinkiEditCore.numLabels {
                    logits[p][c] = Double(rng.nextInt(1000)) / 100.0 - 5.0
                }
            }
            let labelsLow = KirinkiEditCore.selectLabels(logits: logits, wordFirstPos: positions, seqLen: wordCount + 2, deleteThreshold: 0.25)
            let labelsHigh = KirinkiEditCore.selectLabels(logits: logits, wordFirstPos: positions, seqLen: wordCount + 2, deleteThreshold: 0.90)
            // Monotonicity: raising deleteThreshold never deletes more words.
            let delLow = labelsLow.filter { $0 == KirinkiEditCore.labelDelete }.count
            let delHigh = labelsHigh.filter { $0 == KirinkiEditCore.labelDelete }.count
            #expect(delHigh <= delLow)

            let out = KirinkiEditCore.applyLabels(words: words, labels: labelsLow)
            let outStems = out.split(separator: " ").map {
                String($0).trimmingCharacters(in: CharacterSet(charactersIn: ",.?!")).lowercased()
            }
            // Zero hallucination: every surviving word stem came strictly from the input words.
            #expect(outStems.allSatisfy { inputStems.contains($0) })
        }
        // Retention guard protects long transcripts from runaway deletion.
        let longRaw = String(repeating: "important transcript content ", count: 5)
        #expect(!KirinkiEditCore.acceptsCleanup(cleaned: "important", raw: longRaw))
        #expect(KirinkiEditCore.acceptsCleanup(cleaned: longRaw, raw: longRaw))
        #expect(KirinkiEditCore.acceptsCleanup(cleaned: "", raw: "short"))
    }

    @Test func wordPieceTokenizerHandlesAccentsPunctuationAndSpecialTokens() {
        let tok = WordPieceTokenizer(lines: ["[PAD]", "[UNK]", "[CLS]", "[SEP]", "hello", ",", "cafe", "##s", "un", "##known"])
        let (ids, mask, firstPos) = tok.encodeWords(["Hello,", "cafés"], seqLen: 10)
        #expect(ids[0] == WordPieceTokenizer.clsID)
        #expect(ids[1] == 4) // hello
        #expect(ids[2] == 5) // ,
        #expect(ids[3] == 6) // cafe (accent stripped via NFD)
        #expect(ids[4] == 7) // ##s
        #expect(ids[5] == WordPieceTokenizer.sepID)
        #expect(mask.prefix(6).allSatisfy { $0 == 1 })
        #expect(mask.dropFirst(6).allSatisfy { $0 == 0 })
        #expect(firstPos == [1, 3])
    }

    // MARK: - 5. OfflineITNFormatter Exact Outputs, Non-Corruption & Idempotency

    @Test func offlineITNFormatterFormatsDictationAndIsIdempotent() {
        let cases: [(String, String)] = [
            ("This started in build four point three.", "This started in build 4.3."),
            ("Q four budget review.", "Q4 budget review."),
            ("Marketing is at sixty two percent.", "Marketing is at 62%."),
            ("Deploy v four point two now.", "Deploy v4.2 now."),
            ("Total is fourteen thousand two hundred dollars.", "Total is $14,200."),
            ("That costs twelve dollars and fifty cents.", "That costs $12.50."),
            ("Meet me at eight thirty.", "Meet me at 8:30."),
            ("Call at seven fifteen pm.", "Call at 7:15 PM."),
            ("Save under budget slash twenty twenty six.", "Save under budget/2026."),
            ("Deadline is november twenty second.", "Deadline is november 22nd."),
            ("Email john at example dot com.", "Email john@example.com."),
            ("Look at that one or two times.", "Look at that one or two times."),
            ("Please check one of the items.", "Please check one of the items."),
            // Two numbers stay two numbers.
            ("between two hundred and three hundred people", "between 200 and 300 people"),
            ("between one thousand and two thousand dollars", "between $1,000 and $2,000"),
            ("We need between two hundred and ten tickets.", "We need between 200 and 10 tickets."),
            ("Between five hundred and ten dollars.", "Between $500 and $10."),
            ("We cut the price of the red one to twenty dollars.", "We cut the price of the red one to $20."),
            ("I reduced the price of each one to ten dollars.", "I reduced the price of each one to $10."),
            ("It went from one to ten dollars.", "It went from $1 to $10."),
            ("It went from five to ten dollars.", "It went from $5 to $10."),
            ("Between twenty and thirty percent.", "Between 20 and 30%."),
            ("Between three point five and four point five percent.", "Between 3.5 and 4.5%."),
            ("One hundred thousand and two hundred thousand.", "100,000 and 200,000."),
            ("nineteen eighty four and twenty twenty five", "1984 and 2025"),
            ("five hundred to six hundred milliseconds", "500 to 600 milliseconds"),
            // One number stays one number.
            ("Step one hundred and two.", "Step 102."),
            ("room two oh one", "room 201"),
            ("v two point one point three", "v2.1.3"),
            // Quantities and ordinary words are not numbers.
            ("We spent a few thousand dollars.", "We spent a few thousand dollars."),
            ("Half a million and three quarters.", "Half a million and three quarters."),
            ("You may first want to check.", "You may first want to check."),
            ("Ten four, good buddy.", "Ten four, good buddy."),
        ]
        for (input, expected) in cases {
            let formatted = OfflineITNFormatter.format(input)
            #expect(formatted == expected, "Input '\(input)' -> '\(formatted)', expected '\(expected)'")
            // Idempotency invariant
            #expect(OfflineITNFormatter.format(formatted) == formatted, "Non-idempotent on '\(formatted)'")
        }
    }

    // MARK: - 6. CompanionBinaryResponseCodec (SRBR) Round-Trip, Fuzz & Wire Savings

    @Test func companionBinaryResponseCodecRoundTripsAndRejectsCorruption() throws {
        let words = (0..<200).map {
            TimedWord(text: "palavra\($0 % 25)", start: Double($0) * 0.25, end: Double($0) * 0.25 + 0.2)
        }
        let resp = CompanionTranscribeResponse(
            result: TranscriptionResult(
                text: words.map(\.text).joined(separator: " "),
                words: words,
                timing: TimingMetrics(audioSeconds: 50, melMs: 2, encoderMs: 12, decoderMs: 8, alignMs: 2, totalMs: 24, tokenCount: 220),
                alignmentError: nil
            ),
            serverName: "Sussurro Mac"
        )
        let encoded = CompanionBinaryResponseCodec.encode(resp)
        let decoded = try #require(CompanionBinaryResponseCodec.decode(encoded))
        #expect(decoded.serverName == resp.serverName)
        #expect(decoded.result.text == resp.result.text)
        #expect(decoded.result.alignmentError == nil)
        #expect(decoded.result.timing == resp.result.timing)
        #expect(decoded.result.words.count == resp.result.words.count)
        for (a, b) in zip(decoded.result.words, resp.result.words) {
            #expect(a.text == b.text)
            #expect(abs(a.start - b.start) < 0.011)
            #expect(abs(a.end - b.end) < 0.011)
        }

        // Truncation, trailing byte, and bad magic rejection
        #expect(CompanionBinaryResponseCodec.decode(Data()) == nil)
        #expect(CompanionBinaryResponseCodec.decode(encoded.dropLast(1)) == nil)
        var withTrailing = encoded
        withTrailing.append(0x00)
        #expect(CompanionBinaryResponseCodec.decode(withTrailing) == nil)
        var badMagic = encoded
        badMagic[0] = 0x58
        #expect(CompanionBinaryResponseCodec.decode(badMagic) == nil)

        // With alignmentError populated
        let errResp = CompanionTranscribeResponse(
            result: TranscriptionResult(text: "ok", words: [], timing: resp.result.timing, alignmentError: "timing unavailable"),
            serverName: "Mac"
        )
        let errDecoded = try #require(CompanionBinaryResponseCodec.decode(CompanionBinaryResponseCodec.encode(errResp)))
        #expect(errDecoded.result.alignmentError == "timing unavailable")
    }

    // MARK: - 7. Post-0.8.0 Bug Regressions (0.8.1 / 0.8.2) & Kirinki Installer Safety

    @Test func kirinkiInstallerPathSafetyAndMetadata() throws {
        #expect(KirinkiCoreMLModelStore.defaultDownloadURL.scheme == "https")
        #expect(KirinkiCoreMLModelStore.defaultRelease.bytes == 77_756_697)
        #expect(KirinkiCoreMLModelStore.defaultRelease.sha256.count == 64)
        #expect(KirinkiCoreMLModelStore.isKeyboardEligible(physicalMemory: 4_000_000_000))
        #expect(!KirinkiCoreMLModelStore.isKeyboardEligible(physicalMemory: 2_000_000_000))

        // Rejects path traversal and unexpected entries in Kirinki archive resolver.
        #expect(VerifiedArchiveInstaller.resolveArchivePath(
            "../evil.mlmodelc/model.mil",
            isDirectory: false,
            roots: KirinkiCoreMLModelStore.archiveEntries,
            optionalPrefixes: KirinkiCoreMLModelStore.archiveOptionalPrefixes
        ) == nil)
        #expect(VerifiedArchiveInstaller.resolveArchivePath(
            "Preprocessor.mlmodelc/weights/weight.bin",
            isDirectory: false,
            roots: KirinkiCoreMLModelStore.archiveEntries,
            optionalPrefixes: KirinkiCoreMLModelStore.archiveOptionalPrefixes
        ) == .extract("Preprocessor.mlmodelc/weights/weight.bin"))
        #expect(VerifiedArchiveInstaller.resolveArchivePath(
            "coreml/KirinkiEdit.mlmodelc/model.mil",
            isDirectory: false,
            roots: KirinkiCoreMLModelStore.archiveEntries,
            optionalPrefixes: KirinkiCoreMLModelStore.archiveOptionalPrefixes
        ) == .extract("KirinkiEdit.mlmodelc/model.mil"))
    }

    @Test func saudeContextualVerbVsNounAcrossPrioritiesAndAppSettingsDecode() throws {
        // Post-0.8.0 fix e1a07a5: "que a saude" preserves verb; "minha saude" accents noun.
        var engine = KeyboardAutocorrectEngine()
        for priority: SupportedLanguage in [.pt, .en] {
            let verb = engine.suggestions(
                contextBefore: "Espero que a saude",
                primaryLanguage: priority,
                checker: AlwaysValidChecker(),
                learnedWords: [],
                personalVocabulary: [],
                replacementRules: [],
                lexiconTerms: []
            )
            #expect(verb.first(where: { $0.willAutoReplace })?.replacement != "saúde")

            let noun = engine.suggestions(
                contextBefore: "cuide da minha saude",
                primaryLanguage: priority,
                checker: AlwaysValidChecker(),
                learnedWords: [],
                personalVocabulary: [],
                replacementRules: [],
                lexiconTerms: []
            )
            #expect(noun.contains(where: { $0.replacement == "saúde" && $0.willAutoReplace }))
        }

        // Legacy AppSettings JSON without `preferKirinkiForEnglish` decodes with default `true`.
        let legacy = try JSONDecoder().decode(AppSettings.self, from: Data("{\"language\":\"en\"}".utf8))
        #expect(legacy.preferKirinkiForEnglish == true)
    }

    @Test func securityGateRegressions() async throws {
        // SEC-01: Local archive installer rejects unpinned archive under default release.
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-sec-gate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let fakeZip = tmpDir.appendingPathComponent("fake.zip")
        try Data("not-a-trusted-archive".utf8).write(to: fakeZip)
        await #expect(throws: KirinkiCoreMLInstaller.InstallError.self) {
            try await KirinkiCoreMLInstaller.installLocalArchive(at: fakeZip, root: tmpDir)
        }

        // SEC-02: loadVocab rejects Int.max key, duplicate numeric keys, oversized dict and array.
        let badDictURL = tmpDir.appendingPathComponent("bad-dict.json")
        try Data("{\"\(Int.max)\":\"boom\"}".utf8).write(to: badDictURL)
        #expect(throws: KirinkiCoreMLError.self) {
            try KirinkiCoreMLActor.loadVocab(from: badDictURL)
        }
        let dupDictURL = tmpDir.appendingPathComponent("dup-dict.json")
        try Data("{\"1\":\"a\",\"01\":\"b\"}".utf8).write(to: dupDictURL)
        #expect(throws: KirinkiCoreMLError.self) {
            try KirinkiCoreMLActor.loadVocab(from: dupDictURL)
        }
        let oversizedDictURL = tmpDir.appendingPathComponent("oversized-dict.json")
        var bigDict: [String: String] = [:]
        for i in 0...KirinkiCoreMLActor.maxVocabSize { bigDict[String(format: "%05d", i)] = "x" }
        try JSONEncoder().encode(bigDict).write(to: oversizedDictURL)
        #expect(throws: KirinkiCoreMLError.self) {
            try KirinkiCoreMLActor.loadVocab(from: oversizedDictURL)
        }
        let oversizedURL = tmpDir.appendingPathComponent("oversized.json")
        let tooMany = [String](repeating: "a", count: KirinkiCoreMLActor.maxVocabSize + 1)
        try JSONEncoder().encode(tooMany).write(to: oversizedURL)
        #expect(throws: KirinkiCoreMLError.self) {
            try KirinkiCoreMLActor.loadVocab(from: oversizedURL)
        }

        // SEC-03: WordPieceTokenizer guards seqLen < 2.
        let tok = WordPieceTokenizer(lines: ["[PAD]", "hello"])
        let small = tok.encodeWords(["hello"], seqLen: 1)
        #expect(small.inputIDs.isEmpty && small.attentionMask.isEmpty && small.wordFirstPos == [-1])

        // SEC-04: scales only fall within one number, so no phrase can overflow Int64. Longer runs are several numbers.
        let overflowMul = "one hundred hundred hundred hundred hundred hundred hundred hundred hundred hundred hundred dollars."
        #expect(OfflineITNFormatter.format(overflowMul) == overflowMul)
        let nines = "nine hundred ninety nine"
        #expect(OfflineITNFormatter.format("\(nines) billion \(nines) million \(nines) thousand \(nines) dollars.") == "$999,999,999,999.")
        let nineNumbers = "nine hundred twenty two hundred thirty three hundred seventy two hundred three hundred sixty eight hundred fifty four hundred seventy seven hundred fifty eight hundred"
        for (suffix, last) in [("eight", "$5,808"), ("ten", "$5,810"), ("twenty", "$5,820")] {
            #expect(OfflineITNFormatter.format("\(nineNumbers) \(suffix) dollars.") == "900 2200 3300 7200 300 6800 5400 7700 \(last).")
        }

        // SEC-05 & SEC-06: dynamic dispatch of setPreferKirinkiForEnglish & removal exclusion on SussurroEngineRouter.
        let fakeKirinki = tmpDir.appendingPathComponent("kirinki-fake", isDirectory: true)
        try FileManager.default.createDirectory(at: fakeKirinki, withIntermediateDirectories: true)
        for bundle in ["Preprocessor.mlmodelc", "Decoder.mlmodelc", "JointDecision.mlmodelc", "KirinkiEdit.mlmodelc"] {
            try FileManager.default.createDirectory(at: fakeKirinki.appendingPathComponent(bundle, isDirectory: true), withIntermediateDirectories: true)
        }
        for file in ["parakeet_vocab.json", "kirinki_edit_vocab.txt", "kirinki_edit_config.json"] {
            try Data("{}".utf8).write(to: fakeKirinki.appendingPathComponent(file))
        }
        let router = SussurroEngineRouter(
            variant: .nanoCoreML,
            coreMLDirectoryURL: tmpDir,
            requireCoreMLMarker: true,
            kirinkiDirectoryURL: fakeKirinki,
            requireKirinkiMarker: false,
            preferKirinkiForEnglish: true
        )
        #expect(await router.resolvedBackend(for: .en) == .kirinki)
        #expect(await router.resolvedBackend(for: .pt) == .coreML)
        let anyRouter: any TranscriptionEngine = router
        await anyRouter.setPreferKirinkiForEnglish(false)
        #expect(await router.resolvedBackend(for: .en) == .coreML)
        await anyRouter.setPreferKirinkiForEnglish(true)
        #expect(await router.resolvedBackend(for: .en) == .kirinki)
        #expect(await router.beginModelRemoval(.kirinki110M))
        #expect(await router.resolvedBackend(for: .en) == .coreML)
        await router.endModelRemoval()
        #expect(await router.resolvedBackend(for: .en) == .kirinki)

        // SEC-09 & NEW-01: SRBR bounds timestamps to 1e9 s, rejects >1e11 cs on decode, SubtitleFormatter never traps.
        let nanResp = CompanionTranscribeResponse(
            result: TranscriptionResult(
                text: "x",
                words: [
                    TimedWord(text: "nan", start: .nan, end: .infinity),
                    TimedWord(text: "huge", start: 1e15, end: 1e18),
                ],
                timing: TimingMetrics(audioSeconds: 1, melMs: 0, encoderMs: 0, decoderMs: 0, alignMs: 0, totalMs: 0, tokenCount: 2)
            ),
            serverName: "Mac"
        )
        let nanEncoded = CompanionBinaryResponseCodec.encode(nanResp)
        #expect(CompanionBinaryResponseCodec.decode(nanEncoded) != nil)

        var overflowBuf = Data("SRBR".utf8)
        overflowBuf.append(1) // version
        overflowBuf.append(0) // flags
        overflowBuf.append(0) // serverName len=0
        overflowBuf.append(0) // text len=0
        overflowBuf.append(contentsOf: [UInt8](repeating: 0, count: 48)) // 6 finite doubles (0.0)
        overflowBuf.append(0) // tokenCount = 0
        overflowBuf.append(1) // wordCount = 1
        overflowBuf.append(20) // deltaStart = zigzag(10) = 20
        overflowBuf.append(contentsOf: [0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x7F]) // durCs = Int64.max
        overflowBuf.append(1) // word len = 1
        overflowBuf.append(UInt8(ascii: "a"))
        #expect(CompanionBinaryResponseCodec.decode(overflowBuf) == nil)

        #expect(!SubtitleFormatter.formatTimestamp(.nan, comma: true).isEmpty)
        #expect(!SubtitleFormatter.formatTimestamp(.infinity, comma: false).isEmpty)
        #expect(!SubtitleFormatter.formatTimestamp(1e18, comma: true).isEmpty)
        #expect(!SubtitleFormatter.formatTimestamp(1_000_000_000.0, comma: false).isEmpty)

        // SEC-10: RFC 9110 §12.4.2 Accept header parsing.
        let srbr = CompanionBinaryResponseCodec.contentType
        #expect(CompanionServer.acceptsMediaType(srbr, target: srbr))
        #expect(CompanionServer.acceptsMediaType("application/json, \(srbr);q=0.8", target: srbr))
        #expect(CompanionServer.acceptsMediaType("\(srbr);q=1", target: srbr))
        #expect(CompanionServer.acceptsMediaType("\(srbr);q=1.000", target: srbr))
        #expect(CompanionServer.acceptsMediaType("\(srbr);q=0.001", target: srbr))
        #expect(!CompanionServer.acceptsMediaType("\(srbr);q=0", target: srbr))
        #expect(!CompanionServer.acceptsMediaType("\(srbr);q=0.000", target: srbr))
        #expect(!CompanionServer.acceptsMediaType("\(srbr);q=0.0, */*;q=1", target: srbr))
        #expect(!CompanionServer.acceptsMediaType("\(srbr);q=", target: srbr))
        #expect(!CompanionServer.acceptsMediaType("\(srbr);q=1e-1", target: srbr))
        #expect(!CompanionServer.acceptsMediaType("\(srbr);q=0.0001", target: srbr))
        #expect(!CompanionServer.acceptsMediaType("\(srbr);q=+0.5", target: srbr))
        #expect(!CompanionServer.acceptsMediaType("\(srbr);q=.5", target: srbr))
        #expect(!CompanionServer.acceptsMediaType("\(srbr);q=1.5", target: srbr))
        #expect(!CompanionServer.acceptsMediaType("\(srbr);q=invalid", target: srbr))
        #expect(!CompanionServer.acceptsMediaType("\(srbr);q", target: srbr))
        #expect(!CompanionServer.acceptsMediaType("\(srbr);q=1;q", target: srbr))
        #expect(!CompanionServer.acceptsMediaType("*/*", target: srbr))
        #expect(!CompanionServer.acceptsMediaType("\(srbr)-extra", target: srbr))

        // NEW-02: true FIFO exclusive slot reservation prevents newcomers from cutting ahead.
        let order = Mutex<(queued: [Int], admitted: [Int])>(([], []))
        let (holdStream, holdCont) = AsyncStream<Void>.makeStream()
        let holderStarted = AsyncStream<Void>.makeStream()
        let holder = Task {
            await router.runSerializedForTesting {
                holderStarted.continuation.yield(())
                holderStarted.continuation.finish()
                for await _ in holdStream { break }
            }
        }
        for await _ in holderStarted.stream { break }

        var queuedTasks: [Task<Void, Never>] = []
        for i in 0..<8 {
            let queued = AsyncStream<Void>.makeStream()
            let t = Task {
                await router.runSerializedForTesting(
                    onQueued: {
                        order.withLock { $0.queued.append(i) }
                        queued.continuation.yield(())
                        queued.continuation.finish()
                    },
                    {
                        order.withLock { $0.admitted.append(i) }
                    }
                )
            }
            queuedTasks.append(t)
            for await _ in queued.stream { break }
        }
        holdCont.yield(())
        holdCont.finish()
        await holder.value
        for t in queuedTasks { await t.value }
        let recorded = order.withLock { $0 }
        #expect(recorded.queued == Array(0..<8))
        #expect(recorded.admitted == recorded.queued)
    }
}

private struct AlwaysValidChecker: KeyboardSpellChecking {
    func isWordValid(_ word: String, language: String) -> Bool { true }
    func guesses(forWord word: String, language: String) -> [String] { [] }
    func completions(forPartialWord partial: String, language: String) -> [String] { [] }
}
