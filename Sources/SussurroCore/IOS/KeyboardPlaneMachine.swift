/// An explicit Shift choice survives duplicate UIKit context notifications until the next character.
/// A new field or a layer selection clears the override.
public struct KeyboardPlaneMachine: Sendable, Encodable {
    public enum Plane: String, Sendable, Encodable, CaseIterable {
        case lettersLower, lettersUpper, capsLock, numbers, symbols
    }

    public private(set) var plane: Plane
    public private(set) var manual = false

    public init(_ plane: Plane = .lettersLower) {
        self.plane = plane
    }

    public mutating func applyContext(uppercase: Bool) {
        guard !manual, plane == .lettersLower || plane == .lettersUpper else { return }
        plane = uppercase ? .lettersUpper : .lettersLower
    }

    public mutating func shift(doubleTap: Bool) {
        switch plane {
        case .lettersLower: plane = doubleTap ? .capsLock : .lettersUpper
        case .lettersUpper: plane = doubleTap ? .capsLock : .lettersLower
        case .capsLock: plane = .lettersLower
        case .numbers, .symbols: return
        }
        manual = plane != .capsLock
    }

    public mutating func didTypeCharacter() {
        manual = false
        if plane == .lettersUpper { plane = .lettersLower }
    }
}
