import SussurroCore
import Testing

struct IOSHostWorkTests {
    @Test func duplicateScansAndLateStopsDoNotStealWork() throws {
        var random = SplitMix64(seed: 99)
        var work = IOSHostWork()
        for index in 0..<256 {
            let id = String(index)
            let command = KeyboardCommand(kind: .start, jobID: id, language: .en)
            let warm = random.nextInt(2) == 0
            if warm {
                try #require(work.startWarm(command) == true)
            } else {
                try #require(work.prepare() == true)
                #expect(work.beginImport() == false)
                work.startMicrophone(jobID: id)
            }
            for _ in 0...random.nextInt(10) {
                #expect(work.requestInbox() == false)
                #expect(work.stop(warmJobID: "stale") == nil)
                #expect(work.beginRemoval() == false)
                #expect(work.startWarm(command) == false)
            }
            let stopped = work.stop(warmJobID: warm && random.nextInt(2) == 0 ? id : nil)
            let owner = try #require(stopped)
            #expect(owner == (warm ? .warm(command) : .microphone(jobID: id)))
            #expect(work.stop() == nil)
            #expect(work.isTranscribing)
            #expect(work.prepare() == false)
            work.finish()
            #expect(work.inboxPending)
            try #require(work.requestInbox() == true)
            #expect(!work.inboxPending)
            #expect(work.requestInbox() == false)
            #expect(work.phase == .recovering)
            work.finish()
            try #require(work.requestInbox() == true)
            work.finish()
            #expect(!work.inboxPending)
        }
    }

    @Test func hostTraceConforms() throws {
        struct Observation: Encodable {
            let phase: String
            let owner: String
            let pending: Bool

            init(_ work: IOSHostWork) {
                phase = work.capture == nil ? String(describing: work.phase) : "recording"
                owner = work.capture == nil ? "none" : work.warmJobID == nil ? "mic" : "warm"
                pending = work.inboxPending
            }
        }
        struct Step: Encodable { let state: Observation }
        var work = IOSHostWork()
        var trace = [Step(state: Observation(work))]
        func record() { trace.append(Step(state: Observation(work))) }
        try #require(work.requestInbox(deferForHandoff: true) == false)
        #expect(work.phase == .idle && work.inboxPending)
        record()
        try #require(work.requestInbox() == true)
        record()
        work.finish()
        record()
        var random = SplitMix64(seed: 147)
        for _ in 0..<512 {
            let before = work
            switch random.nextInt(9) {
            case 0: _ = work.prepare()
            case 1: _ = work.beginImport()
            case 2: _ = work.beginRemoval()
            case 3: _ = work.startWarm(KeyboardCommand(kind: .start, jobID: "a"))
            case 4: _ = work.requestInbox()
            case 5: if work.phase == .preparing { work.startMicrophone(jobID: nil) }
            case 6: _ = work.stop()
            default: work.finish()
            }
            if work != before { record() }
        }
        try checkTraceConformance(trace, specName: "IOSHostWork")
    }
}
