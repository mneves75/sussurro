#if os(macOS)
import Synchronization

/// The audio configuration notification can race a Stop already draining hardware frames.
/// Mark this particular recording before dispatching back to the coordinator.
final class MicrophoneSession: Sendable {
    let settings: AppSettings
    private let interrupted = Mutex(false)

    init(settings: AppSettings) {
        self.settings = settings
    }

    var wasInterrupted: Bool { interrupted.withLock { $0 } }

    func interrupt() {
        interrupted.withLock { $0 = true }
    }
}
#endif
