/// The host claims work synchronously before suspending. Scene, URL and bootstrap
/// notifications received while busy collapse into one follow-up inbox scan.
public struct IOSHostWork: Equatable, Sendable {
    public enum Capture: Equatable, Sendable {
        case microphone(jobID: String?)
        case warm(KeyboardCommand)

        public var jobID: String? {
            switch self {
            case .microphone(let id): id
            case .warm(let command): command.jobID
            }
        }
    }

    public enum Phase: Equatable, Sendable {
        case idle, preparing, recording(Capture), transcribing, importing, recovering, removing
    }

    public private(set) var phase = Phase.idle
    public private(set) var inboxPending = false

    public init() {}

    public var capture: Capture? {
        guard case .recording(let owner) = phase else { return nil }
        return owner
    }

    public var warmJobID: String? {
        guard case .warm(let command) = capture else { return nil }
        return command.jobID
    }

    public var isTranscribing: Bool {
        phase == .transcribing || phase == .importing || phase == .recovering
    }

    private mutating func claim(_ next: Phase) -> Bool {
        guard phase == .idle else { return false }
        phase = next
        return true
    }

    public mutating func prepare() -> Bool { claim(.preparing) }
    public mutating func beginImport() -> Bool { claim(.importing) }
    public mutating func beginRemoval() -> Bool { claim(.removing) }

    public mutating func requestInbox(deferForHandoff: Bool = false) -> Bool {
        let acquired = !deferForHandoff && claim(.recovering)
        inboxPending = !acquired
        return acquired
    }

    public mutating func startWarm(_ command: KeyboardCommand) -> Bool {
        command.kind == .start && !command.jobID.isEmpty && claim(.recording(.warm(command)))
    }

    public mutating func startMicrophone(jobID: String?) {
        precondition(phase == .preparing)
        phase = .recording(.microphone(jobID: jobID))
    }

    /// Home stops the current capture. A keyboard command must match its original warm job.
    public mutating func stop(warmJobID id: String? = nil) -> Capture? {
        guard let capture, id == nil || id == warmJobID else { return nil }
        phase = .transcribing
        return capture
    }

    public mutating func finish() {
        phase = .idle
    }
}
