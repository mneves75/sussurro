import SussurroCore
import Testing

struct KeyboardPlaneTests {
    @Test func contextCannotCancelShiftOrChangeLayers() throws {
        struct Step: Encodable {
            let action: String?
            let state: KeyboardPlaneMachine
        }
        var rng = SplitMix64(seed: 0x51F7)
        var machine = KeyboardPlaneMachine()
        var trace = [Step(action: nil, state: machine)]
        for _ in 0..<500 {
            let previous = machine.plane
            let action: String
            switch rng.nextInt(8) {
            case 0...2:
                let upper = rng.nextInt(2) == 0
                let protected = machine.manual || ![.lettersLower, .lettersUpper].contains(previous)
                machine.applyContext(uppercase: upper)
                #expect(machine.plane == (protected ? previous : upper ? .lettersUpper : .lettersLower))
                action = "Context"
            case 3:
                machine.didTypeCharacter()
                #expect(!machine.manual)
                #expect(machine.plane == (previous == .lettersUpper ? .lettersLower : previous))
                action = "TypeKey"
            case 4...5 where previous != .symbols && previous != .numbers:
                let lock = previous != .capsLock && rng.nextInt(2) == 0
                machine.shift(doubleTap: lock)
                #expect((machine.plane == .capsLock) == lock)
                action = lock ? "Lock" : "Shift"
            default:
                machine = KeyboardPlaneMachine([.lettersLower, .numbers, .symbols][rng.nextInt(3)])
                action = "Select"
            }
            trace.append(Step(action: action, state: machine))
        }
        #expect(Set(trace.map { $0.state.plane }) == Set(KeyboardPlaneMachine.Plane.allCases))
        try checkTraceConformance(trace, specName: "KeyboardPlane")
    }
}
