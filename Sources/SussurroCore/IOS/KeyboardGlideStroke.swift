import Foundation

/// Follows a finger that went down on a letter and decides when it is swiping a word instead of tapping a key.
public struct KeyboardGlideStroke: Sendable {
    /// Distances are in keys. A finger that slides slowly to the next key is correcting a tap.
    private enum Limit {
        static let nextKey: CGFloat = 0.8
        static let keysPerSecond: CGFloat = 2
        /// Nobody corrects a tap from this far away, so speed no longer matters.
        static let far: CGFloat = 1.6
        /// Points this close together add nothing to the path. The rest cover 80 keys on every keyboard size.
        static let spacing: CGFloat = 0.08
        static let points = 1024
    }

    public private(set) var path: [CGPoint]
    /// Once true, only lifting the finger ends the stroke.
    public private(set) var isGlide = false
    private let began: TimeInterval
    private let isTypingWord: Bool

    /// After letters that were typed, a slip to the next key is far likelier than a new word, so only a long slide is a swipe.
    public init(at point: CGPoint, time: TimeInterval, isTypingWord: Bool = false) {
        path = [point]
        began = time
        self.isTypingWord = isTypingWord
    }

    /// `pitch` is the distance between columns and between rows. `isOverAnotherLetter` compares with the key under the first point.
    public mutating func move(to point: CGPoint, time: TimeInterval, pitch: CGSize, isOverAnotherLetter: Bool) {
        let (first, last) = (path[0], path[path.count - 1])
        if path.count < Limit.points, hypot(point.x - last.x, point.y - last.y) >= Limit.spacing * pitch.width { path.append(point) }
        guard !isGlide, isOverAnotherLetter else { return }
        let keys = hypot((point.x - first.x) / pitch.width, (point.y - first.y) / pitch.height)
        isGlide = keys >= Limit.far || (!isTypingWord && keys >= Limit.nextKey && keys >= Limit.keysPerSecond * CGFloat(time - began))
    }
}
