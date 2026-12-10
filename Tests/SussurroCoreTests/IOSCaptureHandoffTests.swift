import CryptoKit
import Foundation
import SussurroCore
import Testing

struct IOSCaptureHandoffTests {
    private struct SplitMix64 {
        var state: UInt64

        init(seed: UInt64) {
            self.state = seed
        }

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        mutating func nextInt(_ upper: Int) -> Int {
            Int(next() % UInt64(upper))
        }
    }

    private func assertInvariants(_ m: IOSCaptureHandoffMachine) {
        if m.extensionState == .killed {
            #expect(m.walPersisted)
        }
        if m.inserted {
            #expect(m.historyPersisted)
        }
        if m.killCount >= 2 {
            #expect(!m.cohereAllowedInKeyboard)
        }
        if m.metalActive {
            #expect(m.hostState == .transcribing && m.extensionState != .transcribing)
        }
        if m.extensionState == .inserting || m.hostState == .transcribing {
            #expect(m.activeJobGeneration == m.generation)
        }
    }

    @Test func stateMachineHoldsTLAInvariantsAcrossRandomizedSequences() {
        for seed in 1...25 as ClosedRange<UInt64> {
            var rng = SplitMix64(seed: seed)
            var m = IOSCaptureHandoffMachine()
            assertInvariants(m)

            for _ in 0..<150 {
                let currentGen = m.generation
                let staleGen = currentGen > 0 ? currentGen &- 1 : currentGen &+ 1
                let gen = rng.nextInt(5) == 0 ? staleGen : currentGen

                switch rng.nextInt(11) {
                case 0: _ = try? m.startExtensionRecording()
                case 1: try? m.markJetsamKilled()
                case 2: try? m.recoverWALInHost()
                case 3: try? m.finishExtensionRecordingToANE(jobGeneration: gen)
                case 4: try? m.finishExtensionTranscribeAndPersist(jobGeneration: gen)
                case 5: try? m.insertTextFromExtension(jobGeneration: gen)
                case 6: _ = try? m.startHostAppHop()
                case 7: try? m.beginHostTranscription(useMetal: rng.nextInt(2) == 0)
                case 8: try? m.finishHostPersistAndDeliver(jobGeneration: gen)
                case 9: try? m.warmHost()
                default: try? m.expireWarmHost()
                }
                assertInvariants(m)
            }
        }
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
        #expect(!req.isHandoffExpired(at: t0 + 9.5))
        #expect(req.isHandoffExpired(at: t0 + 10.5))

        let snap = KeyboardSnapshot(state: .ready, jobID: "job-42", transcript: "Olá mundo", updatedAt: t0)
        #expect(KeyboardBridgeStore.isDeliverable(snap, at: t0 + 29.0))
        #expect(!KeyboardBridgeStore.isDeliverable(snap, at: t0 + 31.0))
    }

    @Test func cohereCoreMLPromptTokensCoverAllSupportedLanguages() {
        for lang in SupportedLanguage.allCases {
            let clean = CohereCoreMLActor.promptTokens(for: lang, mode: .clean)
            let verbatim = CohereCoreMLActor.promptTokens(for: lang, mode: .verbatim)
            #expect(clean.count == 6)
            #expect(verbatim.count == 6)
            #expect(clean[4] == 222)
            #expect(verbatim[4] == 221)
            #expect(clean[5] == verbatim[5])
        }
        #expect(CohereCoreMLActor.languageTokenID(for: .pt) == 149)
        #expect(CohereCoreMLActor.languageTokenID(for: .en) == 62)
        #expect(CohereCoreMLActor.languageTokenID(for: .auto) == 21)
    }

    @Test func installerRejectsPathTraversalAndInstallsValidStoredZipAtomically() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-installer-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        // Build a minimal stored ZIP containing all required entries
        let archiveEntries: [(name: String, data: Data)] = [
            ("\(CohereCoreMLModelStore.encoderPackageName)/Manifest.json", Data("{}".utf8)),
            ("\(CohereCoreMLModelStore.decoderPackageName)/Manifest.json", Data("{}".utf8)),
            (CohereCoreMLModelStore.embedTokensName, Data(repeating: 1, count: 16)),
            (CohereCoreMLModelStore.embedScalesName, Data(repeating: 2, count: 16)),
            (CohereCoreMLModelStore.ropeCosName, Data(repeating: 3, count: 16)),
            (CohereCoreMLModelStore.ropeSinName, Data(repeating: 4, count: 16)),
            (CohereCoreMLModelStore.melFiltersName, Data(repeating: 5, count: 16)),
            (CohereCoreMLModelStore.tokenizerName, Data("{}".utf8)),
            (CohereCoreMLModelStore.metadataName, Data("{}".utf8)),
            (CohereCoreMLModelStore.licensesName, Data("Apache 2.0".utf8)),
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

        let installed = CohereCoreMLModelStore.installed(in: installedDir, release: release, requiresMarker: true)
        #expect(installed != nil)

        // Verify bad traversal zip is rejected
        let evilZip = makeStoredZip(entries: [("../evil.txt", Data("bad".utf8))])
        let evilURL = root.appendingPathComponent("evil.zip")
        try evilZip.write(to: evilURL)
        #expect(throws: CohereCoreMLInstaller.InstallError.self) {
            try CohereCoreMLInstaller.unpackZip(
                archive: evilURL,
                destination: root.appendingPathComponent("evil-out"),
                roots: CohereCoreMLModelStore.archiveEntries
            )
        }
    }

    @Test func exportedIOSCaptureHandoffTraceConformsToTLASpec() throws {
        struct HandoffTraceStep: Codable {
            struct StateSnapshot: Codable {
                let extensionState: String
                let hostState: String
                let walPersisted: Bool
                let historyPersisted: Bool
                let inserted: Bool
                let killCount: Int
                let cohereAllowedInKeyboard: Bool
                let generation: Int
                let activeJobGen: Int
                let handoffExpired: Bool
                let metalActive: Bool
            }
            let action: String?
            let state: StateSnapshot
        }

        func snapshot(_ m: IOSCaptureHandoffMachine) -> HandoffTraceStep.StateSnapshot {
            HandoffTraceStep.StateSnapshot(
                extensionState: m.extensionState.rawValue,
                hostState: m.hostState.rawValue,
                walPersisted: m.walPersisted,
                historyPersisted: m.historyPersisted,
                inserted: m.inserted,
                killCount: m.killCount,
                cohereAllowedInKeyboard: m.cohereAllowedInKeyboard,
                generation: Int(m.generation),
                activeJobGen: Int(m.activeJobGeneration),
                handoffExpired: m.handoffExpired,
                metalActive: m.metalActive
            )
        }

        var machine = IOSCaptureHandoffMachine()
        var trace: [HandoffTraceStep] = [HandoffTraceStep(action: nil, state: snapshot(machine))]

        func record(_ action: String, _ body: (inout IOSCaptureHandoffMachine) throws -> Void) throws {
            try body(&machine)
            trace.append(HandoffTraceStep(action: action, state: snapshot(machine)))
        }

        try record("StartExtensionRecording") { _ = try $0.startExtensionRecording() }
        try record("JetsamKillExtension") { try $0.markJetsamKilled() }
        try record("RecoverWALInHost") { try $0.recoverWALInHost() }
        try record("HostPersistAndDeliver") { try $0.finishHostPersistAndDeliver(jobGeneration: $0.generation) }
        try record("WarmHost") { try $0.warmHost() }
        try record("ExpireWarmHost") { try $0.expireWarmHost() }
        try record("StartExtensionRecording") { _ = try $0.startExtensionRecording() }
        try record("FinishExtensionRecordingToANE") { try $0.finishExtensionRecordingToANE(jobGeneration: $0.generation) }
        try record("FinishExtensionTranscribeAndPersist") { try $0.finishExtensionTranscribeAndPersist(jobGeneration: $0.generation) }
        try record("InsertTextFromExtension") { try $0.insertTextFromExtension(jobGeneration: $0.generation) }

        let tmpTrace = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-ios-handoff-trace-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: tmpTrace) }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let lines = try trace.map { String(decoding: try encoder.encode($0), as: UTF8.self) }
        try lines.joined(separator: "\n").write(to: tmpTrace, atomically: true, encoding: .utf8)

        let specPath = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Specs/IOSCaptureHandoff.tla")
            .path

        guard FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/everystate") else {
            return
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/everystate")
        proc.arguments = ["conform", "-trace", tmpTrace.path, specPath]
        let errPipe = Pipe()
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()
        let errText = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(proc.terminationStatus == 0, "everystate conform IOSCaptureHandoff failed: \(errText)")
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
