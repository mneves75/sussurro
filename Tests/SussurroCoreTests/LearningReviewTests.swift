import Foundation
import Testing
@testable import SussurroCore

@MainActor
struct LearningReviewTests {
    @Test func reviewAndEraseDirectionalPairsAcrossWriters() throws {
        let suite = "sussurro.tests.learning.\(UUID().uuidString)"
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        func open() -> LearnedWordsStore {
            LearnedWordsStore(defaults: defaults, namespace: suite, generationDirectory: directory)
        }
        let host = open()
        let keyboard = open()
        #expect(!host.hasStoredData)
        let forward = RejectedCorrectionPair(typed: "regio", correction: "régio")
        let reverse = RejectedCorrectionPair(typed: "régio", correction: "regio")
        for _ in 0..<2 {
            keyboard.recordCorrectionRejection(typed: forward.typed, correction: forward.correction)
        }
        let first = host.review()
        #expect(first.words.isEmpty && first.pendingCount == 0 && first.hasStoredData)
        #expect(first.pairs == [forward])
        for _ in 0..<2 {
            keyboard.recordCorrectionRejection(typed: reverse.typed, correction: reverse.correction)
        }
        keyboard.learnExplicitly("TestWord")
        keyboard.recordStandingWord("QueuedWord", sessionID: 1)
        let unavailable = LearnedWordsStore(defaults: nil, namespace: suite, generationDirectory: directory)
        #expect(!unavailable.remove("TestWord"))
        #expect(!unavailable.removeRejection(forward))
        #expect(open().contains("TestWord"))
        #expect(open().rejectedPairs().contains(forward))
        let backup = try #require(defaults.persistentDomain(forName: suite))
        let generation = try #require(keyboard.currentGeneration)
        #expect(host.removeRejection(forward))
        #expect(keyboard.rejectedPairs() == [reverse])
        #expect(keyboard.currentGeneration != generation)
        let suspended = try #require(keyboard.currentGeneration)
        #expect(host.remove("testword"))
        keyboard.recordStandingWord("TestWord", sessionID: 2, generation: suspended)
        #expect(keyboard.allWords().isEmpty)
        #expect(keyboard.pendingCount == 1)
        #expect(open().rejectedPairs() == [reverse])
        defaults.setPersistentDomain(backup, forName: suite)
        let restored = open().review()
        #expect(restored.words.isEmpty && restored.pendingCount == 0 && restored.pairs.isEmpty)
        #expect(restored.hasStoredData)
        #expect(host.clearAll())
        #expect(!open().hasStoredData)
    }

    @Test func aPausedWriterCannotRecreateAnErasedPairOrLearnWhileOff() throws {
        let suite = "sussurro.tests.learning." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let writer = LearnedWordsStore(suiteName: suite)
        let reviewer = LearnedWordsStore(suiteName: suite)
        let old = try #require(writer.currentGeneration)
        writer.learnExplicitly("Pipoco")
        #expect(reviewer.clearAll())
        writer.learnExplicitly("Pipoco", generation: old)
        for _ in 0..<2 {
            writer.recordCorrectionRejection(typed: "bota", correction: "bots", generation: old)
        }
        #expect(!reviewer.review().hasStoredData)
        var prefs = IOSKeyboardPreferences()
        prefs.typing.learnsTyping = false
        prefs.save(to: defaults)
        writer.learnExplicitly("Pipoco")
        writer.recordStandingWord("Pipoca", sessionID: 2)
        writer.recordCorrectionRejection(typed: "bota", correction: "bots")
        #expect(!reviewer.review().hasStoredData)
        prefs.typing.learnsTyping = true
        prefs.save(to: defaults)
        writer.learnExplicitly("Pipoco")
        #expect(reviewer.review().words == ["Pipoco"])
        prefs.typing.learnsTyping = false
        prefs.save(to: defaults)
        #expect(writer.suggestionSnapshot().words.isEmpty)
        #expect(reviewer.review().words == ["Pipoco"])
        #expect(reviewer.remove("Pipoco"))
    }

    @Test func aNewEpochCannotOverwriteRetainedRecordsBeforeDefaultsCatchUp() throws {
        let suite = "sussurro.tests.learning." + UUID().uuidString
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        func open() -> LearnedWordsStore {
            LearnedWordsStore(defaults: defaults, namespace: suite, generationDirectory: directory)
        }
        let host = open()
        host.learnExplicitly("KeepThis")
        host.learnExplicitly("ForgetThis")
        host.recordStandingWord("StillPending", sessionID: 1)
        let keyboard = open()
        let stale = try #require(defaults.persistentDomain(forName: suite))
        #expect(host.remove("ForgetThis"))
        let retained = try #require(defaults.persistentDomain(forName: suite))

        // Simulate an extension whose defaults still show the previous generation,
        // then one with the new vocabulary but an old or missing pending envelope.
        defaults.setPersistentDomain(stale, forName: suite)
        keyboard.reload(prunePersisted: true)
        #expect(keyboard.currentGeneration == nil)
        keyboard.learnExplicitly("TooEarly")
        keyboard.recordCorrectionRejection(typed: "faca", correction: "faça")
        #expect(!keyboard.remove("KeepThis"))
        let original = try #require(stale[LearnedWordsStore.defaultsKey] as? Data)
        #expect(defaults.data(forKey: LearnedWordsStore.defaultsKey) == original)
        #expect(defaults.object(forKey: LearnedWordsStore.rejectionsKey) == nil)
        defaults.set(retained[LearnedWordsStore.defaultsKey], forKey: LearnedWordsStore.defaultsKey)
        #expect(open().currentGeneration == nil)
        defaults.removeObject(forKey: LearnedWordsStore.pendingKey)
        defaults.set(retained[LearnedWordsStore.rejectionsKey], forKey: LearnedWordsStore.rejectionsKey)
        #expect(open().currentGeneration == nil)

        defaults.setPersistentDomain(retained, forName: suite)
        keyboard.learnExplicitly("AfterSync")
        #expect(open().allWords() == ["KeepThis", "AfterSync"])
        #expect(open().pendingCount == 1)
        keyboard.learnExplicitly("StillPending")
        #expect(open().pendingCount == 0)
        #expect(open().contains("StillPending"))
        defaults.setPersistentDomain(stale, forName: suite)
        #expect(open().clearAll())
        #expect(!open().hasStoredData)
        keyboard.learnExplicitly("NewStart")
        #expect(open().allWords() == ["NewStart"])
    }

    @Test func oldTypingPreferencesKeepExplicitChoices() throws {
        let old = #"{"language":"enUS","autocorrection":false,"predictWithAppleIntelligence":true}"#
        var prefs = try JSONDecoder().decode(KeyboardTypingPreferences.self, from: Data(old.utf8))
        #expect(prefs.learnsTyping && !prefs.calibrateTouches && !prefs.previewLocalDictation)
        #expect(!prefs.autocorrection && prefs.predictWithAppleIntelligence && prefs.language == .enUS)
        prefs.learnsTyping = false
        prefs.previewLocalDictation = true
        prefs.calibrateTouches = true
        let data = try JSONEncoder().encode(prefs)
        #expect(try JSONDecoder().decode(KeyboardTypingPreferences.self, from: data) == prefs)
    }
}
