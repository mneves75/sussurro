import SussurroCore
import Testing

struct KeyboardPlaneTests {
    @Test func contextCannotCancelShiftAndChordedShiftStaysUppercaseUntilRelease() throws {
        struct Step: Encodable {
            let action: String?
            let state: KeyboardPlaneMachine
        }
        var rng = SplitMix64(seed: 0x51F7)
        var machine = KeyboardPlaneMachine()
        var trace = [Step(action: nil, state: machine)]
        // Deterministic auto-cap hold sequences: (1) hold + chord keeps uppercase; (2) tap without typing turns auto-cap off.
        machine.applyContext(uppercase: true)
        trace.append(Step(action: "Context", state: machine))
        machine.shift(doubleTap: false, held: true)
        #expect(machine.plane == .lettersUpper && machine.autoCapHold && machine.held)
        trace.append(Step(action: "Shift", state: machine))
        machine.didTypeCharacter()
        #expect(machine.plane == .lettersUpper && machine.chorded)
        trace.append(Step(action: "TypeKey", state: machine))
        machine.releaseShift()
        #expect(machine.plane == .lettersLower && !machine.manual && !machine.autoCapHold)
        trace.append(Step(action: "ShiftRelease", state: machine))

        machine.applyContext(uppercase: true)
        trace.append(Step(action: "Context", state: machine))
        machine.shift(doubleTap: false, held: true)
        #expect(machine.plane == .lettersUpper && machine.autoCapHold)
        trace.append(Step(action: "Shift", state: machine))
        machine.releaseShift()
        #expect(machine.plane == .lettersLower && machine.manual && !machine.autoCapHold)
        trace.append(Step(action: "ShiftRelease", state: machine))

        for _ in 0..<600 {
            let previous = machine.plane
            let wasHeld = machine.held
            let wasChorded = machine.chorded
            let action: String
            switch rng.nextInt(10) {
            case 0...2:
                let upper = rng.nextInt(2) == 0
                let protected = machine.manual || machine.held || ![.lettersLower, .lettersUpper].contains(previous)
                machine.applyContext(uppercase: upper)
                #expect(machine.plane == (protected ? previous : upper ? .lettersUpper : .lettersLower))
                action = "Context"
            case 3...4:
                machine.didTypeCharacter()
                if wasHeld {
                    #expect(machine.chorded)
                    #expect(machine.plane == previous)
                } else {
                    #expect(!machine.manual)
                    #expect(machine.plane == (previous == .lettersUpper ? .lettersLower : previous))
                }
                action = "TypeKey"
            case 5...6 where previous != .symbols && previous != .numbers:
                let lock = previous != .capsLock && rng.nextInt(2) == 0
                let hold = rng.nextInt(2) == 0
                let wasAutoUpper = !lock && hold && previous == .lettersUpper && !machine.manual
                machine.shift(doubleTap: lock, held: hold)
                #expect((machine.plane == .capsLock) == lock)
                #expect(machine.held == hold)
                #expect(!machine.chorded)
                #expect(machine.autoCapHold == wasAutoUpper)
                if wasAutoUpper { #expect(machine.plane == .lettersUpper) }
                action = lock ? "Lock" : "Shift"
            case 7...8 where wasHeld:
                let wasAutoHold = machine.autoCapHold
                machine.releaseShift()
                #expect(!machine.held)
                #expect(!machine.chorded)
                #expect(!machine.autoCapHold)
                if wasChorded && previous == .lettersUpper {
                    #expect(machine.plane == .lettersLower)
                    #expect(!machine.manual)
                } else if !wasChorded && wasAutoHold {
                    #expect(machine.plane == .lettersLower)
                    #expect(machine.manual)
                }
                action = "ShiftRelease"
            default:
                machine = KeyboardPlaneMachine([.lettersLower, .numbers, .symbols][rng.nextInt(3)])
                action = "Select"
            }
            trace.append(Step(action: action, state: machine))
        }
        #expect(Set(trace.map { $0.state.plane }) == Set(KeyboardPlaneMachine.Plane.allCases))
        #expect(trace.contains { $0.action == "ShiftRelease" })
        #expect(trace.contains { $0.state.autoCapHold })
        try checkTraceConformance(trace, specName: "KeyboardPlane")
    }
}
