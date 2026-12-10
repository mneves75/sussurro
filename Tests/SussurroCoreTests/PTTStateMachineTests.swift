import SussurroCore
import Testing

struct PTTStateMachineTests {
    @Test func holdAndReleaseTriggersStartAndStop() {
        var sm = PTTStateMachine(holdThresholdSeconds: 0.28, doubleTapWindowSeconds: 0.36, doubleTapEnabled: true)
        #expect(sm.handleModifierDown(at: 1.00) == .startPTT)
        #expect(sm.handleModifierUp(at: 1.45) == .stopPTT)
        #expect(sm.phase == .idle)
    }

    @Test func chordedKeyCancelsWithoutFalseDictation() {
        var sm = PTTStateMachine(holdThresholdSeconds: 0.28, doubleTapWindowSeconds: 0.36, doubleTapEnabled: true)
        #expect(sm.handleModifierDown(at: 10.0) == .startPTT)
        // User typed Option+E or Option+Space while holding Right Option
        #expect(sm.handleOtherKeyDown() == .cancelPTT)
        #expect(sm.handleModifierUp(at: 10.6) == .none)
        #expect(sm.phase == .idle)
    }

    @Test func doubleTapEntersHandsFreeAndNextTapStops() {
        var sm = PTTStateMachine(holdThresholdSeconds: 0.28, doubleTapWindowSeconds: 0.36, doubleTapEnabled: true)
        #expect(sm.handleModifierDown(at: 5.00) == .startPTT)
        #expect(sm.handleModifierUp(at: 5.10) == .cancelPTT)
        #expect(sm.handleModifierDown(at: 5.25) == .startHandsFree)
        #expect(sm.handleModifierUp(at: 5.34) == .none)

        // Pressing and releasing modifier stops hands-free
        #expect(sm.handleModifierDown(at: 8.00) == .none)
        #expect(sm.handleModifierUp(at: 8.10) == .stopHandsFree)
        #expect(sm.phase == .idle)
    }
}
