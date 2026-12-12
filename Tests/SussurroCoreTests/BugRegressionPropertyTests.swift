import Foundation
@testable import SussurroCore
import Testing

private struct TraceLine<S: Encodable>: Encodable {
    let state: S
}

struct BugRegressionPropertyTests {
    @Test func keyboardAudioRequiresSignalAndRecoversFromStalls() throws {
        struct Observation: Encodable {
            let phase: KeyboardAudioStream.Phase
            let heard: Bool
        }
        struct Step: Encodable {
            let action: String?
            let state: Observation
        }
        var stream = KeyboardAudioStream()
        var trace = [Step]()
        func record(_ action: String?, heard: Bool) {
            trace.append(Step(action: action, state: Observation(phase: stream.phase, heard: heard)))
        }
        record(nil, heard: false)
        var now = Duration.zero
        var rng = SplitMix64(seed: 20261211)
        for _ in 0..<80 {
            stream.apply(.start, at: now)
            record("Start", heard: false)
            for bad in [[Float](), [.nan], [0.5, .infinity], [0, 0]] {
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
                record("Signal", heard: true)
                now += .milliseconds(1 + rng.nextInt(4498))
                #expect(stream.apply(.samples([0]), at: now) == .display(0))
            }
            switch rng.nextInt(3) {
            case 0:
                now += .milliseconds(4499)
                #expect(stream.apply(.tick, at: now) == .none)
                #expect(stream.apply(.samples([.nan]), at: now) == .none)
                now += .milliseconds(1)
                #expect(stream.apply(.tick, at: now) == .timedOut)
                record("Timeout", heard: false)
                #expect(stream.apply(.tick, at: now) == .none)
            case 1:
                let heard = stream.phase == .listening
                stream.apply(.stop, at: now)
                record("Stop", heard: heard)
                #expect(stream.phase == (heard ? .draining : .idle))
                if heard {
                    #expect(stream.apply(.samples([0]), at: now) == .display(0))
                    stream.apply(.finish, at: now)
                    record("Finish", heard: false)
                }
            default:
                stream.apply(.finish, at: now)
                record("Abort", heard: false)
            }
            #expect(stream.phase == .idle)
            #expect(stream.apply(.samples([0.5]), at: now) == .none)
        }
        try checkTraceConformance(trace, specName: "KeyboardAudioStream")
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

        try checkTraceConformance(machine.trace.map(TraceLine.init), specName: "KeyboardInteraction")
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

        try checkTraceConformance(machine.trace.map(TraceLine.init), specName: "WarmSession")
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
}
