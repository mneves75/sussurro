import Observation

/// Whether one transcript word is under the playhead.
@MainActor @Observable
public final class PlaybackWordFlag {
    public fileprivate(set) var isActive = false
}

/// Playback position in one transcript. Each word has its own flag, so a tick that moves the
/// highlight invalidates two words instead of the whole transcript.
@MainActor @Observable
public final class TranscriptPlayback {
    public var time: Double = 0 { didSet { markActiveWord() } }
    public var isPlaying = false { didSet { markActiveWord() } }
    public private(set) var words: [TimedWord] = []
    /// One flag for each element of `words`, in the same order.
    public private(set) var flags: [PlaybackWordFlag] = []
    @ObservationIgnored private var activeIndex: Int?

    public init() {}

    public func load(_ words: [TimedWord]) {
        self.words = words
        flags = words.map { _ in PlaybackWordFlag() }
        activeIndex = nil
        markActiveWord()
    }

    /// Nothing is highlighted while playback waits at zero.
    public nonisolated static func activeWord(at time: Double, isPlaying: Bool, in words: [TimedWord]) -> Int? {
        guard isPlaying || time > 0 else { return nil }
        return SubtitleFormatter.activeWordIndex(at: time, in: words)
    }

    private func markActiveWord() {
        let next = Self.activeWord(at: time, isPlaying: isPlaying, in: words)
        guard next != activeIndex else { return }
        if let activeIndex { flags[activeIndex].isActive = false }
        if let next { flags[next].isActive = true }
        activeIndex = next
    }
}
