import Foundation
@testable import SussurroCore
import Testing

/// Regressions for the v0.3.0 security-gate blockers (SG-H3, SG-H4) and the iOS version drift.
struct ReleaseBlockerRegressionTests {
    @Test func declaredPrivacyReasonsMatchTheHostAndKeyboard() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("ios/Shared/PrivacyInfo.xcprivacy"))
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        let manifest = try #require(plist as? [String: Any])
        let categories = try #require(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        for (category, reason) in [("SystemBootTime", "35F9.1"), ("ActiveKeyboards", "3EC4.1")] {
            let item = try #require(categories.first {
                $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategory" + category
            })
            let reasons = try #require(item["NSPrivacyAccessedAPITypeReasons"] as? [String])
            #expect(reasons.contains(reason))
        }
    }

    /// SG-H3: the keyboard auto-inserts a host transcript only for a job this keyboard issued, once.
    @Test func keyboardDeliversOnlyTranscriptsForJobsItIssuedAndOnlyOnce() {
        let suite = "sussurro.tests.jobs.\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let ledger = KeyboardIssuedJobLedger(suiteName: suite)
        let t0: TimeInterval = 1_000_000

        // A transcript from a dictation started inside the app (job never issued by the keyboard) is not inserted.
        #expect(!ledger.claim(jobID: "in-app-entry", now: t0))

        ledger.record(jobID: "hop-1", at: t0)
        #expect(ledger.claim(jobID: "hop-1", now: t0 + 120))
        #expect(!ledger.claim(jobID: "hop-1", now: t0 + 121))

        // A new keyboard instance (same extension defaults) still recognises a job issued before it was recreated.
        ledger.record(jobID: "hop-2", at: t0)
        #expect(KeyboardIssuedJobLedger(suiteName: suite).claim(jobID: "hop-2", now: t0 + 60))

        // Stale issued jobs expire.
        ledger.record(jobID: "hop-3", at: t0)
        #expect(!ledger.claim(jobID: "hop-3", now: t0 + KeyboardIssuedJobLedger.retentionSeconds + 1))
    }

    /// SG-H4: a dictation saved while a sync was awaiting must survive the sync, whether it succeeded or failed.
    @Test func syncResultIsReconciledWithHistorySavedDuringTheSync() {
        let before = HistoryEntry(rawText: "antes", finalText: "antes", language: .pt, mode: .clean, polishMode: .off, quantization: .int4, sourceName: "test", words: [], timing: TimingMetrics(audioSeconds: 1, melMs: 1, encoderMs: 1, decoderMs: 1, alignMs: 1, totalMs: 4, tokenCount: 1))
        let duringSync = HistoryEntry(rawText: "durante", finalText: "durante", language: .pt, mode: .clean, polishMode: .off, quantization: .int4, sourceName: "test", words: [], timing: TimingMetrics(audioSeconds: 1, melMs: 1, encoderMs: 1, decoderMs: 1, alignMs: 1, totalMs: 4, tokenCount: 1))
        let remoteOnly = HistoryEntry(rawText: "remoto", finalText: "remoto", language: .pt, mode: .clean, polishMode: .off, quantization: .int4, sourceName: "test", words: [], timing: TimingMetrics(audioSeconds: 1, melMs: 1, encoderMs: 1, decoderMs: 1, alignMs: 1, totalMs: 4, tokenCount: 1))
        let deletedRemotely = HistoryEntry(rawText: "apagado", finalText: "apagado", language: .pt, mode: .clean, polishMode: .off, quantization: .int4, sourceName: "test", words: [], timing: TimingMetrics(audioSeconds: 1, melMs: 1, encoderMs: 1, decoderMs: 1, alignMs: 1, totalMs: 4, tokenCount: 1))

        let syncResult = SyncSnapshot(
            entries: [before, remoteOnly],
            entryTombstones: [SyncTombstone(id: deletedRemotely.id, deletedAt: deletedRemotely.createdAt.addingTimeInterval(1))],
            updatedAt: Date()
        )
        let current = SyncSnapshot(entries: [duringSync, before, deletedRemotely], updatedAt: Date())

        let ids = Set(CloudSyncMerger.reconcile(current: current, syncResult: syncResult).entries.map(\.id))
        #expect(ids == [before.id, duringSync.id, remoteOnly.id])

        // A failed sync hands back the pre-await snapshot: the entry saved meanwhile must still be there.
        let failed = SyncSnapshot(entries: [before], updatedAt: Date())
        let afterFailure = CloudSyncMerger.reconcile(current: SyncSnapshot(entries: [duringSync, before], updatedAt: Date()), syncResult: failed)
        #expect(Set(afterFailure.entries.map(\.id)) == [before.id, duringSync.id])
    }

    /// The iOS app and its extensions ship the version in `version.env`, not a hard-coded 1.0.0.
    @Test func iOSProjectVersionMatchesVersionEnv() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let env = try String(contentsOf: root.appendingPathComponent("version.env"), encoding: .utf8)
        let yml = try String(contentsOf: root.appendingPathComponent("ios/project.yml"), encoding: .utf8)
        func value(_ key: String, in text: String) -> String? {
            let pattern = "(?m)^\\s*\(key)\\s*[=:]\\s*\"?([0-9.]+)\"?\\s*$"
            guard let match = text.firstMatch(of: try! Regex(pattern)), match.count > 1,
                  let sub = match[1].substring else { return nil }
            return String(sub)
        }
        let marketing = try #require(value("MARKETING_VERSION", in: env))
        let build = try #require(value("BUILD_NUMBER", in: env))
        #expect(value("MARKETING_VERSION", in: yml) == marketing)
        #expect(value("CURRENT_PROJECT_VERSION", in: yml) == build)
        #expect(!yml.contains("CFBundleShortVersionString: \"1.0.0\""))
        #expect(!yml.contains("CFBundleVersion: \"1\""))
    }

    /// 0.9.1 bumped cohere-metal in SwiftPM but not in the release guard, so `package_app.sh release` refused to build.
    @Test func cohereMetalPinMatchesAcrossPackageAndReleaseGuard() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        func pins(_ path: String) throws -> Set<String> {
            let text = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
            return Set(text.matches(of: /\b[0-9a-f]{40}\b/).map { String($0.output) })
        }
        let guardPins = try pins("Scripts/package_app.sh")
        #expect(guardPins.count == 1)
        #expect(try pins("Package.swift") == guardPins)
        #expect(try pins("Package.resolved") == guardPins)
    }
}
