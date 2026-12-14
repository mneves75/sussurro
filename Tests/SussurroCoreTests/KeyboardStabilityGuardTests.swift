import Foundation
@testable import SussurroCore
import Testing

struct KeyboardStabilityGuardTests {
    @Test func launchWorkBlocksAfterMemoryWarningAndUnderHeadroomThreshold() {
        #expect(KeyboardLaunchWork.allowsOptionalWork(headroomBytes: 0, memoryWarned: false))
        #expect(KeyboardLaunchWork.allowsOptionalWork(headroomBytes: 32 * 1_048_576, memoryWarned: false))
        #expect(!KeyboardLaunchWork.allowsOptionalWork(headroomBytes: 31 * 1_048_576, memoryWarned: false))
        #expect(!KeyboardLaunchWork.allowsOptionalWork(headroomBytes: 64 * 1_048_576, memoryWarned: true))
        #expect(!KeyboardLaunchWork.allowsOptionalWork(headroomBytes: 0, memoryWarned: true))
    }

    @Test func memoryBudgetSeparatesColdWarmCaptureAndCoreMLLimits() {
        #expect(KeyboardMemoryBudget.allowsCaptureStart(headroomBytes: 0, isWarmCapture: false, memoryWarned: false))
        #expect(KeyboardMemoryBudget.allowsCaptureStart(headroomBytes: 32 * 1_048_576, isWarmCapture: false, memoryWarned: false))
        #expect(!KeyboardMemoryBudget.allowsCaptureStart(headroomBytes: 25 * 1_048_576, isWarmCapture: false, memoryWarned: false))
        #expect(KeyboardMemoryBudget.allowsCaptureStart(headroomBytes: 24 * 1_048_576, isWarmCapture: true, memoryWarned: false))
        // After a memory warning a warm container cannot assume reduced footprint.
        #expect(!KeyboardMemoryBudget.allowsCaptureStart(headroomBytes: 24 * 1_048_576, isWarmCapture: true, memoryWarned: true))

        #expect(KeyboardMemoryBudget.allowsCoreMLTranscription(
            headroomBytes: 28 * 1_048_576,
            memoryWarned: false,
            memoryWarnedAgo: nil,
            audioSeconds: 12.0
        ))
        #expect(!KeyboardMemoryBudget.allowsCoreMLTranscription(
            headroomBytes: 64 * 1_048_576,
            memoryWarned: true,
            memoryWarnedAgo: nil,
            audioSeconds: 5.0
        ))
        #expect(!KeyboardMemoryBudget.allowsCoreMLTranscription(
            headroomBytes: 64 * 1_048_576,
            memoryWarned: false,
            memoryWarnedAgo: 120.0,
            audioSeconds: 5.0
        ))
        #expect(KeyboardMemoryBudget.allowsCoreMLTranscription(
            headroomBytes: 64 * 1_048_576,
            memoryWarned: false,
            memoryWarnedAgo: 301.0,
            audioSeconds: 35.0
        ))
        #expect(!KeyboardMemoryBudget.allowsCoreMLTranscription(
            headroomBytes: 64 * 1_048_576,
            memoryWarned: false,
            memoryWarnedAgo: nil,
            audioSeconds: 35.1
        ))
        #expect(!KeyboardMemoryBudget.allowsCoreMLTranscription(
            headroomBytes: 27 * 1_048_576,
            memoryWarned: false,
            memoryWarnedAgo: nil,
            audioSeconds: 5.0
        ))
    }

    @Test func captureOwnershipEnforcesSingleSharedContainerSemantics() {
        var ownership = KeyboardCaptureOwnership()

        let acq1 = ownership.acquireIdle(by: 1)
        #expect(acq1)
        #expect(ownership.owner == 1)
        #expect(!ownership.isCapturing)

        // While idle, a newer controller can take ownership.
        #expect(ownership.canAcquire(by: 2))
        let began2 = ownership.beginCapture(by: 2)
        #expect(began2)
        #expect(ownership.owner == 2)
        #expect(ownership.isCapturing)

        // While actively capturing, neither steals, memory warning evictions, nor old parks apply.
        #expect(!ownership.canAcquire(by: 1))
        let steal1 = ownership.acquireIdle(by: 1)
        let park1 = ownership.park(by: 1)
        let evict1 = ownership.evictForMemoryWarning(by: 1)
        #expect(!steal1)
        #expect(!park1)
        #expect(!evict1)

        ownership.endCapture(by: 2)
        #expect(!ownership.isCapturing)
        let evictAfterEnd = ownership.evictForMemoryWarning(by: 1)
        #expect(evictAfterEnd)
        #expect(ownership.owner == nil)

        let acq3 = ownership.acquireIdle(by: 3)
        let deinit2 = ownership.ownerDidDeinit(2)
        let deinit3 = ownership.ownerDidDeinit(3)
        #expect(acq3)
        #expect(!deinit2)
        #expect(deinit3)
        #expect(ownership.owner == nil)
    }

    @Test func recoveryOnlySeesFinishedJobs() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let wal = AudioCaptureWAL(directory: dir)
        let writer = KeyboardWALWriter(wal: wal)
        var random = SplitMix64(seed: 218)
        for i in 0..<64 {
            let id = String(i)
            var expected: [Float] = []
            for _ in 0...random.nextInt(5) {
                let chunk = (0...random.nextInt(128)).map { Float($0) / 128 }
                try await writer.append(samples: chunk, jobID: id)
                expected += chunk
                #expect(try wal.readSamples(jobID: id).isEmpty)
            }
            if random.nextInt(2) == 0 {
                await writer.discard(jobID: id)
                expected = []
            } else {
                await writer.finish(jobID: id)
            }
            #expect(try wal.readSamples(jobID: id) == expected)
        }
    }

    @Test func walWriterAppendsStreamsInOrderAndDiscardsCleanly() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeyboardStabilityWALTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let wal = AudioCaptureWAL(directory: dir)
        let writer = KeyboardWALWriter(wal: wal)
        let jobID = "job-1"

        try await writer.append(samples: [0.1, 0.2], jobID: jobID)
        #expect(try wal.readSamples(jobID: jobID).isEmpty, "Recovery must skip live keyboard audio")
        try await writer.append(samples: [0.3, -0.4, 0.5], jobID: jobID)

        let recovered = try await writer.readSamples(jobID: jobID)
        try #require(recovered.count == 5)
        #expect(abs(recovered[0] - 0.1) < 1e-6)
        #expect(abs(recovered[3] + 0.4) < 1e-6)
        #expect(abs(recovered[4] - 0.5) < 1e-6)

        await writer.discard(jobID: jobID)
        let afterDiscard = try await writer.readSamples(jobID: jobID)
        #expect(afterDiscard.isEmpty)
    }

    @Test func documentIdentifierSafetyHandlesNilBridgeAndUnsupportedObjects() {
        let nilProxy = NilDocumentIDProxy()
        #expect(KeyboardDocumentProxySafety.documentIdentifier(of: nilProxy) == nil)

        let validProxy = ValidDocumentIDProxy()
        #expect(KeyboardDocumentProxySafety.documentIdentifier(of: validProxy) == validProxy.expectedID)

        #expect(KeyboardDocumentProxySafety.documentIdentifier(of: NSObject()) == nil)
    }

    @Test func captureAvailabilityPersistsByOSVersionAndForgetsCleanly() {
        let suite = "KeyboardStabilityGuardTests.\(UUID().uuidString)"
        let availability = KeyboardCaptureAvailability(suiteName: suite)
        defer { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }

        #expect(!availability.isUnavailable(osVersion: "27.3.0"))

        let blocked = KeyboardWebCaptureCapability(hasGetUserMedia: false, hasAudioContext: true)
        #expect(blocked.isUnavailable)
        availability.record(blocked, osVersion: "27.3.0")

        #expect(availability.isUnavailable(osVersion: "27.3.0"))
        #expect(!availability.isUnavailable(osVersion: "27.4.0"))

        availability.forget()
        #expect(!availability.isUnavailable(osVersion: "27.3.0"))
    }
}

@objc private final class NilDocumentIDProxy: NSObject {
    @objc var documentIdentifier: NSUUID? { nil }
}

@objc private final class ValidDocumentIDProxy: NSObject {
    let expectedID = UUID()
    @objc var documentIdentifier: NSUUID? { expectedID as NSUUID }
}

