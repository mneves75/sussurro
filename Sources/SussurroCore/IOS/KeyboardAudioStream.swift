import Foundation

/// One WebKit recording. Only decoded audio can move the UI out of startup.
public struct KeyboardAudioStream: Sendable {
    public enum Phase: String, Sendable, Codable { case idle, starting, listening, draining }
    public enum Event: Sendable {
        case start, stop, finish, tick
        case samples([Float])
    }
    public enum Effect: Equatable, Sendable {
        case none, display(Float), timedOut
    }

    public private(set) var phase = Phase.idle
    private var lastProgress = Duration.zero

    public init() {}

    @discardableResult
    public mutating func apply(_ event: Event, at now: Duration) -> Effect {
        switch event {
        case .start:
            guard phase == .idle else { break }
            phase = .starting
            lastProgress = now
        case let .samples(samples):
            guard phase != .idle, !samples.isEmpty else { break }
            var peak: Float = 0
            var energy: Float = 0
            for sample in samples {
                guard sample.isFinite else { return .none }
                let value = min(1, abs(sample))
                peak = max(peak, value)
                energy += value * value
            }
            if phase == .starting {
                guard peak > 0 else { break }
                phase = .listening
            }
            lastProgress = now
            // Log gain makes quiet speech visible without animating digital silence.
            let rms = sqrt(energy / Float(samples.count))
            return .display(min(1, log10(1 + max(rms, peak * 0.25) * 180) / 1.45))
        case .stop:
            if phase == .listening { phase = .draining }
            else if phase == .starting { phase = .idle }
        case .finish:
            phase = .idle
        case .tick:
            guard phase == .starting || phase == .listening,
                  now - lastProgress >= .milliseconds(4500) else { break }
            phase = .idle
            return .timedOut
        }
        return .none
    }
}
