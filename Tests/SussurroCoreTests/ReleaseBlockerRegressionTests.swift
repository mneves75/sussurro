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
        for (category, reason) in [
            ("UserDefaults", "CA92.1"),
            ("UserDefaults", "1C8F.1"),
            ("SystemBootTime", "35F9.1"),
            ("ActiveKeyboards", "3EC4.1"),
            ("FileTimestamp", "C617.1"),
        ] {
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

    /// Guideline 5.1.1(i) & 5.1.2(i): privacy policy, in-app links, pre-pairing disclosure, and zero third-party AI sharing.
    @Test func privacyPolicyAndInAppDisclosuresCoverNoThirdPartyAI() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()

        let security = try String(contentsOf: root.appendingPathComponent("SECURITY.md"), encoding: .utf8)
        let privacySectionRange = try #require(security.range(of: "## Privacy Policy (iPhone, iPad, and macOS)"))
        let archSectionRange = try #require(security.range(of: "## Privacy Architecture"))
        #expect(privacySectionRange.lowerBound < archSectionRange.lowerBound)

        let requiredPolicyPhrases = [
            "third-party cloud AI service",
            "Cohere Cloud API",
            "OpenAI API",
            "Cohere Transcribe 2.0 Nano",
            "open-weight",
            "on-device",
            "Warm Keyboard Session",
            "HTTPS GET",
            "AssetInventory.downloadAndInstall()",
            "unpaired by default",
            "127.0.0.1",
            "contato@conhecendotudo.com.br",
        ]
        for phrase in requiredPolicyPhrases {
            #expect(security.localizedCaseInsensitiveContains(phrase), "SECURITY.md missing expected disclosure: \(phrase)")
        }

        let l10n = try String(contentsOf: root.appendingPathComponent("ios/Shared/SussurroL10n.swift"), encoding: .utf8)
        #expect(l10n.contains("https://github.com/mneves75/sussurro/blob/main/SECURITY.md"))
        #expect(l10n.contains("onDeviceNoThirdPartyAISummary"))
        #expect(l10n.contains("companionPairConfirmTitle"))
        #expect(l10n.contains("companionPairConfirmMessage"))
        #expect(!security.contains("Automatic-mode"))
        #expect(!l10n.contains("Automatic-mode"))
        #expect(!l10n.contains("pré-visualizações em modo Automático"))

        for relPath in [
            "ios/SussurroIOS/AboutIOSView.swift",
            "ios/SussurroIOS/CompanionSettingsIOSView.swift",
            "ios/SussurroIOS/OnboardingIOSView.swift",
        ] {
            let source = try String(contentsOf: root.appendingPathComponent(relPath), encoding: .utf8)
            #expect(source.contains("L10n.privacyPolicyURL"), "\(relPath) must expose an in-app Privacy Policy link")
        }

        let companionSettings = try String(
            contentsOf: root.appendingPathComponent("ios/SussurroIOS/CompanionSettingsIOSView.swift"),
            encoding: .utf8
        )
        let hasDialog = companionSettings.contains(".confirmationDialog(") || companionSettings.contains(".alert(")
        #expect(hasDialog, "CompanionSettingsIOSView must require confirmation before pairing with a Mac")
        #expect(companionSettings.contains("model.pairCompanion"))
        #expect(companionSettings.contains("model.confirmExistingCompanionPairing"))
        #expect(companionSettings.contains("model.setCompanionPreference"))

        let iosApp = try String(
            contentsOf: root.appendingPathComponent("ios/SussurroIOS/SussurroIOSApp.swift"),
            encoding: .utf8
        )
        #expect(iosApp.contains("keyboardPrefs.hasConfirmedCompanionConsent"))
        #expect(iosApp.contains("companionSession"))
        #expect(iosApp.contains("companionSession.canRoute"))
        #expect(!iosApp.contains("try? keychainStore.delete()"))

        let privacyData = try Data(contentsOf: root.appendingPathComponent("ios/Shared/PrivacyInfo.xcprivacy"))
        let plist = try PropertyListSerialization.propertyList(from: privacyData, format: nil)
        let manifest = try #require(plist as? [String: Any])
        #expect((manifest["NSPrivacyTracking"] as? Bool) == false)
        let collected = try #require(manifest["NSPrivacyCollectedDataTypes"] as? [Any])
        #expect(collected.isEmpty)
    }

    @Test func legacyKeyboardPreferencesDecodeRequiresCompanionConsentReconfirmation() throws {
        let suite = "sussurro.tests.consent.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        // Legacy payload from 0.7.0 (20) before `companionConsentVersionStorage` existed keeps prior choices without auto-consenting.
        var baseline = IOSKeyboardPreferences()
        baseline.theme = .black
        baseline.companionPreferenceRaw = "auto"
        baseline.onboardingCompleted = true
        let encoded = try JSONEncoder().encode(baseline)
        var obj = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        obj.removeValue(forKey: "companionConsentVersionStorage")
        let legacyData = try JSONSerialization.data(withJSONObject: obj)
        defaults.set(legacyData, forKey: IOSKeyboardPreferences.storageKey)

        let decoded = IOSKeyboardPreferences.load(from: defaults)
        #expect(decoded.theme == .black)
        #expect(decoded.onboardingCompleted == true)
        #expect(decoded.companionConsentVersion == 0)
        #expect(!decoded.hasConfirmedCompanionConsent)

        var confirmed = decoded
        confirmed.companionConsentVersion = IOSKeyboardPreferences.currentCompanionConsentVersion
        confirmed.save(to: defaults)

        let reloaded = IOSKeyboardPreferences.load(from: defaults)
        #expect(reloaded.hasConfirmedCompanionConsent)
        #expect(reloaded.theme == .black)

        var revoked = reloaded
        revoked.companionConsentVersion = 0
        revoked.save(to: defaults)
        #expect(!IOSKeyboardPreferences.load(from: defaults).hasConfirmedCompanionConsent)
    }

    @MainActor @Test func learnedWordsPendingDataEnablesClearAndClearAllRemovesBothKeys() throws {
        let suite = "sussurro.tests.learned.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = LearnedWordsStore(suiteName: suite)
        store.recordStandingWord("SussurroTerm", sessionID: 1)
        #expect(store.count == 0)
        #expect(store.pendingCount == 1)
        #expect(store.hasStoredData == true)

        store.clearAll()
        #expect(store.count == 0)
        #expect(store.pendingCount == 0)
        #expect(store.hasStoredData == false)
        #expect(defaults.object(forKey: LearnedWordsStore.defaultsKey) == nil)
        #expect(defaults.object(forKey: LearnedWordsStore.pendingKey) == nil)
    }

    @MainActor @Test func learnedWordsReloadPrunesExpiredPendingEntries() throws {
        let suite = "sussurro.tests.learned.expired.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let currentDay = Int(Date().timeIntervalSince1970 / 86_400)
        let mixed: [String: LearnedWordsStore.PendingWord] = [
            "staleword": LearnedWordsStore.PendingWord(sessions: 1, keeps: 0, lastSeenDay: 1, lastSessionID: 1),
            "freshword": LearnedWordsStore.PendingWord(sessions: 1, keeps: 0, lastSeenDay: currentDay, lastSessionID: 2),
        ]
        let mixedData = try JSONEncoder().encode(mixed)
        defaults.set(mixedData, forKey: LearnedWordsStore.pendingKey)

        // Read-only observer reload() prunes expired items in memory without writing UserDefaults cross-process.
        let store = LearnedWordsStore(suiteName: suite)
        #expect(store.pendingCount == 1)
        #expect(store.hasStoredData == true)
        #expect(defaults.data(forKey: LearnedWordsStore.pendingKey) == mixedData)

        // Keyboard extension reload(prunePersisted: true) updates UserDefaults safely.
        store.reload(prunePersisted: true)
        let updatedData = try #require(defaults.data(forKey: LearnedWordsStore.pendingKey))
        let decodedUpdated = try JSONDecoder().decode([String: LearnedWordsStore.PendingWord].self, from: updatedData)
        #expect(decodedUpdated["staleword"] == nil)
        #expect(decodedUpdated["freshword"] != nil)

        let onlyExpired: [String: LearnedWordsStore.PendingWord] = [
            "expiredonly": LearnedWordsStore.PendingWord(sessions: 1, keeps: 0, lastSeenDay: 1, lastSessionID: 3),
        ]
        defaults.set(try JSONEncoder().encode(onlyExpired), forKey: LearnedWordsStore.pendingKey)
        store.reload(prunePersisted: false)
        #expect(store.pendingCount == 0)
        #expect(store.hasStoredData == true)
        #expect(defaults.object(forKey: LearnedWordsStore.pendingKey) != nil)

        store.clearAll()
        #expect(store.hasStoredData == false)
        #expect(defaults.object(forKey: LearnedWordsStore.pendingKey) == nil)

        defaults.set(try JSONEncoder().encode(onlyExpired), forKey: LearnedWordsStore.pendingKey)
        store.reload(prunePersisted: true)
        #expect(store.pendingCount == 0)
        #expect(store.hasStoredData == false)
        #expect(defaults.object(forKey: LearnedWordsStore.pendingKey) == nil)
    }

    @Test func iosSourceTargetsContainNoThirdPartyAIEndpoints() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let forbiddenHosts = [
            "api.openai.com",
            "api.cohere.com",
            "api.cohere.ai",
            "api.anthropic.com",
            "generativelanguage.googleapis.com",
        ]
        let fm = FileManager.default
        for relDir in ["Sources/SussurroCore", "ios"] {
            let base = root.appendingPathComponent(relDir, isDirectory: true)
            let enumerator = fm.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey])
            while let fileURL = enumerator?.nextObject() as? URL {
                guard fileURL.pathExtension == "swift",
                      !fileURL.path.contains("/SussurroIOSTests/") else { continue }
                let contents = try String(contentsOf: fileURL, encoding: .utf8)
                for host in forbiddenHosts {
                    #expect(!contents.localizedCaseInsensitiveContains(host), "Unexpected third-party AI host \(host) in \(fileURL.path)")
                }
            }
        }
    }
}
