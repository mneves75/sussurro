import Foundation
@testable import SussurroCore
import Testing

private struct TraceLine<S: Encodable>: Encodable {
    let state: S
}

struct BugRegressionPropertyTests {
    private struct SplitMix64 {
        var state: UInt64

        init(seed: UInt64) { self.state = seed }

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        mutating func nextInt(_ upper: Int) -> Int { Int(next() % UInt64(upper)) }
    }

    @Test func keyboardAudioRequiresSignalAndRecoversFromStalls() throws {
        struct Observation: Encodable {
            let phase: KeyboardAudioStream.Phase
            let heard: Bool
        }
        var stream = KeyboardAudioStream()
        var trace = [Observation(phase: .idle, heard: false)]
        var now = Duration.zero
        var rng = SplitMix64(seed: 20261211)
        for _ in 0..<80 {
            stream.apply(.start, at: now)
            trace.append(Observation(phase: stream.phase, heard: false))
            for bad in [[Float](), [.nan], [.infinity], [0, 0]] {
                #expect(stream.apply(.samples(bad), at: now) == .none)
                #expect(stream.phase == .starting)
            }
            if rng.nextInt(3) != 0 {
                let amplitude = Float(1 + rng.nextInt(32767)) / 32768
                let signal = [Float](repeating: amplitude, count: 1 + rng.nextInt(128))
                guard case let .display(level) = stream.apply(.samples(signal), at: now) else {
                    Issue.record("First audio lost")
                    return
                }
                #expect((0...1).contains(level) && level > 0)
                #expect(stream.phase == .listening)
                trace.append(Observation(phase: stream.phase, heard: true))
                #expect(stream.apply(.samples([0]), at: now) == .display(0))
            }
            if rng.nextInt(2) == 0 {
                now += .milliseconds(4499)
                #expect(stream.apply(.tick, at: now) == .none)
                now += .milliseconds(1)
                #expect(stream.apply(.tick, at: now) == .timedOut)
                #expect(stream.apply(.tick, at: now) == .none)
            } else {
                let heard = stream.phase == .listening
                stream.apply(.stop, at: now)
                trace.append(Observation(phase: stream.phase, heard: heard))
                #expect(stream.phase == (heard ? .draining : .idle))
                stream.apply(.finish, at: now)
            }
            #expect(stream.phase == .idle)
            #expect(stream.apply(.samples([0.5]), at: now) == .none)
            trace.append(Observation(phase: stream.phase, heard: false))
        }
        try checkTraceConformance(observations: trace, specName: "KeyboardAudioStream")
    }

    // MARK: - 1. KeyboardInteractionMachine Properties & TLA+ Trace Conformance

    @Test func keyboardInteractionMachineHoldsAllInvariantsAcross1000RandomSteps() {
        for seed in 1...20 as ClosedRange<UInt64> {
            var rng = SplitMix64(seed: seed)
            var machine = KeyboardInteractionMachine(
                hasFullAccess: rng.nextInt(2) == 0,
                availableMemOK: rng.nextInt(2) == 0,
                warmHostActive: rng.nextInt(2) == 0
            )
            #expect(machine.holdsAllInvariants)

            for _ in 0..<60 {
                switch rng.nextInt(12) {
                case 0:
                    machine.apply(.updateEnv(
                        hasFullAccess: rng.nextInt(2) == 0,
                        availableMemOK: rng.nextInt(2) == 0,
                        warmHostActive: rng.nextInt(2) == 0
                    ))
                case 1: machine.apply(.hexTouchDown)
                case 2: machine.apply(.hexSlidePastThreshold)
                case 3: machine.apply(.closeStyleMenu)
                case 4: machine.apply(.hexHoldFired)
                case 5: machine.apply(.hexTapReleased)
                case 6: machine.apply(.firstAudioChunkArrived)
                case 7: machine.apply(.stopDictation)
                case 8: machine.apply(.cancel)
                case 9: machine.apply(.transcriptionSucceeded(persistedBeforeInsert: rng.nextInt(4) != 0))
                case 10: machine.apply(.transcriptionFailed)
                default: machine.apply(.clearUndoOrDismissHint)
                }
                #expect(machine.holdsAllInvariants)
            }
        }
    }

    @Test func exportedKeyboardInteractionTraceConformsToTLASpec() throws {
        var machine = KeyboardInteractionMachine(
            hasFullAccess: false,
            availableMemOK: true,
            warmHostActive: false,
            recordTrace: true
        )
        // Denied Full Access -> hint -> dismiss -> enable Full Access -> slide menu -> close -> capture -> persist -> undo
        machine.apply(.hexTouchDown, recordTrace: true)
        machine.apply(.hexTapReleased, recordTrace: true)
        #expect(machine.state == .fullAccessHint)

        machine.apply(.updateEnv(hasFullAccess: true, availableMemOK: true, warmHostActive: false), recordTrace: true)
        machine.apply(.clearUndoOrDismissHint, recordTrace: true)
        machine.apply(.hexTouchDown, recordTrace: true)
        machine.apply(.hexSlidePastThreshold, recordTrace: true)
        #expect(machine.state == .styleMenu)
        #expect(!machine.micOpen)

        machine.apply(.closeStyleMenu, recordTrace: true)
        machine.apply(.hexTouchDown, recordTrace: true)
        machine.apply(.hexHoldFired, recordTrace: true)
        machine.apply(.firstAudioChunkArrived, recordTrace: true)
        machine.apply(.stopDictation, recordTrace: true)
        machine.apply(.transcriptionSucceeded(persistedBeforeInsert: true), recordTrace: true)
        #expect(machine.state == .undoReady)
        machine.apply(.clearUndoOrDismissHint, recordTrace: true)

        try checkTraceConformance(observations: machine.trace, specName: "KeyboardInteraction")
    }

    // MARK: - 2. WarmSessionMachine AirPods Safety Properties & TLA+ Trace Conformance

    @Test func warmSessionMachineHoldsAirPodsInvariantsAcross1000RandomSteps() {
        for seed in 1...20 as ClosedRange<UInt64> {
            var rng = SplitMix64(seed: seed)
            var machine = WarmSessionMachine(micAuthorized: rng.nextInt(2) == 0)
            #expect(machine.holdsAllInvariants)

            for _ in 0..<60 {
                switch rng.nextInt(7) {
                case 0: machine.apply(.updateMicAuthorization(rng.nextInt(2) == 0))
                case 1: machine.apply(.enableWarm)
                case 2: machine.apply(.disableOrExpireWarm)
                case 3: machine.apply(.keyboardStart)
                case 4: machine.apply(.keyboardStop)
                case 5: machine.apply(.keyboardCancel)
                default: machine.apply(.finishTranscribe(stayWarm: rng.nextInt(2) == 0))
                }
                #expect(machine.holdsAllInvariants)
            }
        }
    }

    @Test func exportedWarmSessionTraceConformsToTLASpec() throws {
        var machine = WarmSessionMachine(micAuthorized: false, recordTrace: true)
        machine.apply(.enableWarm, recordTrace: true)
        #expect(machine.state == .off && !machine.audioEngineOpen)

        machine.apply(.updateMicAuthorization(true), recordTrace: true)
        machine.apply(.enableWarm, recordTrace: true)
        machine.apply(.keyboardStart, recordTrace: true)
        machine.apply(.keyboardStop, recordTrace: true)
        machine.apply(.finishTranscribe(stayWarm: true), recordTrace: true)
        machine.apply(.disableOrExpireWarm, recordTrace: true)
        #expect(machine.state == .off && !machine.audioEngineOpen)

        try checkTraceConformance(observations: machine.trace, specName: "WarmSession")
    }

    // MARK: - 3. Regressions for Every Diagnosed Bug

    @Test func appSettingsRoundTripPreservesLocalOpenAIAPIPort() throws {
        // Guards CodingKeys regression where `localOpenAIAPIPort` had a decode typo.
        var settings = AppSettings()
        settings.localOpenAIAPIEnabled = true
        settings.localOpenAIAPIPort = 9191
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(decoded.localOpenAIAPIEnabled == true)
        #expect(decoded.localOpenAIAPIPort == 9191)
    }

    @Test func dictationStyleFormatterSignatureNeverDuplicatesAndProseRemainsIntact() {
        let sig = "-- Sussurro"
        let opts = DictationFormattingOptions(style: .polished, formatLists: true, spokenPunctuation: true, signature: sig)
        let once = DictationStyleFormatter.format("The first time I visited the second floor it worked period", options: opts, language: .en)
        #expect(!once.contains("1."))
        let twice = DictationStyleFormatter.format(once, options: opts, language: .en)
        let count = twice.components(separatedBy: sig).count - 1
        #expect(count == 1)
    }

    @Test func loadGuardTwoStrikePropertyAcrossInterleavedLaunches() {
        let suite = "dev.mneves.Sussurro.regression.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        var rng = SplitMix64(seed: 42)
        let loadGuard = LoadGuard(modelKey: "cohereCoreML", suiteName: suite)
        var simulatedCrashes = 0
        for _ in 0..<50 {
            loadGuard.beginAttempt()
            let crashes = rng.nextInt(2) == 0
            if crashes {
                loadGuard.noteLaunch()
                simulatedCrashes += 1
            } else {
                loadGuard.endAttempt(succeeded: true)
                simulatedCrashes = 0
            }
            #expect(loadGuard.isCircuitOpen == (simulatedCrashes >= 2))
        }
    }

    @Test func keyboardSetupStatusMarksAddedFromAppleKeyboardsOrPresenceReport() {
        #expect(!KeyboardSetupStatus.isKeyboardAdded(
            appleKeyboards: ["pt_BR@sw=QWERTY;hw=Automatic", "emoji@hw=Emoji"],
            activeInputModeDescriptions: ["<UIKeyboardInputMode: 0x1234>"],
            presence: nil,
            fullAccessConfirmed: false
        ))

        #expect(KeyboardSetupStatus.isKeyboardAdded(
            appleKeyboards: ["pt_BR@sw=QWERTY", "dev.mneves.Sussurro.ios.keyboard"],
            activeInputModeDescriptions: ["<UIKeyboardInputMode: 0x1234>"],
            presence: nil,
            fullAccessConfirmed: false
        ))

        let livePresence = KeyboardPresenceReport(
            hasFullAccess: true,
            isVisible: true,
            processStartTime: 100,
            successfulDictationCount: 0
        )
        #expect(KeyboardSetupStatus.isKeyboardAdded(
            appleKeyboards: ["pt_BR@sw=QWERTY"],
            activeInputModeDescriptions: ["<UIKeyboardInputMode: 0x1234>"],
            presence: livePresence,
            fullAccessConfirmed: true
        ))
    }

    @Test func keyboardDocumentSnapshotRejectsMovedCursorOrChangedDocument() {
        let docA = UUID()
        let docB = UUID()
        let initial = KeyboardDocumentSnapshot(
            documentID: docA,
            beforeInput: "Olá Marcus, ",
            selectedText: "",
            afterInput: ""
        )
        #expect(initial.matchesForInsertion(initial))

        let cursorMoved = KeyboardDocumentSnapshot(
            documentID: docA,
            beforeInput: "Olá Marcus, tudo bem?",
            selectedText: "",
            afterInput: ""
        )
        #expect(!initial.matchesForInsertion(cursorMoved))

        let switchedField = KeyboardDocumentSnapshot(
            documentID: docB,
            beforeInput: "Olá Marcus, ",
            selectedText: "",
            afterInput: ""
        )
        #expect(!initial.matchesForInsertion(switchedField))
    }

    // MARK: - TLA Trace Conformance Runner

    private func checkTraceConformance<T: Encodable>(observations: [T], specName: String) throws {
        guard let everystateURL = findEverystateExecutable() else {
            Issue.record("everystate binary not found for conformance check")
            return
        }
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let specPath = repoRoot.appendingPathComponent("Specs/\(specName).tla").path
        let traceURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-trace-\(specName)-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: traceURL) }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let lines = try observations.map { obs in
            String(decoding: try encoder.encode(TraceLine(state: obs)), as: UTF8.self)
        }
        try (lines.joined(separator: "\n") + "\n").write(to: traceURL, atomically: true, encoding: .utf8)

        let proc = Process()
        proc.executableURL = everystateURL
        proc.arguments = ["conform", "-trace", traceURL.path, specPath]
        let pipe = Pipe()
        proc.standardError = pipe
        proc.standardOutput = pipe
        try proc.run()
        proc.waitUntilExit()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(proc.terminationStatus == 0, "everystate conform \(specName) failed: \(output)")
    }

    private func findEverystateExecutable() -> URL? {
        let candidates = [
            "/opt/homebrew/bin/everystate",
            "/usr/local/bin/everystate",
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cargo/bin/everystate").path,
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }
}
