import CoreML
import CryptoKit
import Foundation
@testable import SussurroCore
import Testing

struct CohereCoreMLTests {
    @Test func adaptiveWindowBucketsCoverAllSupportedLengths() throws {
        let w5Min = try CohereCoreMLWindow(sampleCount: 320)
        #expect(w5Min.frames == 2)
        #expect(w5Min.slots == 501)
        #expect(w5Min.validEncoder == 1)
        #expect(w5Min.encoderSlots == 63)

        let w5Edge = try CohereCoreMLWindow(sampleCount: 501 * 160)
        #expect(w5Edge.slots == 501)
        #expect(w5Edge.encoderSlots == 63)

        let w15Start = try CohereCoreMLWindow(sampleCount: 502 * 160)
        #expect(w15Start.slots == 1_501)
        #expect(w15Start.encoderSlots == 188)

        let w15Edge = try CohereCoreMLWindow(sampleCount: 1_501 * 160)
        #expect(w15Edge.slots == 1_501)

        let w35Start = try CohereCoreMLWindow(sampleCount: 1_502 * 160)
        #expect(w35Start.slots == 3_501)
        #expect(w35Start.encoderSlots == 438)

        let w35Max = try CohereCoreMLWindow(sampleCount: 560_000)
        #expect(w35Max.frames == 3_500)
        #expect(w35Max.slots == 3_501)
        #expect(w35Max.validEncoder == 438)

        #expect(throws: CohereCoreMLRuntimeError.invalidAudio) {
            _ = try CohereCoreMLWindow(sampleCount: 319)
        }
        #expect(throws: CohereCoreMLRuntimeError.invalidAudio) {
            _ = try CohereCoreMLWindow(sampleCount: 560_001)
        }
    }

    @Test func frontendPreparesShortChunksFiltersSilenceAndRejectsNonFinite() async throws {
        let nanSamples: [Float] = [0.1, .nan, 0.2]
        #expect(throws: CohereCoreMLRuntimeError.invalidAudio) {
            _ = try CohereCoreMLFrontend.prepareChunkSamples(nanSamples[...])
        }

        let silent = [Float](repeating: 1e-6, count: 1_000)
        #expect(try CohereCoreMLFrontend.prepareChunkSamples(silent[...]) == nil)

        let shortAudible = [Float](repeating: 0.1, count: 200)
        let padded = try #require(try CohereCoreMLFrontend.prepareChunkSamples(shortAudible[...]))
        #expect(padded.count == 320)
        #expect(padded[0] == 0.1)
        #expect(padded[199] == 0.1)
        #expect(padded[200..<320].allSatisfy { $0 == 0 })

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-mel-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var badFilters = [Float](repeating: 0, count: CohereCoreMLFrontend.nMels * CohereCoreMLFrontend.nFreqs)
        badFilters[10] = -0.1
        let badURL = dir.appendingPathComponent("mel_filters.bin")
        try badFilters.withUnsafeBytes { try Data($0).write(to: badURL) }
        #expect(throws: CohereCoreMLRuntimeError.self) {
            _ = try CohereCoreMLFrontend.loadTransposedMelFilters(from: badURL)
        }

        let goodFilters = [Float](repeating: 0.01, count: CohereCoreMLFrontend.nMels * CohereCoreMLFrontend.nFreqs)
        try goodFilters.withUnsafeBytes { try Data($0).write(to: badURL) }
        let transposed = try CohereCoreMLFrontend.loadTransposedMelFilters(from: badURL)
        let tone = (0..<1_600).map { sinf(2 * .pi * 440 * Float($0) / 16_000) * 0.2 }
        let (mel, validFrames) = CohereCoreMLFrontend.extractMel(samples: tone[...], melFiltersTransposed: transposed)
        #expect(validFrames == 10)
        #expect(mel.count == 10 * 128)
        let allFinite = mel.allSatisfy(\.isFinite)
        #expect(allFinite)

        // Verify non-finite samples never classify as silence (public entrypoint + frontend check)
        var nanWindow = [Float](repeating: 0.1, count: CohereCoreMLFrontend.hopLength)
        nanWindow[1] = .nan
        var infWindow = [Float](repeating: 0.1, count: CohereCoreMLFrontend.hopLength)
        infWindow[1] = .infinity
        #expect(CohereCoreMLFrontend.isSilent(nanWindow[...]) == false)
        #expect(CohereCoreMLFrontend.isSilent(infWindow[...]) == false)

        let missingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-nan-\(UUID().uuidString)", isDirectory: true)
        let actor = CohereCoreMLActor(modelDirectoryURL: missingDir, requireMarker: true)
        await #expect(throws: CohereCoreMLRuntimeError.invalidAudio) {
            try await actor.transcribe(
                samples: [0.1, .nan, 0.2],
                language: .pt,
                mode: .clean,
                timestamps: false,
                quantization: .int8,
                encoder: .neuralEngine
            )
        }
        await #expect(throws: CohereCoreMLRuntimeError.invalidAudio) {
            _ = try await actor.align(
                samples: [0.1, .infinity, 0.2],
                text: "olá",
                language: .pt
            )
        }
    }

    @Test func tokenizerPreservesPieceBoundariesStripsOneLeadingSpaceAndDecodesBytes() throws {
        let json: [String: Any] = [
            "model": [
                "vocab": [
                    "<unk>": 0,
                    "<|endoftext|>": 3,
                    "▁": 1,
                    "▁ol": 2,
                    "<0xC3>": 4,
                    "<0xA1>": 5,
                    "▁mundo": 6,
                ]
            ],
            "added_tokens": [
                ["id": 0, "content": "<unk>", "special": true],
                ["id": 3, "content": "<|endoftext|>", "special": true],
            ],
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        let tokenizer = try CohereCoreMLTokenizer(data: data, expectedVocabSize: 7)
        let transcript = tokenizer.decodeTranscript([2, 4, 5, 6, 3])
        #expect(transcript.text == "olá mundo")
        #expect(transcript.pieces == [
            .init(text: "ol", fromBytes: false),
            .init(text: "á", fromBytes: true),
            .init(text: " mundo", fromBytes: false),
        ])
        // Strips at most one leading ASCII space across the entire transcript.
        #expect(tokenizer.decodeTranscript([1, 2, 4, 5, 6, 3]).text == " olá mundo")
        #expect(tokenizer.decode([2, 4, 5, 6]) == "olá mundo")
    }

    @Test func timingVocabularyNormalizesAppliesBPEMergesAndHandlesPerPieceLanguages() throws {
        #expect(CohereCoreMLTimingVocabulary.normalized("Olá, 3.14!") == "olá3.14")
        #expect(CohereCoreMLTimingVocabulary.normalized("v2.beta") == "v2beta")
        #expect(CohereCoreMLTimingVocabulary.normalized("\u{0663}\u{066B}\u{0661}\u{0664}") == "\u{0663}.\u{0661}\u{0664}")

        #expect(CohereCoreMLTimingVocabulary.perPiece(language: "zh", text: "你好") == true)
        #expect(CohereCoreMLTimingVocabulary.perPiece(language: "ja", text: "東京") == true)
        #expect(CohereCoreMLTimingVocabulary.perPiece(language: "pt", text: "olá") == false)
        #expect(CohereCoreMLTimingVocabulary.perPiece(language: "auto", text: "東京東京a") == true)
        #expect(CohereCoreMLTimingVocabulary.perPiece(language: "auto", text: "hello東京") == false)

        let rows = ["<unk>", "a", "b", "c", "ab", "bc", "abc"]
        let decoderVocab = [
            "<unk>": 0, "a": 1, "b": 2, "c": 3,
            "ab": 4, "bc": 5, "abc": 6,
            "▁": 13_764,
        ]
        // Merge "a"+"b" -> "ab" has lower rank (higher priority) than "b"+"c" -> "bc".
        let merges = [["a", "b"], ["b", "c"], ["ab", "c"]]
        let vocab = try CohereCoreMLTimingVocabulary(
            rows: rows,
            decoderVocab: decoderVocab,
            merges: merges,
            validateFullTable: false
        )
        #expect(vocab.labels(for: "abc") == [6])
        #expect(vocab.labels(for: "ab") == [4])

        let transcript = CohereCoreMLTranscript(pieces: [
            .init(text: "ab", fromBytes: false),
            .init(text: "?", fromBytes: true),
            .init(text: " c", fromBytes: false),
        ])
        let cjkTargets = vocab.targets(transcript, language: "ja")
        #expect(cjkTargets.count == 2)
        #expect(cjkTargets[0].text == "ab?")
        #expect(cjkTargets[0].anchorText == "ab")
        #expect(cjkTargets[1].text == "c")
        #expect(cjkTargets[1].leadingSpace == true)
    }

    @Test func sparseProjectionCTCAndBoundaryRefinementMatchReferenceEquations() throws {
        // 3 rows x (4 dims + 1 bias), encoded as little-endian BF16
        let rows = 3
        let width = 4
        let weights: [[Float]] = [
            [1.0, 0.0, 0.0, 0.0],
            [0.0, 2.0, -1.0, 0.0],
            [0.5, 0.5, 0.5, 0.5],
        ]
        let biases: [Float] = [0.25, -0.5, 1.0]

        var bf16Data = Data(capacity: 2 * rows * (width + 1))
        func appendBF16(_ value: Float) {
            let bits = value.bitPattern
            bf16Data.append(UInt8((bits >> 16) & 0xFF))
            bf16Data.append(UInt8((bits >> 24) & 0xFF))
        }
        for r in 0..<rows {
            for c in 0..<width { appendBF16(weights[r][c]) }
            appendBF16(biases[r])
        }

        let proj = try CohereCoreMLSparseProjection(data: bf16Data, rows: rows, width: width)
        let input: [Float] = [
            1.0, 2.0, 3.0, 4.0,
            -1.0, 1.0, 0.0, 2.0,
        ]
        let scores = try proj.logits(input, classes: [0, 2])
        // Frame 0: row0 = 1 + 0.25 = 1.25; row2 = 0.5*(1+2+3+4) + 1 = 6.0
        // Frame 1: row0 = -1 + 0.25 = -0.75; row2 = 0.5*(-1+1+0+2) + 1 = 2.0
        #expect(abs(scores[0] - 1.25) < 1e-3)
        #expect(abs(scores[1] - 6.0) < 1e-3)
        #expect(abs(scores[2] + 0.75) < 1e-3)
        #expect(abs(scores[3] - 2.0) < 1e-3)

        #expect(CohereCoreMLCTC.copies(labels: [1, 2], frames: 2) == 1)
        #expect(CohereCoreMLCTC.copies(labels: [1, 1], frames: 2) == 2)
        #expect(CohereCoreMLCTC.copies(labels: [1, 1], frames: 1) == nil)

        // 2 encoder frames with copies=2 => 4 half-frames (step = 4 mel frames).
        // Repeated label column 1 forces intervening blank (column 0) between occurrences.
        let ctcScores: [Float] = [
            -10, 5,
            5, -10,
        ]
        let spans = try CohereCoreMLCTC.viterbi(ctcScores, columns: 2, targets: [1, 1], copies: 2)
        #expect(spans.count == 2)
        #expect(spans[0].start < spans[0].end)
        #expect(spans[0].end <= spans[1].start)

        // Boundary refinement over 40 mel frames
        let anchors = [CohereCoreMLSpan(start: 4, end: 14), CohereCoreMLSpan(start: 18, end: 28)]
        var boundaryLogits = [Float](repeating: -2.0, count: 40 * 2)
        boundaryLogits[4 * 2 + 0] = 5.0
        boundaryLogits[14 * 2 + 1] = 5.0
        boundaryLogits[18 * 2 + 0] = 5.0
        boundaryLogits[28 * 2 + 1] = 5.0
        let refined = try #require(try CohereCoreMLBoundaries.refine(anchors, logits: boundaryLogits))
        #expect(refined == anchors)

        // Infeasible minimum duration (3 words * 6 = 18 > 12 frames) returns nil
        let shortLogits = [Float](repeating: 0, count: 12 * 2)
        #expect(try CohereCoreMLBoundaries.refine(
            [CohereCoreMLSpan(start: 0, end: 3), CohereCoreMLSpan(start: 4, end: 7), CohereCoreMLSpan(start: 8, end: 11)],
            logits: shortLogits
        ) == nil)
    }

    @Test func installerHandlesLocalArchiveChecksErrorsAndCleansLegacyDirectory() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-coreml-inst-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let legacyDir = root.appendingPathComponent("cohere-nano-v1", isDirectory: true)
        try FileManager.default.createDirectory(at: legacyDir, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: legacyDir.appendingPathComponent("old.txt"))

        let entries: [(name: String, data: Data)] = [
            ("model/\(CohereCoreMLModelStore.encoderPackageName)/Manifest.json", Data("{}".utf8)),
            ("model/\(CohereCoreMLModelStore.decoderPackageName)/Manifest.json", Data("{}".utf8)),
            ("model/\(CohereCoreMLModelStore.crossKVPackageName)/Manifest.json", Data("{}".utf8)),
            ("model/\(CohereCoreMLModelStore.boundaryPackageName)/Manifest.json", Data("{}".utf8)),
            ("model/\(CohereCoreMLModelStore.ctcWeightsName)", Data(repeating: 1, count: 8)),
            ("model/\(CohereCoreMLModelStore.configName)", Data("{}".utf8)),
            ("model/\(CohereCoreMLModelStore.ctcVocabName)", Data("[]".utf8)),
            ("model/\(CohereCoreMLModelStore.melFiltersName)", Data(repeating: 2, count: 8)),
            ("model/\(CohereCoreMLModelStore.tokenizerName)", Data("{}".utf8)),
        ]
        let zipData = makeStoredZip(entries: entries)
        let localZip = root.appendingPathComponent("local-coreml.zip")
        try zipData.write(to: localZip)

        // Default release strictly rejects substituted/unpinned local archives (SEC-01).
        await #expect(throws: CohereCoreMLInstaller.InstallError.self) {
            try await CohereCoreMLInstaller.installLocalArchive(
                at: localZip,
                root: root,
                compile: { $0 }
            )
        }

        let localRelease = CohereCoreMLModelStore.Release(
            id: "test-local",
            asset: "local-coreml.zip",
            bytes: Int64(zipData.count),
            sha256: try CohereCoreMLInstaller.sha256(file: localZip)
        )
        // A download kept from an earlier attempt is useless once the model is installed.
        let kept = VerifiedArchiveInstaller.keptDownloadURL(
            folder: CohereCoreMLModelStore.folderName, sha256: localRelease.sha256, in: root
        )
        try Data([1]).write(to: kept)
        let installedDir = try await CohereCoreMLInstaller.installLocalArchive(
            at: localZip,
            release: localRelease,
            root: root,
            compile: { _ in
                let compiled = root.appendingPathComponent("c-\(UUID().uuidString).mlmodelc", isDirectory: true)
                try FileManager.default.createDirectory(at: compiled, withIntermediateDirectories: true)
                return compiled
            }
        )
        #expect(!FileManager.default.fileExists(atPath: kept.path))
        #expect(CohereCoreMLModelStore.installed(in: installedDir, requiresMarker: true) != nil)
        #expect(!FileManager.default.fileExists(atPath: legacyDir.path))

        // Size & SHA mismatch validation
        #expect(throws: CohereCoreMLInstaller.InstallError.sizeMismatch(got: Int64(zipData.count), expected: Int64(zipData.count + 1))) {
            try CohereCoreMLInstaller.verify(
                file: localZip,
                expectedBytes: Int64(zipData.count + 1),
                expectedSHA256: String(repeating: "0", count: 64)
            )
        }
        #expect(throws: CohereCoreMLInstaller.InstallError.checksumMismatch) {
            try CohereCoreMLInstaller.verify(
                file: localZip,
                expectedBytes: Int64(zipData.count),
                expectedSHA256: String(repeating: "0", count: 64)
            )
        }

        // Size cap guard on copyAndHash rejects oversized archives before writing
        let cappedCopy = root.appendingPathComponent("capped-copy.zip")
        #expect(throws: CohereCoreMLInstaller.InstallError.invalidBundle("archive size exceeds limit")) {
            _ = try CohereCoreMLInstaller.copyAndHash(
                from: localZip,
                to: cappedCopy,
                maxBytes: Int64(zipData.count - 1)
            )
        }
        #expect(!FileManager.default.fileExists(atPath: cappedCopy.path))
    }

    @Test func appSettingsAndEngineRouterSupportNanoCoreMLVariant() async throws {
        var settings = AppSettings()
        settings.modelVariant = .nanoCoreML
        let encoded = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: encoded)
        #expect(decoded.modelVariant == .nanoCoreML)
        #expect(ModelBundleKind.coreMLNano.displayLabel == "Nano Core ML (ANE)")

        let missingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-missing-coreml-\(UUID().uuidString)", isDirectory: true)
        let router = SussurroEngineRouter(
            variant: .nanoCoreML,
            metalFolderURL: missingDir,
            coreMLDirectoryURL: missingDir,
            requireCoreMLMarker: true
        )
        #expect(await router.currentVariant() == .nanoCoreML)
        #expect(await router.status() == .missingModel(path: missingDir.path))
        await router.configure(variant: .nano, folderURL: missingDir)
        #expect(await router.currentVariant() == .nano)
        #expect(await router.status() == .missingModel(path: missingDir.path))
        #expect(ModelFolderStatus(folderURL: missingDir, hasRequiredWeights: true, hasNeuralEngineEncoder: true, missingFiles: [], bundleKind: .coreMLNano).supportsBeamSearch == false)
        #expect(CohereCoreMLInstaller.InstallStage.compiling(name: "CohereEncoder", index: 1, total: 4).localizedDescription(portuguese: true).contains("Compilando"))
        #expect(CohereCoreMLInstaller.InstallStage.compiling(name: "CohereEncoder", index: 1, total: 4).localizedDescription(portuguese: false).contains("Compiling"))
        #expect(CohereCoreMLInstaller.InstallError.operationInProgress.localizedDescription(portuguese: true) != CohereCoreMLInstaller.InstallError.operationInProgress.localizedDescription(portuguese: false))
    }

    @Test func removeInstalledPreservesUnrelatedSiblingsAndRejectsAtomicFailure() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-coreml-atomic-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let siblingFile = root.appendingPathComponent("unrelated-folder/keep.txt")
        try FileManager.default.createDirectory(at: siblingFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: siblingFile)

        func makeArchive(tagByte: UInt8) throws -> (CohereCoreMLModelStore.Release, Data) {
            let entries: [(name: String, data: Data)] = [
                ("model/\(CohereCoreMLModelStore.encoderPackageName)/Manifest.json", Data("{}".utf8)),
                ("model/\(CohereCoreMLModelStore.decoderPackageName)/Manifest.json", Data("{}".utf8)),
                ("model/\(CohereCoreMLModelStore.crossKVPackageName)/Manifest.json", Data("{}".utf8)),
                ("model/\(CohereCoreMLModelStore.boundaryPackageName)/Manifest.json", Data("{}".utf8)),
                ("model/\(CohereCoreMLModelStore.ctcWeightsName)", Data(repeating: tagByte, count: 8)),
                ("model/\(CohereCoreMLModelStore.configName)", Data("{}".utf8)),
                ("model/\(CohereCoreMLModelStore.ctcVocabName)", Data("[]".utf8)),
                ("model/\(CohereCoreMLModelStore.melFiltersName)", Data(repeating: 2, count: 8)),
                ("model/\(CohereCoreMLModelStore.tokenizerName)", Data("{}".utf8)),
            ]
            let zip = makeStoredZip(entries: entries)
            let sha = SHA256.hash(data: zip).map { String(format: "%02x", $0) }.joined()
            let rel = CohereCoreMLModelStore.Release(
                id: "rel-\(tagByte)",
                asset: "rel-\(tagByte).zip",
                bytes: Int64(zip.count),
                sha256: sha
            )
            return (rel, zip)
        }

        let (relA, zipA) = try makeArchive(tagByte: 1)
        let (relB, zipB) = try makeArchive(tagByte: 9)

        let compileStub: @Sendable (URL) async throws -> URL = { _ in
            let compiled = root.appendingPathComponent("c-\(UUID().uuidString).mlmodelc", isDirectory: true)
            try FileManager.default.createDirectory(at: compiled, withIntermediateDirectories: true)
            return compiled
        }

        let targetA = try await CohereCoreMLInstaller.install(
            release: relA,
            root: root,
            fetch: { try zipA.write(to: $0) },
            compile: compileStub
        )
        #expect(CohereCoreMLModelStore.installed(in: targetA, release: relA, requiresMarker: true) != nil)

        // Failed publish must preserve release A and leave zero staging/partial files.
        await #expect(throws: CohereCoreMLInstaller.InstallError.invalidBundle("simulated publish failure")) {
            _ = try await CohereCoreMLInstaller.install(
                release: relB,
                root: root,
                fetch: { try zipB.write(to: $0) },
                compile: compileStub,
                publish: { _, _ in
                    throw CohereCoreMLInstaller.InstallError.invalidBundle("simulated publish failure")
                }
            )
        }
        #expect(CohereCoreMLModelStore.installed(in: targetA, release: relA, requiresMarker: true) != nil)
        let afterFailNames = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(!afterFailNames.contains(where: { $0.contains(".partial") || $0.contains(".unpacking") || $0.contains(".backup") }))

        // Real atomic upgrade replaces release A with release B cleanly.
        let targetB = try await CohereCoreMLInstaller.install(
            release: relB,
            root: root,
            fetch: { try zipB.write(to: $0) },
            compile: compileStub
        )
        #expect(CohereCoreMLModelStore.installed(in: targetB, release: relB, requiresMarker: true) != nil)
        #expect(CohereCoreMLModelStore.installed(in: targetB, release: relA, requiresMarker: true) == nil)
        let afterUpgradeNames = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(!afterUpgradeNames.contains(where: { $0.contains(".partial") || $0.contains(".unpacking") || $0.contains(".backup") }))

        // Removing timing assets degrades gracefully: transcription remains available without word timestamps.
        let fullInstalled = try #require(CohereCoreMLModelStore.installed(in: targetB, release: relB, requiresMarker: true))
        #expect(fullInstalled.hasTimingAssets == true)
        try FileManager.default.removeItem(at: try #require(fullInstalled.boundary))
        try FileManager.default.removeItem(at: try #require(fullInstalled.ctcWeights))
        try FileManager.default.removeItem(at: try #require(fullInstalled.ctcVocab))
        let degraded = try #require(CohereCoreMLModelStore.installed(in: targetB, release: relB, requiresMarker: true))
        #expect(degraded.hasTimingAssets == false)
        let degradedStatus = CohereCoreMLModelStore.inspectModelFolder(in: targetB, requiresMarker: true)
        #expect(degradedStatus.hasRequiredWeights == true)
        #expect(degradedStatus.hasWordTimestamps == false)

        // Managed removal deletes only managed bundle folders, never unrelated siblings.
        try await CohereCoreMLInstaller.removeInstalled(in: root)
        #expect(CohereCoreMLModelStore.installed(in: targetB, requiresMarker: true) == nil)
        #expect(FileManager.default.fileExists(atPath: siblingFile.path))
    }

    @Test func concurrentInstallRejectionAndCancellationCleanup() async throws {
        actor Gate {
            private var paused = false
            private var cancelled = false
            private var pausedWaiters: [CheckedContinuation<Void, Never>] = []
            private var resumeWaiters: [CheckedContinuation<Void, Error>] = []

            func waitForResume() async throws {
                paused = true
                let waiters = pausedWaiters
                pausedWaiters.removeAll()
                waiters.forEach { $0.resume() }
                if cancelled { throw CancellationError() }
                try Task.checkCancellation()
                try await withCheckedThrowingContinuation { cont in
                    resumeWaiters.append(cont)
                }
            }

            func waitUntilPaused() async {
                if paused { return }
                await withCheckedContinuation { cont in
                    pausedWaiters.append(cont)
                }
            }

            func release() {
                paused = false
                let waiters = resumeWaiters
                resumeWaiters.removeAll()
                waiters.forEach { $0.resume() }
            }

            func cancel() {
                paused = false
                cancelled = true
                let waiters = resumeWaiters
                resumeWaiters.removeAll()
                waiters.forEach { $0.resume(throwing: CancellationError()) }
            }
        }

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-coreml-lock-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let entries: [(name: String, data: Data)] = [
            ("model/\(CohereCoreMLModelStore.encoderPackageName)/Manifest.json", Data("{}".utf8)),
            ("model/\(CohereCoreMLModelStore.decoderPackageName)/Manifest.json", Data("{}".utf8)),
            ("model/\(CohereCoreMLModelStore.crossKVPackageName)/Manifest.json", Data("{}".utf8)),
            ("model/\(CohereCoreMLModelStore.boundaryPackageName)/Manifest.json", Data("{}".utf8)),
            ("model/\(CohereCoreMLModelStore.ctcWeightsName)", Data(repeating: 3, count: 8)),
            ("model/\(CohereCoreMLModelStore.configName)", Data("{}".utf8)),
            ("model/\(CohereCoreMLModelStore.ctcVocabName)", Data("[]".utf8)),
            ("model/\(CohereCoreMLModelStore.melFiltersName)", Data(repeating: 4, count: 8)),
            ("model/\(CohereCoreMLModelStore.tokenizerName)", Data("{}".utf8)),
        ]
        let zip = makeStoredZip(entries: entries)
        let sha = SHA256.hash(data: zip).map { String(format: "%02x", $0) }.joined()
        let release = CohereCoreMLModelStore.Release(id: "lock", asset: "lock.zip", bytes: Int64(zip.count), sha256: sha)

        let gate = Gate()
        let firstTask = Task {
            try await CohereCoreMLInstaller.install(
                release: release,
                root: root,
                fetch: { try zip.write(to: $0) },
                compile: { pkg in
                    if pkg.lastPathComponent == CohereCoreMLModelStore.encoderPackageName {
                        try await withTaskCancellationHandler {
                            try await gate.waitForResume()
                        } onCancel: {
                            Task { await gate.cancel() }
                        }
                    }
                    let compiled = root.appendingPathComponent("c-\(UUID().uuidString).mlmodelc", isDirectory: true)
                    try FileManager.default.createDirectory(at: compiled, withIntermediateDirectories: true)
                    return compiled
                }
            )
        }

        await gate.waitUntilPaused()
        #expect(await CohereCoreMLInstaller.isOperationInProgress(in: root))

        await #expect(throws: CohereCoreMLInstaller.InstallError.operationInProgress) {
            _ = try await CohereCoreMLInstaller.install(
                release: release,
                root: root,
                fetch: { try zip.write(to: $0) }
            )
        }
        await #expect(throws: CohereCoreMLInstaller.InstallError.operationInProgress) {
            try await CohereCoreMLInstaller.removeInstalled(in: root)
        }

        firstTask.cancel()
        await gate.cancel()
        await #expect(throws: CancellationError.self) {
            _ = try await firstTask.value
        }
        #expect(!(await CohereCoreMLInstaller.isOperationInProgress(in: root)))
        #expect(CohereCoreMLModelStore.installed(in: root.appendingPathComponent(CohereCoreMLModelStore.folderName), requiresMarker: true) == nil)
        let leftoverNames = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(leftoverNames.isEmpty)
    }

    @Test func kvCacheBoundaryAndNonContiguousMultiArrayStridesAreSafe() throws {
        // 1. Non-contiguous Float16 scatterKV + position == cacheCapacity edge
        let dst = try CohereCoreMLActor.denseMultiArray(
            [CohereCoreMLActor.decoderLayers, CohereCoreMLActor.kvHeads, CohereCoreMLActor.cacheCapacity, CohereCoreMLActor.headDim],
            .float16
        )
        let srcShape = [CohereCoreMLActor.decoderLayers, CohereCoreMLActor.kvHeads, 1, CohereCoreMLActor.headDim]
        let srcStrides = [
            CohereCoreMLActor.kvHeads * CohereCoreMLActor.headDim * 2,
            CohereCoreMLActor.headDim * 2,
            CohereCoreMLActor.headDim * 2,
            2,
        ]
        let srcCount = srcShape[0] * srcStrides[0]
        let srcBuf = UnsafeMutableBufferPointer<Float16>.allocate(capacity: srcCount)
        srcBuf.initialize(repeating: .nan)
        defer { srcBuf.deallocate() }
        for layer in 0..<srcShape[0] {
            for head in 0..<srcShape[1] {
                for d in 0..<CohereCoreMLActor.headDim {
                    let idx = layer * srcStrides[0] + head * srcStrides[1] + d * srcStrides[3]
                    srcBuf[idx] = Float16(Float(layer * 10 + head) + Float(d) * 0.01)
                }
            }
        }
        let stridedSrc = try MLMultiArray(
            dataPointer: UnsafeMutableRawPointer(srcBuf.baseAddress!),
            shape: srcShape.map { NSNumber(value: $0) },
            dataType: .float16,
            strides: srcStrides.map { NSNumber(value: $0) },
            deallocator: nil
        )
        try CohereCoreMLActor.scatterKV(from: stridedSrc, into: dst, position: CohereCoreMLActor.cacheCapacity - 1, count: 1)
        let dstPtr = dst.dataPointer.assumingMemoryBound(to: Float16.self)
        let lastSlotOffset = ((1 * CohereCoreMLActor.kvHeads + 2) * CohereCoreMLActor.cacheCapacity + (CohereCoreMLActor.cacheCapacity - 1)) * CohereCoreMLActor.headDim + 7
        #expect(abs(Float(dstPtr[lastSlotOffset]) - 12.07) < 0.02)

        // Exact cacheCapacity write is a safe no-op; past cacheCapacity rejects
        try CohereCoreMLActor.scatterKV(from: stridedSrc, into: dst, position: CohereCoreMLActor.cacheCapacity, count: 1)
        #expect(throws: CohereCoreMLRuntimeError.invalidModelShape) {
            try CohereCoreMLActor.scatterKV(from: stridedSrc, into: dst, position: CohereCoreMLActor.cacheCapacity + 1, count: 1)
        }

        // Inject NaN at an active strided slot -> rejected
        srcBuf[0] = .nan
        #expect(throws: CohereCoreMLRuntimeError.nonFiniteLogits) {
            try CohereCoreMLActor.scatterKV(from: stridedSrc, into: dst, position: 6, count: 1)
        }

        // 2. Non-contiguous Float32 argmaxFinite (element stride 2)
        let logitsBuf = UnsafeMutableBufferPointer<Float>.allocate(capacity: CohereCoreMLActor.vocabSize * 2)
        logitsBuf.initialize(repeating: .nan)
        defer { logitsBuf.deallocate() }
        for i in 0..<CohereCoreMLActor.vocabSize {
            logitsBuf[i * 2] = Float(i == 12_345 ? 9.5 : -1.0)
        }
        let stridedLogits = try MLMultiArray(
            dataPointer: UnsafeMutableRawPointer(logitsBuf.baseAddress!),
            shape: [1, NSNumber(value: CohereCoreMLActor.vocabSize)],
            dataType: .float32,
            strides: [NSNumber(value: CohereCoreMLActor.vocabSize * 2), 2],
            deallocator: nil
        )
        #expect(try CohereCoreMLActor.argmaxFinite(stridedLogits) == 12_345)
        logitsBuf[200] = .nan
        #expect(throws: CohereCoreMLRuntimeError.nonFiniteLogits) {
            _ = try CohereCoreMLActor.argmaxFinite(stridedLogits)
        }

        // 3. Non-contiguous Float32 TensorReader.validRows (padded row & element strides)
        let rowsBuf = UnsafeMutableBufferPointer<Float>.allocate(capacity: 3 * 10)
        rowsBuf.initialize(repeating: .nan)
        defer { rowsBuf.deallocate() }
        for r in 0..<2 {
            for c in 0..<3 {
                rowsBuf[r * 10 + c * 2] = Float(r * 10 + c + 1)
            }
        }
        let stridedRows = try MLMultiArray(
            dataPointer: UnsafeMutableRawPointer(rowsBuf.baseAddress!),
            shape: [1, 3, 3],
            dataType: .float32,
            strides: [30, 10, 2],
            deallocator: nil
        )
        let extracted = try CohereCoreMLTensorReader.validRows(stridedRows, count: 2, width: 3)
        #expect(extracted == [1, 2, 3, 11, 12, 13])
    }

    private func makeStoredZip(entries: [(name: String, data: Data)]) -> Data {
        var archive = Data()
        var central = Data()
        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let crc = crc32(entry.data)
            let offset = UInt32(archive.count)

            archive.append(le32(0x0403_4b50))
            archive.append(le16(20))
            archive.append(le16(0))
            archive.append(le16(0))
            archive.append(le16(0))
            archive.append(le16(0))
            archive.append(le32(crc))
            archive.append(le32(UInt32(entry.data.count)))
            archive.append(le32(UInt32(entry.data.count)))
            archive.append(le16(UInt16(nameData.count)))
            archive.append(le16(0))
            archive.append(nameData)
            archive.append(entry.data)

            central.append(le32(0x0201_4b50))
            central.append(le16(20))
            central.append(le16(20))
            central.append(le16(0))
            central.append(le16(0))
            central.append(le16(0))
            central.append(le16(0))
            central.append(le32(crc))
            central.append(le32(UInt32(entry.data.count)))
            central.append(le32(UInt32(entry.data.count)))
            central.append(le16(UInt16(nameData.count)))
            central.append(le16(0))
            central.append(le16(0))
            central.append(le16(0))
            central.append(le16(0))
            central.append(le32(0))
            central.append(le32(offset))
            central.append(nameData)
        }
        let cdOffset = UInt32(archive.count)
        let cdSize = UInt32(central.count)
        archive.append(central)
        archive.append(le32(0x0605_4b50))
        archive.append(le16(0))
        archive.append(le16(0))
        archive.append(le16(UInt16(entries.count)))
        archive.append(le16(UInt16(entries.count)))
        archive.append(le32(cdSize))
        archive.append(le32(cdOffset))
        archive.append(le16(0))
        return archive
    }

    private func le16(_ v: UInt16) -> Data {
        var val = v.littleEndian
        return Data(bytes: &val, count: 2)
    }

    private func le32(_ v: UInt32) -> Data {
        var val = v.littleEndian
        return Data(bytes: &val, count: 4)
    }

    private func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc ^= UInt32(byte)
            for _ in 0..<8 {
                let mask = UInt32(bitPattern: -Int32(crc & 1))
                crc = (crc >> 1) ^ (0xEDB8_8320 & mask)
            }
        }
        return ~crc
    }
}
