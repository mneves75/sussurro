import Foundation

/// Practice-only decoder adjustment. The caller verifies the practice field, short taps
/// and a confirmed unchanged word. Only aggregate pitch offsets survive that word.
public enum KeyboardTouchCalibration {
    private static let key = "sussurro.keyboard.touchCalibration"
    private static let epochKey = key + ".epoch"
    private static let lifetime: TimeInterval = 30 * 86_400

    private struct Layout: Codable, Equatable {
        let name: String
        let landscape: Bool
        let hand: String
        let pitch: CGSize
        let origin: CGPoint
    }

    private struct Profile: Codable {
        let layout: Layout
        var updated: Date
        var count = 0
        var mean = CGPoint.zero
        var spread: CGFloat = 0

        mutating func add(x: CGFloat, y: CGFloat, now: Date) {
            guard hypot(x, y) <= 0.4 else { return }
            updated = now
            count = min(1_000, count + 1)
            let weight = 1 / CGFloat(count)
            let dx = x - mean.x, dy = y - mean.y
            mean.x += weight * dx
            mean.y += weight * dy
            spread = (1 - weight) * (spread + weight * (dx * dx + dy * dy))
        }

        var adjustment: CGPoint? {
            let length = hypot(mean.x, mean.y)
            guard (20...1_000).contains(count), length > 0, length <= 0.4,
                  spread >= 0, length * length * CGFloat(count) > 4 * spread else { return nil }
            let confidence = CGFloat(count) / CGFloat(count + 20)
            let scale = min(confidence, 0.15 / length)
            return CGPoint(x: mean.x * scale, y: mean.y * scale)
        }
    }

    private struct Store: Codable {
        let epoch: String
        var profiles: [Profile]
    }

    public struct Summary: Sendable {
        public enum Direction: Sendable { case left, right, high, low }
        public let count: Int
        public let direction: Direction
    }

    public static func summary(in defaults: UserDefaults, now: Date = Date()) -> Summary? {
        guard enabled(in: defaults), let recent = load(from: defaults, now: now).profiles.first,
              recent.adjustment != nil else { return nil }
        let mean = recent.mean
        let direction: Summary.Direction = abs(mean.x) > abs(mean.y)
            ? (mean.x < 0 ? .left : .right)
            : (mean.y < 0 ? .high : .low)
        return Summary(count: recent.count, direction: direction)
    }

    public static func hasData(in defaults: UserDefaults) -> Bool {
        !load(from: defaults, now: Date()).profiles.isEmpty
    }

    public static func generation(in defaults: UserDefaults) -> String {
        defaults.string(forKey: epochKey) ?? ""
    }

    public static func reset(in defaults: UserDefaults) {
        defaults.set(UUID().uuidString, forKey: epochKey)
        defaults.removeObject(forKey: key)
    }

    private static func enabled(in defaults: UserDefaults) -> Bool {
        let typing = IOSKeyboardPreferences.load(from: defaults).typing
        return typing.calibrateTouches && typing.learnsTyping && typing.autocorrection
    }

    private static func load(from defaults: UserDefaults, now: Date) -> Store {
        let epoch = generation(in: defaults)
        guard let data = defaults.data(forKey: key), data.count <= 8_192,
              var store = try? JSONDecoder().decode(Store.self, from: data), store.epoch == epoch else {
            return Store(epoch: epoch, profiles: [])
        }
        store.profiles.removeAll { !(0..<lifetime).contains(now.timeIntervalSince($0.updated)) }
        return store
    }

    public static func recordAccepted(_ trace: TouchTrace, geometry: TouchGeometry, practice: Bool,
                                      in defaults: UserDefaults, layout: String = "qwerty", landscape: Bool = false,
                                      hand: String = "full", now: Date = Date(), expectedGeneration: String? = nil) {
        guard practice, geometry.isUsable, trace.centers == geometry.centers,
              (1...32).contains(trace.letters.count), trace.points.count == trace.letters.count,
              enabled(in: defaults) else { return }
        let id = Layout(name: layout, landscape: landscape, hand: hand, pitch: geometry.pitch, origin: geometry.origin)
        var store = load(from: defaults, now: now)
        guard expectedGeneration == nil || expectedGeneration == store.epoch else { return }
        var profile = store.profiles.first { $0.layout == id } ?? Profile(layout: id, updated: now)
        for (letter, point) in zip(trace.letters, trace.points) {
            guard let center = geometry.centers[letter] else { return }
            profile.add(x: point.x - center.x, y: point.y - center.y, now: now)
        }
        guard profile.count > 0, profile.updated == now else { return }
        store.profiles.removeAll { $0.layout == id }
        store.profiles.insert(profile, at: 0)
        store.profiles = Array(store.profiles.prefix(4))
        guard let data = try? JSONEncoder().encode(store), data.count <= 8_192,
              enabled(in: defaults), generation(in: defaults) == store.epoch else { return }
        defaults.set(data, forKey: key)
    }

    public static func adjusted(_ trace: TouchTrace, geometry: TouchGeometry, practice: Bool,
                                in defaults: UserDefaults, layout: String = "qwerty", landscape: Bool = false,
                                hand: String = "full", now: Date = Date()) -> TouchTrace {
        guard practice, geometry.isUsable, trace.centers == geometry.centers,
              trace.points.count == trace.letters.count, enabled(in: defaults) else { return trace }
        let id = Layout(name: layout, landscape: landscape, hand: hand, pitch: geometry.pitch, origin: geometry.origin)
        let store = load(from: defaults, now: now)
        guard let offset = store.profiles.first(where: { $0.layout == id })?.adjustment else { return trace }
        let points = zip(trace.letters, trace.points).map { letter, point in
            guard let center = geometry.centers[letter], hypot(point.x - center.x, point.y - center.y) > 0.15 else { return point }
            return CGPoint(x: point.x - offset.x, y: point.y - offset.y)
        }
        return TouchTrace(letters: trace.letters, points: points, centers: trace.centers)
    }
}
