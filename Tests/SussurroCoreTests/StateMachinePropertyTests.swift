import Foundation
import SussurroCore
import Testing

struct StateMachinePropertyTests {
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

        mutating func nextInt(_ upperBound: Int) -> Int {
            Int(next() % UInt64(upperBound))
        }
    }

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

                let roll = rng.nextInt(18)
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

    private static func resolveEverystateBinary() -> String? {
        let candidates = [
            "/opt/homebrew/bin/everystate",
            "/usr/local/bin/everystate",
        ]
        if let hit = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            return hit
        }
        let which = Process()
        which.executableURL = URL(fileURLWithPath: "/usr/bin/which")
        which.arguments = ["everystate"]
        let pipe = Pipe()
        which.standardOutput = pipe
        try? which.run()
        which.waitUntilExit()
        guard which.terminationStatus == 0 else { return nil }
        let path = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return path.isEmpty ? nil : path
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

        let tmpTrace = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-trace-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: tmpTrace) }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let lines = try trace.map { step -> String in
            let data = try encoder.encode(step)
            return String(decoding: data, as: UTF8.self)
        }
        try lines.joined(separator: "\n").write(to: tmpTrace, atomically: true, encoding: .utf8)

        guard let everystatePath = Self.resolveEverystateBinary() else {
            let required = ProcessInfo.processInfo.environment["SUSSURRO_REQUIRE_EVERYSTATE"] == "1"
            #expect(!required, "everystate binary required in CI but missing")
            return
        }

        let specPath = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Specs/DictationLifecycle.tla")
            .path

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: everystatePath)
        proc.arguments = ["conform", "-trace", tmpTrace.path, specPath]
        let errPipe = Pipe()
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()
        let errText = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(proc.terminationStatus == 0, "everystate conform failed: \(errText)")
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

        let tmpTrace = FileManager.default.temporaryDirectory
            .appendingPathComponent("sussurro-ptt-trace-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: tmpTrace) }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let lines = try trace.map { String(decoding: try encoder.encode($0), as: UTF8.self) }
        try lines.joined(separator: "\n").write(to: tmpTrace, atomically: true, encoding: .utf8)

        guard let everystatePath = Self.resolveEverystateBinary() else {
            let required = ProcessInfo.processInfo.environment["SUSSURRO_REQUIRE_EVERYSTATE"] == "1"
            #expect(!required, "everystate binary required in CI but missing")
            return
        }

        let specPath = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Specs/PTTStateMachine.tla")
            .path

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: everystatePath)
        proc.arguments = ["conform", "-trace", tmpTrace.path, specPath]
        let errPipe = Pipe()
        proc.standardError = errPipe
        try proc.run()
        proc.waitUntilExit()
        let errText = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(proc.terminationStatus == 0, "everystate conform PTT failed: \(errText)")
    }
}
