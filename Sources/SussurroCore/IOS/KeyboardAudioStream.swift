import Foundation

/// One WebKit recording. Only decoded audio can move the UI out of startup.
public struct KeyboardAudioStream: Sendable {
    /// Captures shorter than 0.30 s at 16 kHz are accidental taps rather than speech (Hex `EmptyCapture`).
    public static let minimumSpeechSamples = 4_800
    public static let silenceTimeout: Duration = .milliseconds(4_500)
    public static let interruptionTimeout: Duration = .milliseconds(12_000)

    public enum Phase: String, Sendable, Codable { case idle, starting, listening, draining }
    public enum Event: Sendable {
        case start, stop, finish, tick, interrupted, resumed
        case samples([Float])
    }
    public enum Effect: Equatable, Sendable {
        case none, display(Float), timedOut
    }

    public private(set) var phase = Phase.idle
    public private(set) var isInterrupted = false
    private var lastProgress = Duration.zero
    private var interruptedSince: Duration?

    public init() {}

    @discardableResult
    public mutating func apply(_ event: Event, at now: Duration) -> Effect {
        switch event {
        case .start:
            guard phase == .idle else { break }
            phase = .starting
            isInterrupted = false
            interruptedSince = nil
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
            isInterrupted = false
            interruptedSince = nil
            lastProgress = now
            // Log gain makes quiet speech visible without animating digital silence.
            let rms = sqrt(energy / Float(samples.count))
            return .display(min(1, log10(1 + max(rms, peak * 0.25) * 180) / 1.45))
        case .interrupted:
            guard phase == .starting || phase == .listening else { break }
            if !isInterrupted {
                isInterrupted = true
                interruptedSince = now
            }
        case .resumed:
            guard phase == .starting || phase == .listening, isInterrupted else { break }
            isInterrupted = false
            interruptedSince = nil
            lastProgress = now
        case .stop:
            isInterrupted = false
            interruptedSince = nil
            if phase == .listening { phase = .draining }
            else if phase == .starting { phase = .idle }
        case .finish:
            isInterrupted = false
            interruptedSince = nil
            phase = .idle
        case .tick:
            guard phase == .starting || phase == .listening else { break }
            if let since = interruptedSince {
                guard now - since >= Self.interruptionTimeout else { break }
            } else {
                guard now - lastProgress >= Self.silenceTimeout else { break }
            }
            isInterrupted = false
            interruptedSince = nil
            phase = .idle
            return .timedOut
        }
        return .none
    }
}
