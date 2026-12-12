import ActivityKit
import Foundation

public struct SussurroActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var stateLabel: String
        public var isRecording: Bool

        // Optional so an existing activity can still be decoded after an update.
        public var isFinished: Bool?

        public init(stateLabel: String, isRecording: Bool, isFinished: Bool = false) {
            self.isFinished = isFinished
            self.stateLabel = stateLabel
            self.isRecording = isRecording
        }
    }

    public var jobID: String

    public init(jobID: String) {
        self.jobID = jobID
    }
}
