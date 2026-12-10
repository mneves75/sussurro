import AVFoundation
import Foundation
import Synchronization

/// Serializes `AVAudioEngine` teardown (`removeTap`, `stop`, `reset`, and final release) on a dedicated background utility queue
/// so `-[AVAudioEngine dealloc]` waiting on `AVAudioIOUnit` never blocks `@MainActor` or `CGEventTap`.
public actor AudioEngineRetirementDrain {
    private struct PendingState {
        var inFlight: Int = 0
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    private let executor: DispatchSerialQueue
    private let pending = Mutex(PendingState())
    private var retiredCount = 0

    public nonisolated var unownedExecutor: UnownedSerialExecutor {
        executor.asUnownedSerialExecutor()
    }

    public init(label: String = "dev.mneves.Sussurro.audioEngineRetirement") {
        self.executor = DispatchSerialQueue(label: label, qos: .utility)
    }

    /// Synchronously increments the pending retirement count BEFORE launching an unstructured retirement task.
    public nonisolated func markEnqueued() {
        pending.withLock { $0.inFlight += 1 }
    }

    private nonisolated func markCompleted() {
        let toResume = pending.withLock { s -> [CheckedContinuation<Void, Never>] in
            s.inFlight = max(0, s.inFlight - 1)
            guard s.inFlight == 0 else { return [] }
            let w = s.waiters
            s.waiters.removeAll(keepingCapacity: false)
            return w
        }
        for waiter in toResume {
            waiter.resume()
        }
    }

    /// Stops, resets, and drops the final reference to a detached `AVAudioEngine` off `@MainActor`.
    public func retire(_ engine: sending AVAudioEngine) {
        defer { markCompleted() }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        engine.reset()
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
        retiredCount &+= 1
    }

    /// Runs a synchronous teardown hook (used by tests and barrier ordering checks) on the retirement executor.
    public func enqueueWork(_ work: @escaping @Sendable () -> Void) {
        markEnqueued()
        defer { markCompleted() }
        work()
        retiredCount &+= 1
    }

    /// Awaits completion of all previously enqueued engine retirements (even if their tasks haven't started on the executor yet).
    public nonisolated func waitForPendingRetirements() async -> Int {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let doneNow = pending.withLock { s -> Bool in
                if s.inFlight == 0 {
                    return true
                }
                s.waiters.append(continuation)
                return false
            }
            if doneNow {
                continuation.resume()
            }
        }
        return await completedCount()
    }

    private func completedCount() -> Int {
        retiredCount
    }
}
