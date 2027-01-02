import Foundation
@testable import SussurroCore
import Testing

struct IOSWarmAndKeyboardFixesTests {

    @Test func undoRequiresUnchangedCursorAndFullText() {
        let id = UUID()
        func target(_ before: String, _ doc: UUID, selection: String? = nil) -> KeyboardDocumentSnapshot {
            KeyboardDocumentSnapshot(documentID: doc, beforeInput: before, selectedText: selection, afterInput: "!")
        }
        let original = target("Oi ", id)
        let inserted = "João 👋 "
        let before = "Oi " + inserted
        #expect(original.canUndo(inserted, current: target(before, id), beforeInput: before))
        #expect(!original.canUndo(inserted, current: target(before, UUID()), beforeInput: before))
        #expect(!original.canUndo(inserted, current: target(before, id, selection: "!"), beforeInput: before))
        #expect(!original.canUndo(inserted, current: target("Oi ", id), beforeInput: "Oi "))
        #expect(!original.canUndo(inserted, current: target(before, id), beforeInput: nil))
    }

    @Test func warmRestartPreservesResultWithoutExtendingDelivery() throws {
        let suite = "warm.\(UUID())"
        let bridge = KeyboardBridgeStore(appGroupID: suite)
        defer { bridge.sharedDefaults?.removePersistentDomain(forName: suite) }
        let now = Date().timeIntervalSince1970
        bridge.writeSnapshot(KeyboardSnapshot(state: .ready, jobID: "job", transcript: "Olá", updatedAt: now - 25))
        bridge.writeSnapshot(KeyboardSnapshot(state: .ready, updatedAt: now))
        bridge.writeSnapshot(KeyboardSnapshot(state: .ready, updatedAt: now, warmUntil: now + 90))
        let result = try #require(bridge.readSnapshot())
        #expect(result.transcript == "Olá")
        #expect(result.jobID == "job")
        #expect(result.warmUntil == now + 90)
        #expect(!KeyboardBridgeStore.isDeliverable(result, at: now + 6))
        #expect(!KeyboardBridgeStore.isDeliverable(result, at: now - 90))
    }

    @Test func cancelledTailDrainLeavesNextBufferAlone() async {
        let engine = AudioCaptureEngine()
        engine.ingestConvertedSamplesForTesting([0.25])
        await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = await engine.stopWithTailDrain(maxDrainMs: 0)
        }.value
        #expect(engine.snapshotSamples() == [0.25])
    }

    // MARK: Warm session buffer

    @Test func discardBufferedSamplesDropsAmbientAudioAndPeak() {
        let engine = AudioCaptureEngine()
        engine.ingestConvertedSamplesForTesting([Float](repeating: 0.5, count: 16_000))
        #expect(engine.snapshotSamples().count == 16_000)

        engine.discardBufferedSamples()
        #expect(engine.snapshotSamples().isEmpty)

        engine.ingestConvertedSamplesForTesting([0.1, 0.2])
        let captured = engine.stop()
        #expect(captured.samples == [0.1, 0.2])
        // Peak restarted from zero after the discard, not 0.5 from the dropped audio.
        #expect(captured.peakLevel < 0.25)
    }

    @Test func idleRetentionLimitKeepsOnlyNewestPreRoll() {
        let engine = AudioCaptureEngine()
        engine.setIdleRetentionLimit(4)
        engine.ingestConvertedSamplesForTesting([1, 2, 3])
        engine.ingestConvertedSamplesForTesting([4, 5, 6])
        #expect(engine.snapshotSamples() == [3, 4, 5, 6])

        engine.setIdleRetentionLimit(nil)
        engine.ingestConvertedSamplesForTesting([7, 8])
        #expect(engine.snapshotSamples() == [3, 4, 5, 6, 7, 8])

        // Exercise strict 8_000-sample (500 ms) warm-idle retention across 25 tap batches.
        engine.discardBufferedSamples()
        engine.setIdleRetentionLimit(8_000)
        for batch in 0..<25 {
            let base = batch * 1_024
            let chunk = (0..<1_024).map { Float(base + $0) }
            engine.ingestConvertedSamplesForTesting(chunk)
        }
        let totalFed = 25 * 1_024
        let snap = engine.snapshotSamples()
        #expect(snap.count == 8_000)
        #expect(snap.first == Float(totalFed - 8_000))
        #expect(snap.last == Float(totalFed - 1))
        let preview = engine.previewSamples(after: 0)
        #expect(preview?.count == 8_000)
        #expect(preview?.samples.first == Float(totalFed - 8_000))

        engine.setIdleRetentionLimit(nil)
        engine.ingestConvertedSamplesForTesting([99_999])
        let stopped = engine.stop()
        #expect(stopped.samples.count == 8_001)
        #expect(stopped.samples.first == Float(totalFed - 8_000))
        #expect(stopped.samples.last == 99_999)
    }

    // MARK: Passive learning privacy boundary

    private func allowed(
        autocorrect: Bool = true,
        secure: Bool = false,
        contentType: String? = nil,
        kind: KeyboardFieldKeyboardKind = .standard,
        spellCheckingDisabled: Bool = false
    ) -> Bool {
        KeyboardLearningPolicy.shouldLearnTypedWords(
            autocorrectEnabled: autocorrect,
            isSecureTextEntry: secure,
            textContentType: contentType,
            keyboardKind: kind,
            spellCheckingDisabled: spellCheckingDisabled
        )
    }

    @Test func ordinaryProseFieldMayLearn() {
        #expect(allowed())
    }

    @Test func secureAndDisabledFieldsNeverLearn() {
        #expect(!allowed(autocorrect: false))
        #expect(!allowed(secure: true))
        #expect(!allowed(spellCheckingDisabled: true))
    }

    /// UIKit raw values are HTML-autocomplete style (`new-password`, `one-time-code`, `email`, `cc-number`,
    /// `tel`), not the Swift identifiers; any declared content type must disable learning.
    @Test(arguments: [
        "username", "password", "new-password", "one-time-code", "email", "url",
        "cc-number", "cc-csc", "cc-exp", "tel", "postal-code", "street-address", "bday",
        "newPassword", "oneTimeCode", "name", "some-future-type", ""
    ])
    func sensitiveContentTypesNeverLearn(contentType: String) {
        #expect(!allowed(contentType: contentType))
    }

    @Test func sensitiveKeyboardTypesNeverLearn() {
        let blocked: [KeyboardFieldKeyboardKind] = [
            .emailAddress, .url, .webSearch, .numberPad, .phonePad, .decimalPad, .asciiCapableNumberPad
        ]
        for kind in blocked {
            #expect(!allowed(kind: kind))
        }
    }

    /// Any app can open `sussurro-dictation://keyboard/record?job=…`; only our keyboard's fresh handoff may start the mic.
    @Test func recordingURLStartsOnlyForAFreshSingleUseKeyboardHandoff() throws {
        let suite = "sussurro.tests.handoff.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let bridge = KeyboardBridgeStore(appGroupID: suite)
        let t0: TimeInterval = 1_000_000

        #expect(!bridge.consumeRecordingHandoff(jobID: "job-1", now: t0))

        bridge.issueRecordingHandoff(jobID: "job-1", at: t0)
        #expect(bridge.pendingRecordingHandoff(now: t0 + 10) == "job-1")
        #expect(!bridge.consumeRecordingHandoff(jobID: "forged", now: t0 + 1))
        #expect(bridge.consumeRecordingHandoff(jobID: "job-1", now: t0 + 1))
        #expect(!bridge.consumeRecordingHandoff(jobID: "job-1", now: t0 + 2))

        bridge.issueRecordingHandoff(jobID: "job-2", at: t0)
        #expect(bridge.pendingRecordingHandoff(now: t0 + 10.5) == nil)
        #expect(!bridge.consumeRecordingHandoff(jobID: "job-2", now: t0 + 10.5))
    }
}
