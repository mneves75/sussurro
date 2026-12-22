import CryptoKit
import Foundation
import SussurroCore
import Testing

struct IOSCaptureHandoffTests {
    private struct HandoffStep: Encodable {
        struct State: Encodable {
            var request: String?, transcript: String?
            var recordings: [String: Int]?, insertions: [String: Int]?
        }
        var action: String?
        var params: [String]?
        var state = State()
    }

    /// The storage that the keyboard and the app really share, with a clock the test moves.
    private struct HandoffRun {
        static let jobs = ["A", "B", "other"]
        let bridge: KeyboardBridgeStore, ledger: KeyboardIssuedJobLedger
        var now: TimeInterval = 1_000_000
        var recordings = ["A": 0, "B": 0, "other": 0], insertions = ["A": 0, "B": 0, "other": 0]
        /// Jobs asked for and not taken back yet, with the time of the request.
        var open: [String: TimeInterval] = [:]
        var trace: [HandoffStep] = []

        init(suites: [String]) {
            bridge = KeyboardBridgeStore(appGroupID: suites[0])
            ledger = KeyboardIssuedJobLedger(suiteName: suites[1])
            log(nil)
        }

        private var offeredJob: String? {
            bridge.readSnapshot().flatMap { KeyboardBridgeStore.isDeliverable($0, at: now) ? $0.jobID : nil }
        }

        private mutating func log(_ action: String?, _ job: String? = nil) {
            trace.append(HandoffStep(action: action, params: job.map { [$0] }, state: .init(
                request: bridge.pendingRecordingHandoff(now: now) ?? "none", transcript: offeredJob ?? "none",
                recordings: recordings, insertions: insertions
            )))
        }

        mutating func ask(_ job: String) {
            bridge.issueRecordingHandoff(jobID: job, at: now)
            ledger.record(jobID: job, at: now)
            open[job] = now
            log("Ask", job)
        }

        mutating func openURL(_ job: String) {
            if bridge.consumeRecordingHandoff(jobID: job, now: now) { recordings[job]! += 1 }
            log("OpenURL", job)
        }

        mutating func publish(_ job: String) {
            bridge.writeSnapshot(KeyboardSnapshot(state: .ready, jobID: job, transcript: "texto", updatedAt: now))
            log("Publish", job)
        }

        mutating func heartbeat() {
            bridge.writeSnapshot(KeyboardSnapshot(state: .ready, updatedAt: now))
            log("Heartbeat")
        }

        mutating func recordNext() {
            bridge.writeSnapshot(KeyboardSnapshot(state: .recording, jobID: "next", updatedAt: now))
            log("NextRecording")
        }

        mutating func takeText() {
            if let job = offeredJob, ledger.claim(jobID: job, now: now) {
                insertions[job]! += 1
                open[job] = nil
            }
            log("TakeText")
        }

        /// The model lets one thing expire at a time, so each of these steps reports only its own change.
        mutating func wait(_ seconds: TimeInterval) {
            let before = (bridge.pendingRecordingHandoff(now: now), offeredJob)
            now += seconds
            if bridge.pendingRecordingHandoff(now: now) != before.0 {
                trace.append(HandoffStep(action: "RequestExpires", state: .init(request: "none")))
            }
            if offeredJob != before.1 { trace.append(HandoffStep(action: "TranscriptExpires", state: .init(transcript: "none"))) }
            for (job, asked) in open where now - asked > KeyboardIssuedJobLedger.retentionSeconds {
                open[job] = nil
                trace.append(HandoffStep(action: "JobExpires", params: [job]))
            }
        }
    }

    @Test func sharedStorageFollowsTheHandoffModel() throws {
        var taken = 0
        for seed in 1...12 as ClosedRange<UInt64> {
            let suites = ["bridge", "ledger"].map { "dev.mneves.sussurro.test.\($0).\(UUID().uuidString)" }
            defer { for suite in suites { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) } }
            var rng = SplitMix64(seed: seed)
            var run = HandoffRun(suites: suites)
            var toAsk = ["A", "B"]
            for _ in 0..<60 {
                switch rng.nextInt(12) {
                case 0, 1: if !toAsk.isEmpty { run.ask(toAsk.removeFirst()) }
                case 2, 3, 4: run.openURL(HandoffRun.jobs[rng.nextInt(3)])
                case 5, 6:
                    let ready = HandoffRun.jobs.filter { run.recordings[$0]! > 0 || $0 == "other" }
                    run.publish(ready[rng.nextInt(ready.count)])
                case 7: run.heartbeat()
                case 8: run.recordNext()
                case 9, 10: run.takeText()
                default: run.wait([1, 2, 4, 11, 31, 901][rng.nextInt(6)])
                }
            }
            taken += run.insertions.values.reduce(0, +)
            try checkTraceConformance(run.trace, specName: "IOSCaptureHandoff")
        }
        #expect(taken > 3, "the runs hardly ever delivered a text")

        // Negative control: the same request turns the microphone on twice.
        let replayed = [1, 2].map { HandoffStep(action: "OpenURL", params: ["A"], state: .init(recordings: ["A": $0, "B": 0, "other": 0])) }
        try checkTraceRejected([HandoffStep(), HandoffStep(action: "Ask", params: ["A"])] + replayed, specName: "IOSCaptureHandoff")
    }

    @Test func jetsamKillGuardTripsAfterTwoConsecutiveKills() {
        let suite = "dev.mneves.sussurro.test.\(UUID().uuidString)"
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        let guard1 = LoadGuard(modelKey: "cohereCoreML", suiteName: suite)
        #expect(!guard1.isCircuitOpen)

        guard1.beginAttempt()
        // Simulated crash before endAttempt
        let guard2 = LoadGuard(modelKey: "cohereCoreML", suiteName: suite)
        guard2.noteLaunch()
        #expect(guard2.consecutiveKills == 1)
        #expect(!guard2.isCircuitOpen)

        guard2.beginAttempt()
        // Second crash
        let guard3 = LoadGuard(modelKey: "cohereCoreML", suiteName: suite)
        guard3.noteLaunch()
        #expect(guard3.consecutiveKills == 2)
        #expect(guard3.isCircuitOpen)

        guard3.reset()
        #expect(!guard3.isCircuitOpen)
    }

    @Test func audioCaptureWALPreservesSamplesAndSanitizesJobID() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-wal-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let wal = AudioCaptureWAL(directory: dir)
        let samples: [Float] = [0.1, -0.25, 0.5, -0.75]
        try wal.append(samples: Array(samples[0..<2]), jobID: "../job-1")
        try wal.append(samples: Array(samples[2..<4]), jobID: "../job-1")

        #expect(wal.pendingJobIDs() == ["job-1"])
        let readBack = try wal.readSamples(jobID: "job-1")
        #expect(readBack == samples)

        wal.discard(jobID: "job-1")
        #expect(wal.pendingJobIDs().isEmpty)
    }

    @Test func launchRequestRoundTripAndExpiryAndPostCloseDelivery() {
        let t0: TimeInterval = 1_000_000
        let req = KeyboardLaunchRequest.startRecording(jobID: "job-42", requestedAt: t0, language: .pt)
        let parsed = KeyboardLaunchRequest(url: req.url())
        #expect(parsed == req)

        let snap = KeyboardSnapshot(state: .ready, jobID: "job-42", transcript: "Olá mundo", updatedAt: t0)
        #expect(KeyboardBridgeStore.isDeliverable(snap, at: t0 + 29.0))
        #expect(!KeyboardBridgeStore.isDeliverable(snap, at: t0 + 31.0))
    }

    /// Pins the model vocabulary; prompt shape is covered by MultilingualParityTests.
    @Test func cohereCoreMLLanguageTokensMatchTheModelVocabulary() {
        #expect(CohereCoreMLActor.languageTokenID(for: .pt) == 149)
        #expect(CohereCoreMLActor.languageTokenID(for: .en) == 62)
        #expect(CohereCoreMLActor.languageTokenID(for: .auto) == 21)
    }

    @Test func installerRejectsPathTraversalAndInstallsValidStoredZipAtomically() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-installer-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        // Build a minimal stored ZIP mimicking WhisperNotesHQ/cohere-transcribe-2-nano-coreml
        let archiveEntries: [(name: String, data: Data)] = [
            ("cohere-transcribe-2-nano-coreml/LICENSE", Data("Apache-2.0".utf8)),
            ("cohere-transcribe-2-nano-coreml/NOTICE", Data("Whisper Notes".utf8)),
            ("cohere-transcribe-2-nano-coreml/verify.py", Data("# ignored".utf8)),
            ("cohere-transcribe-2-nano-coreml/model/\(CohereCoreMLModelStore.encoderPackageName)/Manifest.json", Data("{}".utf8)),
            ("cohere-transcribe-2-nano-coreml/model/\(CohereCoreMLModelStore.decoderPackageName)/Manifest.json", Data("{}".utf8)),
            ("cohere-transcribe-2-nano-coreml/model/\(CohereCoreMLModelStore.crossKVPackageName)/Manifest.json", Data("{}".utf8)),
            ("cohere-transcribe-2-nano-coreml/model/\(CohereCoreMLModelStore.boundaryPackageName)/Manifest.json", Data("{}".utf8)),
            ("cohere-transcribe-2-nano-coreml/model/\(CohereCoreMLModelStore.ctcWeightsName)", Data(repeating: 1, count: 16)),
            ("cohere-transcribe-2-nano-coreml/model/\(CohereCoreMLModelStore.configName)", Data("{}".utf8)),
            ("cohere-transcribe-2-nano-coreml/model/\(CohereCoreMLModelStore.ctcVocabName)", Data("[]".utf8)),
            ("cohere-transcribe-2-nano-coreml/model/\(CohereCoreMLModelStore.melFiltersName)", Data(repeating: 5, count: 16)),
            ("cohere-transcribe-2-nano-coreml/model/\(CohereCoreMLModelStore.tokenizerName)", Data("{}".utf8)),
        ]
        let zipData = makeStoredZip(entries: archiveEntries)
        let sha = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()
        let release = CohereCoreMLModelStore.Release(
            id: "test-rel",
            asset: "test.zip",
            bytes: Int64(zipData.count),
            sha256: sha
        )

        let installedDir = try await CohereCoreMLInstaller.install(
            release: release,
            root: root,
            fetch: { partialURL in
                try zipData.write(to: partialURL)
            },
            compile: { pkgURL in
                let compiled = root.appendingPathComponent("compiled-\(UUID().uuidString).mlmodelc", isDirectory: true)
                try FileManager.default.createDirectory(at: compiled, withIntermediateDirectories: true)
                try Data(pkgURL.lastPathComponent.utf8).write(to: compiled.appendingPathComponent("model.mil"))
                return compiled
            }
        )

        #expect(CohereCoreMLModelStore.installed(in: installedDir, release: release, requiresMarker: true) != nil)
        #expect(CohereCoreMLModelStore.installed(in: installedDir, requiresMarker: true) != nil)
        #expect(!FileManager.default.fileExists(atPath: installedDir.appendingPathComponent("verify.py").path))
        #expect(FileManager.default.fileExists(atPath: installedDir.appendingPathComponent("LICENSE").path))

        // Verify bad traversal zip is rejected (including after a valid prefix)
        for badEntry in ["../evil.txt", "cohere-transcribe-2-nano-coreml/../evil.txt"] {
            let evilZip = makeStoredZip(entries: [(badEntry, Data("bad".utf8))])
            let evilURL = root.appendingPathComponent("evil-\(UUID().uuidString).zip")
            try evilZip.write(to: evilURL)
            #expect(throws: CohereCoreMLInstaller.InstallError.self) {
                try CohereCoreMLInstaller.unpackZip(
                    archive: evilURL,
                    destination: root.appendingPathComponent("evil-out"),
                    roots: CohereCoreMLModelStore.archiveEntries
                )
            }
        }
    }

    @Test func machMemoryTelemetryReportsPositiveFootprint() {
        let sample = MachMemoryTelemetry.sample()
        #expect(sample.physFootprintBytes > 0)
        #expect(sample.physicalMemoryBytes > 0)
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
