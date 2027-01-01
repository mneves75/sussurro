/// An explicit Shift choice survives duplicate UIKit context notifications until the next character.
/// Holding Shift while typing letters keeps uppercase until Shift releases (chorded Shift).
/// A new field or a layer selection clears the override.
public struct KeyboardPlaneMachine: Sendable, Encodable {
    public enum Plane: String, Sendable, Encodable, CaseIterable {
        case lettersLower, lettersUpper, capsLock, numbers, symbols
    }

    public private(set) var plane: Plane
    public private(set) var manual = false
    public private(set) var held = false
    public private(set) var chorded = false
    public private(set) var autoCapHold = false

    public init(_ plane: Plane = .lettersLower) {
        self.plane = plane
    }

    public mutating func applyContext(uppercase: Bool) {
        guard !manual, !held, plane == .lettersLower || plane == .lettersUpper else { return }
        plane = uppercase ? .lettersUpper : .lettersLower
    }

    public mutating func shift(doubleTap: Bool, held: Bool = false) {
        if !doubleTap, held, plane == .lettersUpper, !manual {
            // Holding Shift at sentence start keeps uppercase for chorded typing; releasing without typing toggles it off.
            manual = true
            self.held = true
            chorded = false
            autoCapHold = true
            return
        }
        switch plane {
        case .lettersLower: plane = doubleTap ? .capsLock : .lettersUpper
        case .lettersUpper: plane = doubleTap ? .capsLock : .lettersLower
        case .capsLock: plane = .lettersLower
        case .numbers, .symbols: return
        }
        manual = plane != .capsLock
        self.held = held
        chorded = false
        autoCapHold = false
    }

    public mutating func releaseShift() {
        guard held else { return }
        held = false
        if chorded {
            chorded = false
            autoCapHold = false
            manual = false
            if plane == .lettersUpper { plane = .lettersLower }
        } else if autoCapHold {
            autoCapHold = false
            plane = .lettersLower
            manual = true
        }
    }

    public mutating func didTypeCharacter() {
        if held {
            chorded = true
            return
        }
        manual = false
        autoCapHold = false
        if plane == .lettersUpper { plane = .lettersLower }
    }
}
