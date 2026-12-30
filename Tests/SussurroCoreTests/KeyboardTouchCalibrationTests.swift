import Foundation
import SussurroCore
import Testing

struct KeyboardTouchCalibrationTests {
    private typealias Calibration = KeyboardTouchCalibration

    private var geometry: TouchGeometry {
        let centers = Dictionary(uniqueKeysWithValues: "abcdefghijklmnopqrstuvwxyz".enumerated().map {
            ($0.element, CGPoint(x: $0.offset % 10, y: $0.offset / 10))
        })
        return TouchGeometry(centers: centers, origin: .zero, pitch: CGSize(width: 35, height: 45))
    }

    private func trace(_ offset: CGFloat, count: Int = 1) -> TouchTrace {
        TouchTrace(letters: Array(repeating: "a", count: count),
                   points: Array(repeating: CGPoint(x: offset, y: 0), count: count), centers: geometry.centers)
    }

    @Test func requiresBothOptInsPracticeAndReliableSamples() throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var prefs = IOSKeyboardPreferences()
        func record(_ offset: CGFloat, practice: Bool = true) {
            Calibration.recordAccepted(trace(offset, count: 20), geometry: geometry, practice: practice, in: defaults)
        }
        record(0.2)
        prefs.typing.calibrateTouches = true
        prefs.typing.learnsTyping = false
        prefs.save(to: defaults)
        record(0.2)
        prefs.typing.learnsTyping = true
        prefs.save(to: defaults)
        record(0.2, practice: false)
        record(0.5)
        record(.nan)
        #expect(!Calibration.hasData(in: defaults))
        record(0.3)
        record(-0.3)
        #expect(Calibration.hasData(in: defaults))
        #expect(Calibration.adjusted(trace(0.2), geometry: geometry, practice: true, in: defaults) == trace(0.2))
    }

    @Test func adjustmentIsBoundedLocalAndReversible() throws {
        let name = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var prefs = IOSKeyboardPreferences()
        prefs.typing.calibrateTouches = true
        prefs.save(to: defaults)
        let now = Date()
        let probe = trace(0.32)
        func result(_ practice: Bool = true, at date: Date? = nil) -> TouchTrace {
            Calibration.adjusted(probe, geometry: geometry, practice: practice, in: defaults, now: date ?? now)
        }
        Calibration.recordAccepted(trace(0.2, count: 19), geometry: geometry, practice: true, in: defaults, now: now)
        #expect(result() == probe)
        #expect(Calibration.summary(in: defaults, now: now) == nil)
        Calibration.recordAccepted(trace(0.2), geometry: geometry, practice: true, in: defaults, now: now)
        let summary = try #require(Calibration.summary(in: defaults, now: now))
        #expect(summary.count == 20 && summary.direction == .right)
        #expect(Calibration.summary(in: defaults, now: now.addingTimeInterval(31 * 86400)) == nil)
        #expect(abs(result().points[0].x - 0.22) < 0.0001)
        Calibration.recordAccepted(trace(0.4, count: 20), geometry: geometry, practice: true, in: defaults, now: now)
        #expect(abs(result().points[0].x - 0.17) < 0.0001)
        #expect(result(false) == probe)
        #expect(Calibration.adjusted(trace(0), geometry: geometry, practice: true, in: defaults) == trace(0))
        #expect(Calibration.adjusted(probe, geometry: geometry, practice: true, in: defaults, landscape: true) == probe)
        #expect(Calibration.adjusted(probe, geometry: geometry, practice: true, in: defaults, hand: "left") == probe)
        #expect(Calibration.adjusted(probe, geometry: geometry, practice: true, in: defaults, layout: "split") == probe)
        let smaller = TouchGeometry(centers: geometry.centers, origin: .zero, pitch: CGSize(width: 30, height: 40))
        #expect(Calibration.adjusted(probe, geometry: smaller, practice: true, in: defaults) == probe)
        #expect(result(at: now.addingTimeInterval(31 * 86_400)) == probe)
        let oldEpoch = Calibration.generation(in: defaults)
        let stale = try #require(defaults.data(forKey: "sussurro.keyboard.touchCalibration"))
        Calibration.reset(in: defaults)
        Calibration.recordAccepted(trace(0.2, count: 20), geometry: geometry, practice: true, in: defaults,
                                   expectedGeneration: oldEpoch)
        #expect(!Calibration.hasData(in: defaults))
        #expect(result() == probe)
        // A suspended writer can finish setting defaults after the host reset.
        defaults.set(stale, forKey: "sussurro.keyboard.touchCalibration")
        #expect(result() == probe)
        Calibration.recordAccepted(trace(0.2), geometry: geometry, practice: true, in: defaults, now: now)
        #expect(result() == probe)
    }
}
