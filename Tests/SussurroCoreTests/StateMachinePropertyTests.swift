import Foundation
import SussurroCore
import Testing

struct StateMachinePropertyTests {
    @Test func lifecycleMachineHoldsAllFormalInvariantsAcrossRandomizedSequences() {
        for seed in 1...40 as ClosedRange<UInt64> {
            var rng = SplitMix64(seed: seed)
            var machine = DictationLifecycleMachine()
            #expect(machine.checkInvariants())

            for _ in 0..<250 {
                let gen = machine.state.generation
                let staleGen = gen > 0 ? gen &- 1 : gen &+ 1
                let useCurrentGen = rng.nextInt(5) != 0
                let targetGen = useCurrentGen ? gen : staleGen

                let roll = rng.nextInt(19)
                let event: DictationLifecycleMachine.Event = switch roll {
                case 0: .startRecording
                case 1: .stopRecordingSilent
                case 2: .stopRecordingSpeech
                case 3: .cancelRecording
                case 4: .startFileTranscribe
                case 5: .launchLivePreview
                case 6: .finishLivePreview(generation: targetGen)
                case 7: .finishTranscribeToPolish(generation: targetGen)
                case 8: .finishTranscribeDirect(generation: targetGen)
                case 9: .finishTranscribeError(generation: targetGen)
                case 10: .finishPolish(generation: targetGen)
                case 11: .startMicTest
                case 12: .stopMicTest
                case 13: .requestEngineReload
                case 14: .completeEngineReload
                case 15: .runDeferredReload
                case 16: .cancelTranscription
                case 17: .finishHistoryOnly(generation: targetGen)
                default: .dismissHUD
                }

                let prevPhase = machine.state.phase
                let prevGen = machine.state.generation
                let effects = machine.send(event)

                #expect(machine.checkInvariants())

                if prevPhase.isBusy && (event == .startRecording || event == .startFileTranscribe) {
                    #expect(effects.isEmpty)
                    #expect(machine.state.generation == prevGen)
                }

                if effects.contains(.persistHistoryAndPaste(generation: targetGen)) {
                    #expect(machine.state.historyPersisted)
                    #expect(machine.state.pasted)
                }
            }
        }
    }

    @Test func pttMachineNeverEmitsStopPTTAfterChordAcrossRandomizedSequences() {
        for seed in 1...40 as ClosedRange<UInt64> {
            var rng = SplitMix64(seed: seed)
            var ptt = PTTStateMachine(
                holdThresholdSeconds: 0.28,
                doubleTapWindowSeconds: 0.36,
                doubleTapEnabled: seed % 2 == 0
            )
            var now = 1.0

            for _ in 0..<250 {
                now += Double(rng.nextInt(60)) / 100.0
                let prevPhase = ptt.phase
                let action: PTTAction

                switch rng.nextInt(4) {
                case 0:
                    action = ptt.handleModifierDown(at: now)
                case 1:
                    action = ptt.handleModifierUp(at: now)
                case 2:
                    action = ptt.handleOtherKeyDown()
                default:
                    ptt.reset()
                    action = .none
                    #expect(ptt.phase == .idle)
                }

                if case .chordedHold = prevPhase {
                    #expect(action != .stopPTT)
                    #expect(action != .startHandsFree)
                }
                if action == .startHandsFree {
                    #expect(ptt.phase == .handsFreeActive)
                }
                if action == .stopHandsFree {
                    #expect(ptt.phase == .idle)
                }
            }
        }
    }

    @Test func exportedLifecycleTraceConformsToTLASpec() throws {
        var machine = DictationLifecycleMachine()
        var trace: [DictationLifecycleMachine.TraceStep] = [
            DictationLifecycleMachine.TraceStep(action: nil, state: machine.state.tlcSnapshot)
        ]

        func step(_ actionName: String, _ event: DictationLifecycleMachine.Event) {
            _ = machine.send(event)
            trace.append(DictationLifecycleMachine.TraceStep(action: actionName, state: machine.state.tlcSnapshot))
        }

        step("RequestEngineReload", .requestEngineReload)
        step("CompleteEngineReload", .completeEngineReload)
        step("StartRecording", .startRecording)
        step("LaunchLivePreview", .launchLivePreview)
        step("FinishLivePreview", .finishLivePreview(generation: machine.state.generation))
        step("RequestEngineReload", .requestEngineReload)
        step("StopRecordingSpeech", .stopRecordingSpeech)
        step("FinishTranscribeToPolish", .finishTranscribeToPolish(generation: machine.state.generation))
        step("FinishPolish", .finishPolish(generation: machine.state.generation))
        step("DismissHUD", .dismissHUD)
        step("RunDeferredReload", .runDeferredReload)
        step("CompleteEngineReload", .completeEngineReload)
        step("StartMicTest", .startMicTest)
        step("StopMicTest", .stopMicTest)
        step("StartFileTranscribe", .startFileTranscribe)
        step("CancelTranscription", .cancelTranscription)
        step("StartFileTranscribe", .startFileTranscribe)
        step("FinishTranscribeDirect", .finishTranscribeDirect(generation: machine.state.generation))
        try checkTraceConformance(trace, specName: "DictationLifecycle")

        machine = DictationLifecycleMachine()
        trace = [.init(action: nil, state: machine.state.tlcSnapshot)]
        step("StartRecording", .startRecording)
        step("StopRecordingSpeech", .stopRecordingSpeech)
        step("FinishHistoryOnly", .finishHistoryOnly(generation: machine.state.generation))
        #expect(machine.state.historyPersisted && !machine.state.pasted)

        try checkTraceConformance(trace, specName: "DictationLifecycle")
    }

    @Test func exportedPTTTraceConformsToTLASpec() throws {
        struct PTTTraceStep: Codable {
            struct StateSnapshot: Codable {
                let phase: String
                let lastAction: String
                let doubleTapEnabled: Bool
            }
            let action: String?
            let state: StateSnapshot
        }

        func phaseName(_ phase: PTTStateMachine.Phase) -> String {
            switch phase {
            case .idle: "idle"
            case .pressing: "pressing"
            case .chordedHold: "chordedHold"
            case .awaitingSecondTap: "awaitingSecondTap"
            case .handsFreeActive: "handsFreeActive"
            case .handsFreeStoppingPress: "handsFreeStoppingPress"
            }
        }
        func actionName(_ action: PTTAction) -> String {
            switch action {
            case .none: "none"
            case .startPTT: "startPTT"
            case .stopPTT: "stopPTT"
            case .cancelPTT: "cancelPTT"
            case .startHandsFree: "startHandsFree"
            case .stopHandsFree: "stopHandsFree"
            }
        }

        var sm = PTTStateMachine(holdThresholdSeconds: 0.28, doubleTapWindowSeconds: 0.36, doubleTapEnabled: true)
        var trace: [PTTTraceStep] = [
            PTTTraceStep(
                action: nil,
                state: .init(phase: phaseName(sm.phase), lastAction: "none", doubleTapEnabled: true)
            )
        ]

        func append(_ tlaAction: String, _ emitted: PTTAction) {
            trace.append(
                PTTTraceStep(
                    action: tlaAction,
                    state: .init(phase: phaseName(sm.phase), lastAction: actionName(emitted), doubleTapEnabled: true)
                )
            )
        }

        append("ModifierDown", sm.handleModifierDown(at: 0.0))
        append("TickTime", .none)
        append("ModifierUp", sm.handleModifierUp(at: 1.0))
        append("ModifierDown", sm.handleModifierDown(at: 2.0))
        append("OtherKeyDown", sm.handleOtherKeyDown())
        append("ModifierUp", sm.handleModifierUp(at: 2.2))
        append("ModifierDown", sm.handleModifierDown(at: 3.0))
        append("ModifierUp", sm.handleModifierUp(at: 3.1))
        append("ModifierDown", sm.handleModifierDown(at: 3.2))
        append("ModifierUp", sm.handleModifierUp(at: 3.3))
        append("ModifierDown", sm.handleModifierDown(at: 5.0))
        append("ModifierUp", sm.handleModifierUp(at: 5.1))

        try checkTraceConformance(trace, specName: "PTTStateMachine")
    }
}
