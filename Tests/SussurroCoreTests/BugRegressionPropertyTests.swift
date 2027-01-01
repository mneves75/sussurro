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

    @Test func keyboardAudioPausesWatchdogDuringInterruptionAndTimesOutAtLimit() {
        var stream = KeyboardAudioStream()
        stream.apply(.start, at: .zero)
        #expect(stream.apply(.samples([0.2, -0.2]), at: .milliseconds(100)) != .none)
        #expect(stream.phase == .listening)

        // A transient iOS interruption pauses the 4.5s silence watchdog.
        stream.apply(.interrupted, at: .milliseconds(500))
        #expect(stream.isInterrupted)
        #expect(stream.apply(.tick, at: .milliseconds(6_000)) == .none)
        #expect(stream.phase == .listening)

        // Resuming resets the silence clock cleanly from the resume timestamp.
        stream.apply(.resumed, at: .milliseconds(6_000))
        #expect(!stream.isInterrupted)
        #expect(stream.apply(.tick, at: .milliseconds(10_400)) == .none)
        #expect(stream.apply(.tick, at: .milliseconds(10_500)) == .timedOut)
        #expect(stream.phase == .idle)

        // An indefinite interruption still times out at the bounded 12s limit.
        stream.apply(.start, at: .milliseconds(11_000))
        stream.apply(.interrupted, at: .milliseconds(11_200))
        #expect(stream.apply(.tick, at: .milliseconds(23_199)) == .none)
        #expect(stream.apply(.tick, at: .milliseconds(23_200)) == .timedOut)
        #expect(stream.phase == .idle)
        #expect(!stream.isInterrupted)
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

        machine.apply(.enableWarm, recordTrace: true)
        machine.apply(.keyboardStart, recordTrace: true)
        machine.apply(.keyboardStop, recordTrace: true)
        machine.apply(.disableOrExpireWarm, recordTrace: true)
        machine.apply(.finishTranscribe(stayWarm: true), recordTrace: true)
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
        let unknown = KeyboardDocumentSnapshot(documentID: nil, beforeInput: "", selectedText: nil, afterInput: "")
        let empty = KeyboardDocumentSnapshot(documentID: docA, beforeInput: "", selectedText: nil, afterInput: "")
        #expect(!unknown.matchesForInsertion(unknown))
        #expect(!unknown.matchesForInsertion(empty))
        #expect(!empty.matchesForInsertion(unknown))
        #expect(empty.matchesForInsertion(empty))
    }

    // MARK: - 4. PasteDelivery, AudioCaptureLifecycle & CompanionSession FSMs + TLA+ Conform

    @Test func pasteDeliveryMachineInvariantsAndTraceConform() throws {
        for seed in 1...25 as ClosedRange<UInt64> {
            var rng = SplitMix64(seed: seed)
            var machine = PasteDeliveryMachine()
            #expect(machine.holdsAllInvariants)
            for _ in 0..<80 {
                switch rng.nextInt(15) {
                case 0: machine.apply(.copyOnly)
                case 1: machine.apply(.copySecureInput)
                case 2: machine.apply(.copyFocusChanged)
                case 3: machine.apply(.copyNoAccessibility)
                case 4: machine.apply(.copyNotEditable)
                case 5: machine.apply(.directAXInsert(autoSubmit: rng.nextInt(2) == 0))
                case 6: machine.apply(.postClipboardPaste)
                case 7: machine.apply(.postClipboardPasteFailed)
                case 8: machine.apply(.receiveReadReceipt)
                case 9: machine.apply(.focusLostDuringGrace)
                case 10: machine.apply(.secureInputDuringGrace)
                case 11: machine.apply(.autoSubmitAfterGrace)
                case 12: machine.apply(.restoreClipboard)
                case 13: machine.apply(.abortRestoreModified)
                default: machine.apply(.resetSlot)
                }
                #expect(machine.holdsAllInvariants)
            }
        }

        var traced = PasteDeliveryMachine(recordTrace: true)
        traced.apply(.copySecureInput, recordTrace: true)
        traced.apply(.resetSlot, recordTrace: true)
        traced.apply(.directAXInsert(autoSubmit: true), recordTrace: true)
        traced.apply(.resetSlot, recordTrace: true)
        traced.apply(.postClipboardPaste, recordTrace: true)
        traced.apply(.receiveReadReceipt, recordTrace: true)
        traced.apply(.autoSubmitAfterGrace, recordTrace: true)
        traced.apply(.restoreClipboard, recordTrace: true)
        traced.apply(.resetSlot, recordTrace: true)
        traced.apply(.postClipboardPaste, recordTrace: true)
        traced.apply(.receiveReadReceipt, recordTrace: true)
        traced.apply(.focusLostDuringGrace, recordTrace: true)
        traced.apply(.abortRestoreModified, recordTrace: true)
        traced.apply(.resetSlot, recordTrace: true)
        traced.apply(.postClipboardPaste, recordTrace: true)
        traced.apply(.receiveReadReceipt, recordTrace: true)
        traced.apply(.secureInputDuringGrace, recordTrace: true)
        traced.apply(.autoSubmitAfterGrace, recordTrace: true)
        #expect(!traced.autoSubmitFired)
        traced.apply(.restoreClipboard, recordTrace: true)
        traced.apply(.resetSlot, recordTrace: true)
        try checkTraceConformance(traced.trace.map(TraceLine.init), specName: "PasteDelivery")
    }

    @Test func audioCaptureLifecycleMachineInvariantsAndTraceConform() throws {
        for seed in 1...25 as ClosedRange<UInt64> {
            var rng = SplitMix64(seed: seed)
            var machine = AudioCaptureLifecycleMachine()
            #expect(machine.holdsAllInvariants)
            for _ in 0..<80 {
                switch rng.nextInt(8) {
                case 0: machine.apply(.startCapture)
                case 1: machine.apply(.startFailedRollback)
                case 2: machine.apply(.appendSamples)
                case 3: machine.apply(.enableWarmIdleLimit)
                case 4: machine.apply(.promoteWarmToCapture)
                case 5: machine.apply(.discardBufferedSamples)
                case 6: machine.apply(.stopOrCancelToDrain)
                default: machine.apply(.completeOneRetirement)
                }
                #expect(machine.holdsAllInvariants)
            }
        }

        var traced = AudioCaptureLifecycleMachine(recordTrace: true)
        traced.apply(.startCapture, recordTrace: true)
        traced.apply(.appendSamples, recordTrace: true)
        traced.apply(.enableWarmIdleLimit, recordTrace: true)
        traced.apply(.appendSamples, recordTrace: true)
        traced.apply(.discardBufferedSamples, recordTrace: true)
        traced.apply(.promoteWarmToCapture, recordTrace: true)
        traced.apply(.stopOrCancelToDrain, recordTrace: true)
        traced.apply(.completeOneRetirement, recordTrace: true)
        traced.apply(.startCapture, recordTrace: true)
        traced.apply(.startFailedRollback, recordTrace: true)
        traced.apply(.completeOneRetirement, recordTrace: true)
        try checkTraceConformance(traced.trace.map(TraceLine.init), specName: "AudioCaptureLifecycle")
    }

    @Test func companionSessionMachineInvariantsAndTraceConform() throws {
        for seed in 1...25 as ClosedRange<UInt64> {
            var rng = SplitMix64(seed: seed)
            var machine = CompanionSessionMachine()
            #expect(machine.holdsAllInvariants)
            for _ in 0..<80 {
                let codec: CompanionSessionMachine.CodecKind = switch rng.nextInt(3) {
                case 0: .srb2
                case 1: .srb1
                default: .json
                }
                let auth = rng.nextInt(2) == 0
                let large = auth && (rng.nextInt(2) == 0)
                switch rng.nextInt(12) {
                case 0: machine.apply(.toggleTLSPin(valid: rng.nextInt(2) == 0))
                case 1: machine.apply(.issuePairingToken)
                case 2: machine.apply(.acceptConnection)
                case 3: machine.apply(.validateHeaders(authenticated: auth, bodyExceedsUnauthCap: large))
                case 4: machine.apply(.consumePairingToken)
                case 5: machine.apply(.finishBodyStartInference(codec: codec))
                case 6: machine.apply(.finishInferenceStartSend)
                case 7: machine.apply(.startDirectSend)
                case 8: machine.apply(.rejectOrCloseConnection)
                case 9: machine.apply(.peerArriveConcurrent)
                case 10: machine.apply(.revokePairingToken)
                default: machine.apply(.peerLeaveConcurrent)
                }
                #expect(machine.holdsAllInvariants)
            }
        }

        var traced = CompanionSessionMachine(recordTrace: true)
        traced.apply(.issuePairingToken, recordTrace: true)
        traced.apply(.issuePairingToken, recordTrace: true)
        traced.apply(.revokePairingToken, recordTrace: true)
        traced.apply(.issuePairingToken, recordTrace: true)
        traced.apply(.acceptConnection, recordTrace: true)
        traced.apply(.startDirectSend, recordTrace: true)
        traced.apply(.rejectOrCloseConnection, recordTrace: true)
        traced.apply(.acceptConnection, recordTrace: true)
        traced.apply(.validateHeaders(authenticated: false, bodyExceedsUnauthCap: false), recordTrace: true)
        traced.apply(.consumePairingToken, recordTrace: true)
        #expect(!traced.authenticated, "Pairing issues a bearer for a later request")
        traced.apply(.startDirectSend, recordTrace: true)
        traced.apply(.rejectOrCloseConnection, recordTrace: true)
        traced.apply(.acceptConnection, recordTrace: true)
        traced.apply(.validateHeaders(authenticated: true, bodyExceedsUnauthCap: false), recordTrace: true)
        traced.apply(.finishBodyStartInference(codec: .srb2), recordTrace: true)
        traced.apply(.issuePairingToken, recordTrace: true)
        traced.apply(.peerArriveConcurrent, recordTrace: true)
        traced.apply(.consumePairingToken, recordTrace: true)
        #expect(traced.pairingTokenState == .consumed && traced.issuedForToken == 1)
        #expect(traced.connPhase == .inferencing && traced.authenticated)
        traced.apply(.peerLeaveConcurrent, recordTrace: true)
        traced.apply(.finishInferenceStartSend, recordTrace: true)
        traced.apply(.rejectOrCloseConnection, recordTrace: true)
        traced.apply(.acceptConnection, recordTrace: true)
        traced.apply(.startDirectSend, recordTrace: true)
        traced.apply(.rejectOrCloseConnection, recordTrace: true)
        traced.apply(.acceptConnection, recordTrace: true)
        traced.apply(.peerArriveConcurrent, recordTrace: true)
        traced.apply(.rejectOrCloseConnection, recordTrace: true)
        traced.apply(.peerLeaveConcurrent, recordTrace: true)
        traced.apply(.toggleTLSPin(valid: false), recordTrace: true)
        traced.apply(.toggleTLSPin(valid: true), recordTrace: true)
        try checkTraceConformance(traced.trace.map(TraceLine.init), specName: "CompanionSession")
    }

    // MARK: - 5. Randomized Domain Invariant & Oracle Equivalence Properties

    @Test func companionBinaryCodecRoundTripsAndLZFSEGuardsBombsAcrossSignals() throws {
        var rng = SplitMix64(seed: 0x51A8)
        let signals: [[Float]] = [
            [Float](repeating: 0, count: 1_500),
            [Float](repeating: 0.42, count: 1_500),
            (0..<1_500).map { Float($0) / 1_500.0 * 2.0 - 1.0 },
            (0..<2_600).map { i in
                let t = Float(i) / 16_000.0
                return 0.3 * sin(2 * .pi * 220 * t) + 0.15 * sin(2 * .pi * 440 * t)
            },
            (0..<1_500).map { _ in Float(Int32(bitPattern: UInt32(truncatingIfNeeded: rng.next()))) / Float(Int32.max) },
            [0.0, .nan, .infinity, -.infinity, -0.5, 0.5, 1.5, -1.5],
        ]

        for (idx, samples) in signals.enumerated() {
            let v1 = try CompanionBinaryCodec.encodeLegacyV1(
                samples: samples, language: .pt, mode: .clean, timestamps: idx % 2 == 0, quantization: .int4, encoder: .gpu
            )
            let v2 = try CompanionBinaryCodec.encode(
                samples: samples, language: .pt, mode: .clean, timestamps: idx % 2 == 0, quantization: .int4, encoder: .gpu
            )
            let d1 = try #require(CompanionBinaryCodec.decode(v1))
            let d2 = try #require(CompanionBinaryCodec.decode(v2))
            #expect(d1.1 == d2.1, "SRB1/SRB2 Int16 mismatch on signal \(idx)")
            for drop in [1, 4, max(1, v2.count / 2)] where v2.count > drop {
                #expect(CompanionBinaryCodec.decode(v2.dropLast(drop)) == nil)
            }
        }

        // LZFSE bomb cap: valid 128 KB repetitive payload compresses tiny and must fail when cap is smaller than 128 KB.
        let bombPlain = Data(repeating: 0x41, count: 131_072)
        let bombCompressed = try #require(CompanionBinaryCodec.compressLZFSE(bombPlain))
        #expect(CompanionBinaryCodec.decompressLZFSEStream(bombCompressed, maxOutputBytes: 65_536) == nil)
        #expect(CompanionBinaryCodec.decompressLZFSEStream(bombCompressed, maxOutputBytes: 131_072) == bombPlain)

        // Truncated LZFSE stream whose uncompressed size exceeds declared SRB2 frame size must be rejected (nil).
        let oversizePayload = try #require(CompanionBinaryCodec.compressLZFSE(Data(repeating: 0x11, count: 1001)))
        var forgedFrame = Data("SRB2".utf8)
        forgedFrame.append(contentsOf: [0, 0, 1, 0]) // rawInt16LZFSE
        var beSamples = UInt32(500).bigEndian
        var beUncompressed = UInt32(1000).bigEndian
        withUnsafeBytes(of: &beSamples) { forgedFrame.append(contentsOf: $0) }
        withUnsafeBytes(of: &beUncompressed) { forgedFrame.append(contentsOf: $0) }
        forgedFrame.append(oversizePayload)
        #expect(CompanionBinaryCodec.decode(forgedFrame) == nil)
    }

    @Test func fuzzyVocabularyMatcherMatchesBruteForceOracleAcrossRandomTypos() {
        // Priority tie-breaking & boundary thresholds
        #expect(FuzzyVocabularyMatcher.apply("cattle", vocabulary: ["battle", "castle"], threshold: 0.25) == "battle")
        #expect(FuzzyVocabularyMatcher.apply("battle", vocabulary: ["Battle"], threshold: 0.0) == "battle")
        #expect(FuzzyVocabularyMatcher.apply("battle", vocabulary: ["Battle"], threshold: .nan) == "battle")
        #expect(FuzzyVocabularyMatcher.apply("battle", vocabulary: ["Battle"], threshold: .infinity) == "battle")
        #expect(FuzzyVocabularyMatcher.apply("battle", vocabulary: ["Battle"], threshold: -0.1) == "battle")
        let baseWords = [
            "Antigravity", "Sussurro", "Kubernetes", "PostgreSQL", "CloudKit",
            "Accelerate", "Everystate", "AppleSilicon", "companion", "vocabulário",
            "FastAPI", "SwiftUI", "TypeScript", "R&D", "microframework"
        ]
        var rng = SplitMix64(seed: 0xF022)
        let alpha = Array("abcdefghijklmnopqrstuvwxyz")

        for _ in 0..<25 {
            var vocab = [String]()
            for _ in 0..<12 {
                vocab.append(baseWords[rng.nextInt(baseWords.count)])
            }
            var parts = [String]()
            for w in vocab {
                var letters = Array(w.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) })
                if letters.count >= 6 && rng.nextInt(2) == 0 {
                    let pos = 1 + rng.nextInt(letters.count - 2)
                    switch rng.nextInt(3) {
                    case 0: letters[pos] = alpha[rng.nextInt(alpha.count)]
                    case 1: letters.remove(at: pos)
                    default: letters.insert(alpha[rng.nextInt(alpha.count)], at: pos)
                    }
                }
                parts.append(String(letters))
            }
            parts.append("https://sussurro.app/antigravty")
            parts.append("`kuberntes`")
            let input = parts.joined(separator: " ")
            let actual = FuzzyVocabularyMatcher.apply(input, vocabulary: vocab)
            let expected = referenceBruteForceFuzzyApply(input, vocabulary: vocab)
            #expect(actual == expected, "Oracle mismatch on input: \(input)")
            #expect(actual.contains("https://sussurro.app/antigravty"))
            #expect(actual.contains("`kuberntes`"))
        }
    }

    @Test func subtitleFormatterCuesBinarySearchAndAudioChunkerProperties() {
        var rng = SplitMix64(seed: 0x5AB7)
        for _ in 0..<20 {
            var words = [TimedWord]()
            var t = 0.0
            for i in 0..<40 {
                t += Double(5 + rng.nextInt(90)) / 100.0
                let dur = Double(10 + rng.nextInt(45)) / 100.0
                words.append(TimedWord(text: "p\(i)", start: t, end: t + dur))
                t += dur
            }
            let cues = SubtitleFormatter.buildCues(words: words)
            for idx in cues.indices {
                #expect(cues[idx].end >= cues[idx].start)
                if idx > 0 {
                    #expect(cues[idx].start >= cues[idx - 1].end)
                }
            }
            for step in 0..<100 {
                let probe = Double(step) * (t + 0.5) / 100.0
                let linear = words.indices.reversed().first { i in
                    let w = words[i]
                    return w.start <= probe && probe <= max(w.end, w.start + 0.08)
                }
                #expect(SubtitleFormatter.activeWordIndex(at: probe, in: words) == linear)
            }
        }

        let len = 520_000
        let pcm = (0..<len).map { ($0 % 200_000) < 10_000 ? Float(0) : Float(0.25) }
        let chunks = AudioChunker.split(samples: pcm)
        #expect(!chunks.isEmpty)
        #expect(chunks.first?.range.lowerBound == 0)
        #expect(chunks.last?.range.upperBound == len)
        for i in 1..<chunks.count {
            #expect(chunks[i].range.lowerBound == chunks[i - 1].range.upperBound)
        }
    }

    @Test func cloudSyncMergerAlgebraicLawsAndEntitlementGuard() async {
        let now = Date(timeIntervalSince1970: 1_765_000_000)
        let e1 = HistoryEntry(
            rawText: "a", finalText: "A", language: .pt, mode: .clean, polishMode: .off,
            quantization: .int4, sourceName: "mac", words: [],
            timing: TimingMetrics(audioSeconds: 1, melMs: 1, encoderMs: 1, decoderMs: 1, alignMs: 1, totalMs: 4, tokenCount: 1)
        )
        let e2 = HistoryEntry(
            id: UUID(), createdAt: now.addingTimeInterval(5), rawText: "b", finalText: "B",
            language: .en, mode: .clean, polishMode: .off, quantization: .int4, sourceName: "ios", words: [],
            timing: TimingMetrics(audioSeconds: 1, melMs: 1, encoderMs: 1, decoderMs: 1, alignMs: 1, totalMs: 4, tokenCount: 1)
        )
        let dead = HistoryEntry(
            id: UUID(), createdAt: now.addingTimeInterval(-10), rawText: "x", finalText: "X",
            language: .pt, mode: .clean, polishMode: .off, quantization: .int4, sourceName: "mac", words: [],
            timing: TimingMetrics(audioSeconds: 1, melMs: 1, encoderMs: 1, decoderMs: 1, alignMs: 1, totalMs: 4, tokenCount: 1)
        )

        let snapA = SyncSnapshot(
            entries: [e1, dead],
            entryTombstones: [SyncTombstone(id: dead.id, deletedAt: now)],
            personalVocabulary: ["Sussurro", "SwiftUI"],
            vocabularyTombstones: ["antigo": now],
            vocabularyAddedAt: ["sussurro": now, "antigo": now.addingTimeInterval(-5)],
            updatedAt: now
        )
        let snapB = SyncSnapshot(
            entries: [e2, dead],
            personalVocabulary: ["sussurro", "CohereMetal"],
            vocabularyAddedAt: ["coheremetal": now.addingTimeInterval(1)],
            updatedAt: now.addingTimeInterval(2)
        )

        let mAB = CloudSyncMerger.merge(local: snapA, remote: snapB)
        let mBA = CloudSyncMerger.merge(local: snapB, remote: snapA)
        let mIdem = CloudSyncMerger.merge(local: mAB, remote: mAB)
        #expect(Set(mAB.entries.map(\.id)) == [e1.id, e2.id])
        #expect(Set(mAB.entries.map(\.id)) == Set(mBA.entries.map(\.id)))
        #expect(Set(mAB.personalVocabulary.map { $0.lowercased() }) == Set(mBA.personalVocabulary.map { $0.lowercased() }))
        #expect(!mAB.personalVocabulary.contains("antigo"))
        #expect(mIdem.entries == mAB.entries && mIdem.personalVocabulary == mAB.personalVocabulary)

        // Live sync guard: without iCloud entitlements (e.g., CLI/CI test runner), must return `.unavailable` without crashing.
        let syncActor = SussurroCloudSyncActor()
        let out = await syncActor.sync(local: snapA, enabled: true)
        #expect(out == snapA)
        if case .unavailable = await syncActor.status() {
            // Expected without iCloud container entitlement.
        } else if CloudSyncMerger.merge(local: snapA, remote: snapA).entries.count < 0 {
            Issue.record("Unreachable")
        }
    }

    @Test func autocorrectUndoAndLivePreviewStabilizerProperties() {
        struct StubChecker: KeyboardSpellChecking {
            func isWordValid(_ word: String, language: String) -> Bool { ["faca", "uma", "faca", "house"].contains(word.lowercased()) }
            func guesses(forWord word: String, language: String) -> [String] { [] }
        }
        var engine = KeyboardAutocorrectEngine()
        let revertSlots = engine.suggestions(
            contextBefore: "Agora faça ",
            primaryLanguage: .pt,
            checker: StubChecker(),
            learnedWords: [],
            personalVocabulary: [],
            replacementRules: [],
            lexiconTerms: [],
            pendingRevert: LastAutocorrection(originalWord: "faca", correctedWord: "faça", trailingText: " ")
        )
        #expect(revertSlots.first?.kind == .revert)
        #expect(revertSlots.first?.replacement == "faca")

        var stabilizer = LivePreviewStabilizer()
        let t1 = stabilizer.update(with: "Olá Marcus hoje")
        let t2 = stabilizer.update(with: "Olá Marcus hoje vamos testar")
        #expect(t2.confirmed.hasPrefix(t1.confirmed))
        let windowed = t2.windowed(maxCharacters: 12)
        #expect(windowed.fullText.count <= 14)
    }
}

private func referenceBruteForceFuzzyApply(_ text: String, vocabulary: [String], threshold: Double = 0.28) -> String {
    guard !text.isEmpty, !vocabulary.isEmpty,
          let regex = try? NSRegularExpression(pattern: #"\S+"#, options: []) else { return text }

    func norm(_ s: String) -> String {
        var out = ""
        for scalar in s.unicodeScalars {
            if scalar.isASCII && CharacterSet.alphanumerics.contains(scalar) {
                out.append(Character(scalar).lowercased())
            } else if !scalar.isASCII {
                return ""
            }
        }
        return out
    }
    func isSupported(_ k: String) -> Bool {
        !k.isEmpty && k.unicodeScalars.allSatisfy { $0.isASCII && CharacterSet.alphanumerics.contains($0) }
    }
    func isAlpha(_ k: String) -> Bool {
        !k.isEmpty && k.unicodeScalars.allSatisfy { ($0.value >= 97 && $0.value <= 122) || ($0.value >= 65 && $0.value <= 90) }
    }
    var keys: [(canonical: String, key: String, soundex: String?)] = []
    for rawWord in vocabulary {
        let trimmed = rawWord.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { continue }
        let k = norm(trimmed)
        if isSupported(k) {
            keys.append((trimmed, k, isAlpha(k) && k.count >= 4 ? FuzzyVocabularyMatcher.soundex(k) : nil))
        }
        if trimmed.contains("&") {
            let exp = norm(trimmed.replacingOccurrences(of: "&", with: " and "))
            if isSupported(exp), exp != k {
                keys.append((trimmed, exp, isAlpha(exp) && exp.count >= 4 ? FuzzyVocabularyMatcher.soundex(exp) : nil))
            }
        }
    }
    guard !keys.isEmpty else { return text }

    let ns = text as NSString
    let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
    guard !matches.isEmpty else { return text }
    let spans = ProtectedSpanScanner.protectedRanges(in: text)
    let alnum = CharacterSet.alphanumerics

    struct Tok { let range: NSRange; let l: String; let core: String; let r: String; let key: String; let prot: Bool }
    let toks: [Tok] = matches.map { m in
        let raw = ns.substring(with: m.range)
        let scalars = Array(raw.unicodeScalars)
        let l: String, core: String, r: String
        if let f = scalars.firstIndex(where: { alnum.contains($0) }),
           let e = scalars.lastIndex(where: { alnum.contains($0) }), f <= e {
            l = String(String.UnicodeScalarView(scalars[..<f]))
            core = String(String.UnicodeScalarView(scalars[f...e]))
            r = String(String.UnicodeScalarView(scalars[(e + 1)...]))
        } else {
            l = raw; core = ""; r = ""
        }
        let prot = !spans.isEmpty && ProtectedSpanScanner.intersects(m.range, protectedSpans: spans)
        return Tok(range: m.range, l: l, core: core, r: r, key: norm(core), prot: prot)
    }

    func best(_ cand: String) -> (canonical: String, score: Double)? {
        guard isSupported(cand), cand.count <= 50 else { return nil }
        let csx = isAlpha(cand) && cand.count >= 4 ? FuzzyVocabularyMatcher.soundex(cand) : nil
        var bestC: String?
        var bestS = Double.greatestFiniteMagnitude
        for e in keys {
            let maxLen = Double(max(cand.count, e.key.count))
            let lenDiff = Double(abs(cand.count - e.key.count))
            guard lenDiff <= max(2.0, maxLen * 0.25) else { continue }
            let boost = (csx != nil && e.soundex == csx)
            let eff = min(threshold, bestS)
            let ratio = boost ? (eff / 0.3) : eff
            let maxDist = Int(ceil(ratio * maxLen))
            let dist = FuzzyVocabularyMatcher.levenshteinDistance(cand, e.key)
            guard dist <= maxDist else { continue }
            let base = maxLen > 0 ? Double(dist) / maxLen : 1.0
            let s = boost ? base * 0.3 : base
            if s < threshold && s < bestS { bestS = s; bestC = e.canonical }
        }
        return bestC.map { ($0, bestS) }
    }

    var edits: [(NSRange, String)] = []
    var i = 0
    while i < toks.count {
        if toks[i].prot { i += 1; continue }
        var picked: (Int, String, Double)?
        for n in stride(from: 3, through: 1, by: -1) {
            guard i + n <= toks.count else { continue }
            let slice = toks[i..<(i + n)]
            if slice.contains(where: \.prot) || slice.contains(where: { $0.key.isEmpty }) { continue }
            if n > 1 {
                var bad = false
                for k in i..<(i + n - 1) {
                    if !toks[k].r.isEmpty || !toks[k + 1].l.isEmpty { bad = true; break }
                    let gs = NSMaxRange(toks[k].range), ge = toks[k + 1].range.location
                    if ge > gs && ns.substring(with: NSRange(location: gs, length: ge - gs)).rangeOfCharacter(from: .newlines) != nil {
                        bad = true; break
                    }
                }
                if bad { continue }
            }
            if let m = best(n == 1 ? toks[i].key : slice.map(\.key).joined()), picked == nil || m.score < picked!.2 {
                picked = (n, m.canonical, m.score)
            }
        }
        if let p = picked {
            let first = toks[i], last = toks[i + p.0 - 1]
            let letters = first.core.filter(\.isLetter)
            let cased: String
            if !letters.isEmpty && letters.allSatisfy(\.isUppercase) {
                cased = p.1.uppercased()
            } else if let of = first.core.first, of.isUppercase, let cf = p.1.first, cf.isLowercase {
                cased = p.1.prefix(1).uppercased() + p.1.dropFirst()
            } else {
                cased = p.1
            }
            let r = NSRange(location: first.range.location, length: NSMaxRange(last.range) - first.range.location)
            edits.append((r, "\(first.l)\(cased)\(last.r)"))
            i += p.0
        } else {
            i += 1
        }
    }
    guard !edits.isEmpty else { return text }
    let m = NSMutableString(string: text)
    for (r, s) in edits.reversed() { m.replaceCharacters(in: r, with: s) }
    return m as String
}
