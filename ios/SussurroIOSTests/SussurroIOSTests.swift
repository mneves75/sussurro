import AVFoundation
import Foundation
import Metal
import SussurroCore
import SwiftUI
import Testing
import UIKit
import WebKit
@testable import SussurroIOS

private final class TestBundleAnchor {}

private final class KeyTouch: UITouch {
    var point = CGPoint.zero
    var time: TimeInterval = 0
    override var timestamp: TimeInterval { time }
    override func location(in view: UIView?) -> CGPoint { point }
}

@MainActor
private final class KeyRecorder: SussurroKeyPlaneDelegate {
    var actions: [SussurroKeyPlaneView.Action] = []
    var swipes = 0
    let canUndoGlide = false
    let startsWord = true
    var glideTarget: KeyboardDocumentSnapshot?
    var screen = KeyboardMetrics.Environment(isPad: false, isFloating: false, isLandscape: false, containerWidth: 390, screenMaxDimension: 844)
    func finishGlide(_ path: [CGPoint], centers: [Character: CGPoint], target: KeyboardDocumentSnapshot) {
        swipes += 1
    }
    func keyPlane(_ plane: SussurroKeyPlaneView, didPerform action: SussurroKeyPlaneView.Action) {
        actions.append(action)
        if action == .layerSwitch(.numbers) { configure(plane, .numbers) }
        if action == .space { configure(plane, .lettersLower) }
    }
    func configure(_ view: SussurroKeyPlaneView, _ layer: KeyboardLayoutEngine.Plane) {
        let metrics = KeyboardMetrics.resolve(screen), width = screen.containerWidth
        let rows = KeyboardLayoutEngine(plane: layer).rowsForCurrentPlane()
        view.frame.size = CGSize(width: width, height: metrics.keyPlaneHeight(rowCount: rows.count))
        let keys = SussurroKeyboardLayout.layoutKeys(rows: rows, width: width, metrics: metrics, showGlobe: true)
        view.configure(keys: keys, metrics: metrics, shiftState: .lower, spaceLabel: "Space",
                       returnLabel: "Return", returnUsesAction: false, language: .system)
    }
}

private struct LexiconOnlyChecker: KeyboardSpellChecking {
    func isWordValid(_ word: String, language: String) -> Bool { false }
    func guesses(forWord word: String, language: String) -> [String] { [] }
}

/// A private folder standing in for the App Group inbox.
private struct SyntheticInbox {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)

    init() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    @discardableResult
    func addAudio(_ name: String, frames: AVAudioFrameCount = 1600) throws -> URL {
        let file = url.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: file)
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        // The file is finished when the writer is released at the end of this scope.
        try AVAudioFile(forWriting: file, settings: format.settings).write(from: buffer)
        return file
    }

    func files() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: url.path))?.sorted() ?? []
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
    }
}

struct SussurroIOSTests {
    #if targetEnvironment(simulator)
    @MainActor @Test func delayedProgressCancelsFastActionsAndClearsAfterCompletion() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        var changes: [Bool] = []
        let visible = Binding<Bool>(get: { changes.last ?? false }, set: { changes.append($0) })
        func content(_ busy: Bool) -> some View {
            Text("Synthetic").delayedProgress(while: busy, visible: visible)
        }
        let host = UIHostingController(rootView: content(true))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(50))
        host.rootView = content(false)
        try await Task.sleep(for: .milliseconds(250))
        #expect(!changes.contains(true))
        host.rootView = content(true)
        try await Task.sleep(for: .milliseconds(400))
        #expect(changes.last == true)
        host.rootView = content(false)
        try await Task.sleep(for: .milliseconds(150))
        #expect(changes.last == false)
    }

    @MainActor @Test func dictionaryUndoRestoresSavedOrderAndRespectsNewerEdits() throws {
        let suite = "test.dictionary." + UUID().uuidString
        let bridge = KeyboardBridgeStore(appGroupID: suite)
        let defaults = try #require(bridge.sharedDefaults)
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(bridge: bridge)
        let words = ["TestAlpha", "TestBeta", "TestGamma"]
        model.personalVocabulary = words
        let rule = ReplacementRule(find: "Synthetic", replace: "Example")
        model.replacementRules = [rule]
        model.persistSettings()
        let batch = AppModel.DictionaryRemoval.words([(0, words[0]), (2, words[2])])
        model.removeDictionaryItems(batch)
        #expect(AppSettings.load(from: defaults).personalVocabulary == [words[1]])
        model.addVocabularyWord("TestDelta")
        #expect(model.restoreDictionaryItems(batch))
        #expect(model.restoreDictionaryItems(batch))
        #expect(AppSettings.load(from: defaults).personalVocabulary == words + ["TestDelta"])

        let deletion = AppModel.DictionaryRemoval.rule(0, rule)
        model.removeDictionaryItems(deletion)
        #expect(AppSettings.load(from: defaults).ruleTombstones.contains { $0.id == rule.id })
        #expect(model.restoreDictionaryItems(deletion))
        let reloaded = AppModel(bridge: bridge)
        #expect(reloaded.replacementRules == [rule])
        #expect(reloaded.personalVocabulary == words + ["TestDelta"])
        model.removeDictionaryItems(deletion)
        model.addReplacementRule(find: rule.find.lowercased(), replace: "Newer")
        #expect(!model.restoreDictionaryItems(deletion))
        #expect(AppSettings.load(from: defaults).replacementRules.map(\.replace) == ["Newer"])
    }
    #endif

    @MainActor @Test func sharingRecordsOnlyTheSurfaceAndSystemOutcome() throws {
        let marker = "SyntheticTranscript-" + UUID().uuidString
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(marker + ".txt")
        try Data(marker.utf8).write(to: file, options: .atomic)
        defer { try? FileManager.default.removeItem(at: file) }
        let home = TranscriptShare.home(marker).activityController()
        let history = TranscriptShare.history(file).activityController()
        let textDone = try #require(home.completionWithItemsHandler)
        let fileDone = try #require(history.completionWithItemsHandler)
        textDone(nil, true, nil, nil)
        fileDone(nil, false, nil, nil)
        fileDone(nil, false, nil, NSError(domain: marker, code: 1))
        let events = SecurityAuditLog.shared.snapshot().suffix(3)
        #expect(events.map(\.origin) == [.iosHome, .iosHistory, .iosHistory])
        #expect(events.map(\.outcome) == [.success, .cancelled, .failure])
        #expect(events.allSatisfy { $0.action == .transcriptExport && !$0.formattedLine.contains(marker) })
    }

    @MainActor @Test func dictationFeedbackFollowsTheFixedButton() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let model = AppModel()
        let host = UIHostingController(rootView: HexHomeIOSView(model: model)
            .environment(\.horizontalSizeClass, .compact)
            .frame(width: 375, height: 600))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(250))
        func scrollingView(in view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height {
                return scroll
            }
            for child in view.subviews {
                if let found = scrollingView(in: child) { return found }
            }
            return nil
        }
        let scroll = try #require(scrollingView(in: host.view))
        func showSettings() {
            scroll.contentOffset.y = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
        }
        try #require(model.work.prepare() == true)
        model.work.startMicrophone(jobID: nil)
        try await Task.sleep(for: .milliseconds(150))
        showSettings()
        let settingsOffset = scroll.contentOffset.y
        try #require(settingsOffset > 100)
        await model.stopAndTranscribe()
        try await Task.sleep(for: .milliseconds(250))
        #expect(!model.statusText.isEmpty)
        #expect(scroll.contentOffset.y < settingsOffset - 80, "Stopping without audio should reveal the status")

        try #require(model.work.beginImport() == true)
        try await Task.sleep(for: .milliseconds(150))
        showSettings()
        model.polishMode = .off
        model.formatting = DictationFormattingOptions(style: .polished)
        model.replacementRules = []
        model.personalVocabulary = []
        let empty = await model.formattedTranscript("  \n", language: .pt)
        #expect(empty == nil)
        let text = await model.formattedTranscript("Uma frase de teste.", language: .pt)
        model.lastTranscript = try #require(text)
        #expect(model.lastTranscript == "Uma frase de teste.")
        model.work.finish()
        try await Task.sleep(for: .milliseconds(250))
        #expect(scroll.contentOffset.y < settingsOffset - 80, "A completed transcript should be visible above settings")
    }

    @MainActor @Test func homeStopFinishesTheWarmJobEvenWithoutSamples() async throws {
        let bridge = KeyboardBridgeStore()
        let defaults = try #require(bridge.sharedDefaults)
        let key = "sussurro.keyboard.snapshot"
        let previous = defaults.data(forKey: key)
        defer { defaults.set(previous, forKey: key) }
        let model = AppModel()
        let job = KeyboardCommand(kind: .start, jobID: UUID().uuidString)
        let started = model.work.startWarm(job)
        try #require(started)
        await model.stopAndTranscribe(warmJobID: "stale")
        #expect(model.isRecording)
        model.lastTranscript = "Synthetic previous result"
        let saved = await model.toggleRecording()
        #expect(!saved)
        #expect(!model.isRecording && !model.isTranscribing)
        let snapshot = try #require(bridge.readSnapshot())
        #expect(snapshot.jobID == job.jobID)
        #expect(snapshot.state == .failed)
        #expect(snapshot.transcript == nil)
        await model.stopAndTranscribe(warmJobID: job.jobID)
        #expect(bridge.readSnapshot() == snapshot)
    }

    #if targetEnvironment(simulator) // it writes a stand-in model and pairing where a phone keeps the real ones
    /// A warm dictation has no live preview, so the engine must start loading at Start, while the person speaks.
    @MainActor @Test(.serialized, arguments: [(SupportedLanguage.en, false), (.pt, false), (.en, true)])
    func warmKeyboardStartLoadsTheLocalEngineBeforeStop(_ language: SupportedLanguage, _ pairedMac: Bool) async throws {
        let fm = FileManager.default
        // An empty stand-in for Kirinki, which is English only. Loading it fails, which still shows that a load began.
        let folder = KirinkiCoreMLModelStore.defaultDirectory()
        let standIn = !fm.fileExists(atPath: folder.path)
        defer { if standIn { try? fm.removeItem(at: folder) } }
        if standIn {
            for name in KirinkiCoreMLModelStore.requiredBundles {
                try fm.createDirectory(at: folder.appendingPathComponent(name), withIntermediateDirectories: true)
            }
            try Data("[]".utf8).write(to: folder.appendingPathComponent(KirinkiCoreMLModelStore.parakeetVocabName))
            try Data(String(repeating: "a", count: 64).utf8)
                .write(to: folder.appendingPathComponent(KirinkiCoreMLModelStore.completeMarker))
        }

        let bridge = KeyboardBridgeStore()
        let defaults = try #require(bridge.sharedDefaults)
        let key = "sussurro.keyboard.snapshot"
        let previous = defaults.data(forKey: key)
        defer { defaults.set(previous, forKey: key) }
        let model = try pairedMac ? Self.pairedAppModel(defaults) : AppModel()
        try #require(model.canUsePairedCompanion == pairedMac)
        model.warmMachine.apply(.updateMicAuthorization(true))
        model.warmMachine.apply(.enableWarm)
        let jobID = UUID().uuidString
        await model.handleWarmKeyboardCommand(KeyboardCommand(kind: .start, jobID: jobID, language: language))
        #expect(model.work.warmJobID == jobID)
        #expect(bridge.readSnapshot()?.state == .recording)

        let loads = language == .en && !pairedMac
        var status = await model.kirinkiActor.status()
        for _ in 0..<(loads ? 500 : 30) where status == .unloaded {
            try await Task.sleep(for: .milliseconds(10))
            status = await model.kirinkiActor.status()
        }
        #expect((status != .unloaded) == loads)

        await model.handleWarmKeyboardCommand(KeyboardCommand(kind: .cancel, jobID: jobID, language: language))
        #expect(model.work.phase == .idle)
    }

    /// A host already paired with a synthetic Mac. The stored pairing is gone again before this returns.
    @MainActor private static func pairedAppModel(_ defaults: UserDefaults) throws -> AppModel {
        let keychain = CompanionKeychainStore()
        try #require(keychain.load() == nil, "Never replace a real pairing")
        let previous = defaults.data(forKey: IOSKeyboardPreferences.storageKey)
        defer {
            try? keychain.delete()
            defaults.set(previous, forKey: IOSKeyboardPreferences.storageKey)
        }
        try keychain.save(CompanionPairingRecord(
            host: "127.0.0.1", port: 1, certSHA256: String(repeating: "a", count: 64),
            bearerToken: "test", serverName: "Test Mac"
        ))
        var prefs = IOSKeyboardPreferences.load(from: defaults)
        prefs.companionConsentVersion = IOSKeyboardPreferences.currentCompanionConsentVersion
        prefs.companionPreferenceRaw = CompanionEnginePreference.auto.rawValue
        prefs.save(to: defaults)
        return AppModel()
    }
    #endif

    @MainActor @Test func overlappingTapsFollowTheNewLayerAndOffKeyboardReleasesCancel() throws {
        let recorder = KeyRecorder()
        let plane = SussurroKeyPlaneView(frame: .zero)
        plane.delegate = recorder
        recorder.configure(plane, .lettersLower)
        func touch(_ label: String) throws -> KeyTouch {
            let frame = try #require(plane.keys.first { $0.rawLabel == label }?.frame)
            let touch = KeyTouch()
            touch.point = CGPoint(x: frame.midX, y: frame.midY)
            return touch
        }
        let numberLayer = try touch("123")
        let firstDigit = try touch("q")
        let letter = try touch("m")
        plane.touchesBegan([numberLayer], with: nil)
        plane.touchesBegan([firstDigit], with: nil)
        plane.touchesEnded([firstDigit], with: nil)
        plane.touchesEnded([numberLayer], with: nil)
        #expect(recorder.actions == [.layerSwitch(.numbers), .character("1")])

        recorder.actions.removeAll()
        let space = try touch("space")
        plane.touchesBegan([space], with: nil)
        plane.touchesBegan([letter], with: nil)
        plane.touchesEnded([space], with: nil)
        plane.touchesEnded([letter], with: nil)
        #expect(recorder.actions == [.space, .character("m")])

        recorder.actions.removeAll()
        let cancelled = try touch("a")
        plane.touchesBegan([cancelled], with: nil)
        cancelled.point.y = -100
        plane.touchesMoved([cancelled], with: nil)
        plane.touchesEnded([cancelled], with: nil)
        #expect(recorder.actions.isEmpty && recorder.swipes == 0)
    }

    /// “De”, “as” and “se” only cross one key. Every pair of neighbors must count as a swipe, and a drifting tap must not.
    /// Keys are much wider than high on an iPhone in landscape and on an iPad.
    @MainActor @Test(arguments: [
        KeyboardMetrics.Environment(isPad: false, isFloating: false, isLandscape: false, containerWidth: 390, screenMaxDimension: 844),
        .init(isPad: false, isFloating: false, isLandscape: true, containerWidth: 852, screenMaxDimension: 852),
        .init(isPad: false, isFloating: false, isLandscape: true, containerWidth: 932, screenMaxDimension: 932),
        .init(isPad: false, isFloating: false, isLandscape: true, containerWidth: 956, screenMaxDimension: 956),
        .init(isPad: true, isFloating: false, isLandscape: false, containerWidth: 1024, screenMaxDimension: 1366),
        .init(isPad: true, isFloating: false, isLandscape: true, containerWidth: 1366, screenMaxDimension: 1366),
        .init(isPad: true, isFloating: true, isLandscape: false, containerWidth: 320, screenMaxDimension: 1366)
    ])
    func neighboringKeysMakeASwipe(_ screen: KeyboardMetrics.Environment) throws {
        let recorder = KeyRecorder()
        recorder.screen = screen
        recorder.glideTarget = KeyboardDocumentSnapshot(documentID: UUID(), beforeInput: "", selectedText: nil, afterInput: nil)
        let plane = SussurroKeyPlaneView(frame: .zero)
        plane.delegate = recorder
        recorder.configure(plane, .lettersLower)
        let letters = plane.keys.filter { $0.character?.first?.isLetter == true }
        #expect(letters.count == 26)
        func slide(from start: CGPoint, by distance: CGVector) {
            let touch = KeyTouch()
            touch.point = start
            plane.touchesBegan([touch], with: nil)
            for step in 1...6 {
                touch.point = CGPoint(x: start.x + distance.dx * CGFloat(step) / 6, y: start.y + distance.dy * CGFloat(step) / 6)
                touch.time += 1 / 60
                plane.touchesMoved([touch], with: nil)
            }
            plane.touchesEnded([touch], with: nil)
        }
        for key in letters {
            let center = CGPoint(x: key.frame.midX, y: key.frame.midY)
            for other in letters where other.id != key.id {
                let distance = CGVector(dx: other.frame.midX - center.x, dy: other.frame.midY - center.y)
                guard hypot(distance.dx, distance.dy) < key.frame.width * 1.75 else { continue }
                recorder.swipes = 0
                recorder.actions = []
                slide(from: center, by: distance)
                #expect(recorder.swipes == 1 && recorder.actions.isEmpty, "\(key.rawLabel) to \(other.rawLabel)")
            }
            recorder.swipes = 0
            recorder.actions = []
            slide(from: center, by: CGVector(dx: key.frame.width * 0.45, dy: 0))
            #expect(recorder.swipes == 0 && recorder.actions == [.character(key.rawLabel)], "A tap on \(key.rawLabel)")
        }
    }

    @MainActor @Test func doubleTapShortcutsRequireConsecutiveKeys() {
        var engine = KeyboardLayoutEngine()
        engine.toggleShift(at: 100)
        _ = engine.handleSpaceTap(contextBefore: "oi", at: 100.1)
        engine.toggleShift(at: 100.2)
        #expect(engine.plane != .capsLock)
        let insertedPeriod = engine.handleSpaceTap(contextBefore: "oi ", at: 100.3)
        #expect(!insertedPeriod)
    }

    @MainActor @Test func undoCannotRewriteAnotherOccurrenceOfTheCorrectedWord() throws {
        let input = UITextView()
        input.text = "Agora faca"
        let target = KeyboardDocumentSnapshot(documentID: UUID(), beforeInput: input.text, selectedText: nil, afterInput: nil)
        let choice = KeyboardSuggestion(displayText: "faça", replacement: "faça", kind: .primary(autoReplace: true))
        let edit = try #require(choice.commit(token: "faca", boundary: " ", target: target, current: target, before: input.text, input: input))
        for text in ["Agora faça outra coisa. Por favor, faça ", "Agora faça outra coisa. Agora faça "] {
            input.text = text
            input.selectedRange = NSRange(location: text.utf16.count, length: 0)
            let moved = KeyboardDocumentSnapshot(documentID: target.documentID, beforeInput: text, selectedText: nil, afterInput: nil)
            #expect(!edit.revert(at: moved, before: text, keepBoundary: false, input: input))
            #expect(input.text == text)
        }
        input.text = "Agora faça "
        for other in [
            KeyboardDocumentSnapshot(documentID: UUID(), beforeInput: input.text, selectedText: nil, afterInput: nil),
            KeyboardDocumentSnapshot(documentID: target.documentID, beforeInput: input.text, selectedText: "a", afterInput: nil),
            KeyboardDocumentSnapshot(documentID: target.documentID, beforeInput: input.text, selectedText: nil, afterInput: "b")
        ] {
            #expect(!edit.revert(at: other, before: input.text, keepBoundary: true, input: input))
        }
        let original = KeyboardDocumentSnapshot(documentID: target.documentID, beforeInput: input.text, selectedText: nil, afterInput: nil)
        #expect(edit.revert(at: original, before: input.text, keepBoundary: true, input: input))
        #expect(input.text == "Agora faca ")
    }

    @MainActor @Test(arguments: [SupportedLanguage.pt, .en], ["Agora", "Uma vez quero que você"])
    func contextualCorrectionCommitsAndRevertsInUIKit(_ language: SupportedLanguage, _ prefix: String) throws {
        var engine = KeyboardAutocorrectEngine()
        let strip = SussurroStripView(frame: CGRect(x: 0, y: 0, width: 390, height: 48))
        let input = UITextView()
        let id = UUID()
        func snapshot(_ after: String = "") -> KeyboardDocumentSnapshot {
            .init(documentID: id, beforeInput: input.text, selectedText: nil, afterInput: after)
        }
        func refresh() throws -> KeyboardSuggestion {
            strip.setSuggestions(engine.suggestions(contextBefore: input.text, primaryLanguage: language,
                checker: UITextCheckerBridge(), learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: []))
            return try #require(strip.primarySuggestion)
        }
        for boundary in [" ", ".", ",", "!", "?", "\n"] {
            input.text = prefix + " faca"
            input.selectedRange = NSRange(location: input.text.utf16.count, length: 0)
            let target = snapshot()
            let choice = try refresh()
            #expect(choice.willAutoReplace && choice.replacement == "faça")
            #expect(choice.commit(token: "faca", boundary: boundary, target: target, current: snapshot("s"), before: input.text, input: input) == nil)
            let inside = snapshot("s")
            #expect(choice.commit(token: "faca", boundary: boundary, target: inside, current: inside, before: input.text, input: input) == nil)
            let edit = try #require(choice.commit(token: "faca", boundary: boundary, target: target, current: snapshot(), before: input.text, input: input))
            #expect(input.text == prefix + " faça" + boundary)
            #expect(!edit.revert(at: snapshot(), before: boundary, keepBoundary: false, input: input))
            #expect(input.text == prefix + " faça" + boundary)
            #expect(edit.revert(at: snapshot(), before: input.text, keepBoundary: false, input: input))
            #expect(input.text == prefix + " faca")
        }
        input.text = "uma faca"
        let noun = try refresh()
        #expect(!noun.willAutoReplace && noun.replacement == "faça")
        engine.isAutocorrectEnabled = false
        input.text = prefix + " faca"
        let disabled = try refresh()
        #expect(!disabled.willAutoReplace)
    }

    @MainActor @Test func keyboardKeepsTypeAndHeightAcrossPlanes() {
        #expect(SussurroKeyPlaneView.characterFont("A") == SussurroKeyPlaneView.characterFont("a"))
        var keyboard = KeyboardLayoutEngine(plane: .lettersUpper)
        keyboard.applyAutoCapitalization(contextBefore: "meio da frase ")
        #expect(keyboard.plane == .lettersLower)
        for plane in [KeyboardLayoutEngine.Plane.lettersLower, .lettersUpper, .capsLock, .numbers, .symbols] {
            keyboard.plane = plane
            for numbers in [true, false] {
                let rows = keyboard.rowsForCurrentPlane(includeNumberRow: numbers, includeEmojiKey: true)
                #expect(rows.count == (numbers ? 5 : 4))
                #expect(Set(rows).count == rows.count)
            }
        }
    }

    @MainActor @Test func shiftDoubleTapWorksAtSentenceStartAndNeverAcrossAnEdit() {
        for context in ["", "mid sentence "] {
            var keyboard = KeyboardLayoutEngine()
            keyboard.applyAutoCapitalization(contextBefore: context)
            keyboard.toggleShift(at: 100)
            keyboard.applyAutoCapitalization(contextBefore: context)
            keyboard.toggleShift(at: 100.2)
            #expect(keyboard.plane == .capsLock)
            keyboard.toggleShift(at: 101)
            keyboard.toggleShift(at: 102)
            keyboard.didTypeCharacter()
            keyboard.toggleShift(at: 102.15)
            #expect(keyboard.plane == .lettersUpper)
        }
    }

    @MainActor @Test func keyboardRepaintsInPlaceWhenWindowStyleChanges() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.overrideUserInterfaceStyle = .light
        window.isHidden = false
        defer { window.isHidden = true }

        let metrics = KeyboardMetrics.resolve(.init(isPad: false, isFloating: false,
            isLandscape: false, containerWidth: 390, screenMaxDimension: 844))
        let rows = KeyboardLayoutEngine().rowsForCurrentPlane(includeNumberRow: false, includeEmojiKey: true)
        let keys = SussurroKeyboardLayout.layoutKeys(rows: rows, width: 390, metrics: metrics, showGlobe: true)
        let frame = CGRect(x: 0, y: 0, width: 390, height: metrics.keyPlaneHeight(rowCount: rows.count))
        let input = KeyboardInputView(frame: CGRect(x: 0, y: 0, width: frame.width,
            height: frame.height + metrics.stripHeight), inputViewStyle: .keyboard)
        let strip = SussurroStripView(frame: CGRect(x: 0, y: 0, width: frame.width, height: metrics.stripHeight))
        let plane = SussurroKeyPlaneView(frame: frame.offsetBy(dx: 0, dy: metrics.stripHeight))
        strip.setVoiceKey(status: .ready, language: .pt, uiLanguage: .ptBR)
        strip.setSuggestions([
            .init(displayText: "cafe", replacement: "cafe", kind: .keepLiteral),
            .init(displayText: "café", replacement: "café", kind: .primary(autoReplace: true)),
            .init(displayText: "cafés", replacement: "cafés", kind: .secondary)
        ])
        host.view.addSubview(input)
        input.addSubview(strip)
        input.addSubview(plane)
        plane.configure(keys: keys, metrics: metrics, shiftState: .lower, spaceLabel: "espaço",
                        returnLabel: "retorno", returnUsesAction: false, language: .system)
        input.onAppearanceChange = { [weak input] in
            guard let input else { return }
            let palette = SussurroKeyboardPalette.make(theme: .automatic, traitCollection: input.traitCollection)
            plane.apply(palette: palette)
            strip.apply(palette: palette)
        }
        input.onAppearanceChange?()
        let firstKey = try #require(plane.accessibilityElements?.first as? UIAccessibilityElement)

        // Compare each transparent surface separately. A backdrop change alone must not pass.
        func snapshot(_ name: String) throws -> (keys: Data, bar: Data) {
            window.layoutIfNeeded()
            func render(_ view: UIView) -> UIImage {
                view.layer.displayIfNeeded()
                return UIGraphicsImageRenderer(size: view.bounds.size).image { view.layer.render(in: $0.cgContext) }
            }
            let keys = render(plane)
            let bar = render(strip)
            let image = UIGraphicsImageRenderer(size: input.bounds.size).image { context in
                UIColor(sussurroHex: input.traitCollection.userInterfaceStyle == .dark ? 0x17181A : 0xDFE1E6).setFill()
                context.fill(input.bounds)
                bar.draw(at: strip.frame.origin)
                keys.draw(at: plane.frame.origin)
            }
            Attachment.record(try #require(image.pngData()), named: name)
            return (try #require(keys.pngData()), try #require(bar.pngData()))
        }

        let light = try snapshot("same-input-light.png")
        window.overrideUserInterfaceStyle = .dark
        let dark = try snapshot("same-input-dark.png")
        #expect(input.traitCollection.userInterfaceStyle == .dark)
        #expect(light.keys != dark.keys)
        #expect(light.bar != dark.bar)
        #expect(plane.frame == frame.offsetBy(dx: 0, dy: metrics.stripHeight))
        window.overrideUserInterfaceStyle = .light
        let restored = try snapshot("same-input-restored.png")
        #expect(input.traitCollection.userInterfaceStyle == .light)
        #expect(light.keys == restored.keys)
        #expect(light.bar == restored.bar)
        #expect(plane.accessibilityElements?.first as? UIAccessibilityElement === firstKey)
    }

    @MainActor @Test func keyboardFramesAndAppearance() throws {
        let light = UITraitCollection(userInterfaceStyle: .light)
        let dark = UITraitCollection(userInterfaceStyle: .dark)
        for traits in [light, dark] {
            let automatic = SussurroKeyboardPalette.make(theme: .automatic, traitCollection: traits)
            #expect(automatic.functionFill == automatic.keyFill)
            #expect(automatic.keyText == (traits.userInterfaceStyle == .dark ? UIColor.white : UIColor.black))
        }
        let contrast = UITraitCollection { traits in
            traits.userInterfaceStyle = .dark
            traits.accessibilityContrast = .high
        }
        let solid = SussurroKeyboardPalette.make(theme: .automatic, traitCollection: contrast)
        #expect(solid.keyFill.cgColor.alpha == 1)
        #expect(solid.keyTextMuted == solid.keyText)
        for theme in KeyboardColorTheme.allCases where theme != .automatic {
            let day = SussurroKeyboardPalette.make(theme: theme, traitCollection: light)
            let night = SussurroKeyboardPalette.make(theme: theme, traitCollection: dark)
            #expect(day.keyFill == night.keyFill)
            #expect(day.keyText == night.keyText)
            #expect(day.textBase != night.textBase)
            #expect(day.menuFill != night.menuFill)
        }
        for (width, pad, landscape) in [(320, false, false), (430, false, false), (852, false, true),
                                         (375, true, false), (1024, true, false), (1366, true, true)] {
            let metrics = KeyboardMetrics.resolve(.init(isPad: pad, isFloating: pad && width < 520,
                isLandscape: landscape, containerWidth: CGFloat(width), screenMaxDimension: 932))
            for plane in KeyboardLayoutEngine.Plane.allCases {
                let engine = KeyboardLayoutEngine(plane: plane)
                let rows = engine.rowsForCurrentPlane(includeNumberRow: true, includeEmojiKey: true)
                let keys = SussurroKeyboardLayout.layoutKeys(rows: rows, width: CGFloat(width), metrics: metrics, showGlobe: true)
                let size = CGSize(width: CGFloat(width), height: metrics.keyPlaneHeight(rowCount: rows.count))
                for key in keys {
                    #expect(CGRect(origin: .zero, size: size).contains(key.frame))
                    let center = CGPoint(x: key.frame.midX, y: key.frame.midY)
                    #expect(SussurroKeyboardLayout.key(at: center, in: keys)?.id == key.id)
                }
                guard plane != .capsLock else { continue }
                let view = SussurroKeyPlaneView(frame: CGRect(origin: .zero, size: size))
                let isDark = plane == .lettersLower
                view.apply(palette: .make(theme: .automatic, traitCollection: isDark ? dark : light))
                view.configure(keys: keys, metrics: metrics, shiftState: isDark ? .lower : .upper,
                    spaceLabel: "espaço", returnLabel: "Enviar", returnUsesAction: true,
                    language: .system)
                #expect(view.accessibilityElements?.count == keys.count)
                let image = UIGraphicsImageRenderer(size: size).image { context in
                    UIColor(sussurroHex: isDark ? 0x17181A : 0xDFE1E6).setFill()
                    context.fill(view.bounds)
                    view.layer.render(in: context.cgContext)
                }
                let data = try #require(image.pngData())
                Attachment.record(data, named: "keys-\(width)-\(plane.rawValue).png")
            }
        }
    }

    // The iOS targets have no iCloud entitlement, and CKContainer.default() raises CKException without one.
    // A sync setting saved by an earlier build must not crash every launch.
    @MainActor @Test func launchWithSavedICloudSettingNeverStartsCloudKit() async throws {
        let defaults = try #require(KeyboardBridgeStore().sharedDefaults)
        let saved = AppSettings.load(from: defaults)
        defer { saved.save(to: defaults) }
        var settings = saved
        settings.iCloudSyncEnabled = true
        settings.save(to: defaults)

        await AppModel().bootstrap()
    }

    @MainActor @Test func failedModelSourcesReleaseTheirProgress() async throws {
        let model = AppModel()
        let valid = "https://example.org/model.zip"
        #expect(AppModel.ModelSource.mirrorURL(" \(valid)\n")?.absoluteString == valid)
        for input in ["", "http://example.org/model.zip", "https:///model.zip"] {
            try #require(AppModel.ModelSource.mirrorURL(input) == nil)
            await model.installCoreML(.mirror(input))
            #expect(!model.isInstallingCoreML)
            #expect(model.coreMLInstallMessage.contains("HTTPS"))
        }

        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).zip")
        await model.installCoreML(.archive(missing))
        let failure = model.coreMLInstallMessage
        await Task.yield()
        #expect(!model.isInstallingCoreML)
        #expect(!failure.isEmpty && !failure.contains("HTTPS"))
        #expect(model.coreMLInstallMessage == failure)
        try #require(model.work.beginRemoval() == true)
        #expect(model.isInstallingCoreML)
        await model.installCoreML(.mirror(""))
        #expect(model.coreMLInstallMessage == failure)
        model.work.finish()
        #expect(!model.isInstallingCoreML)
    }

    @MainActor @Test func keyboardHandoffTakesPriorityOverRecovery() async throws {
        let model = AppModel()
        let bridge = KeyboardBridgeStore()
        let defaults = try #require(bridge.sharedDefaults)
        let key = "sussurro.keyboard.recordingHandoff"
        let saved = defaults.data(forKey: key)
        defer { defaults.set(saved, forKey: key) }

        let id = UUID().uuidString
        bridge.issueRecordingHandoff(jobID: id)
        await model.processSharedInbox()
        #expect(model.work.phase == .idle)
        #expect(model.work.inboxPending)

        // If a scan was already in progress, the URL must not spend the one-use request.
        try #require(model.work.requestInbox() == true)
        model.selectedLanguage = .pt
        let url = KeyboardLaunchRequest.startRecording(jobID: id, requestedAt: nil, language: .en).url()
        model.handleIncomingURL(url)
        #expect(model.work.phase == .recovering)
        #expect(model.selectedLanguage == .pt)
        #expect(model.handoffBanner != nil)
        #expect(bridge.consumeRecordingHandoff(jobID: id))
        #expect(!bridge.consumeRecordingHandoff(jobID: id))
    }

    /// A file over the limit is refused every time, so keeping it would only fill the phone. Any other failure keeps it.
    @MainActor @Test func sharedInboxDropsOnlyFilesOverTheLimit() async throws {
        let inbox = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let tooLarge = inbox.appendingPathComponent("\(UUID().uuidString)-large.m4a")
        let unreadable = inbox.appendingPathComponent("\(UUID().uuidString)-unreadable.m4a")
        defer { try? FileManager.default.removeItem(at: inbox) }
        let empty = inbox.appendingPathComponent("empty.wav")
        try Data().write(to: empty)
        for url in [tooLarge, unreadable] { try Data("not audio".utf8).write(to: url) }
        let sparse = try FileHandle(forWritingTo: tooLarge)
        try sparse.truncate(atOffset: UInt64(AudioFileDecoder.defaultMaxInputFileBytes) + 1)
        try sparse.close()

        let model = AppModel()
        model.uiLanguage = .ptBR
        await model.processSharedFiles(in: inbox)
        #expect(model.statusText != L10n.transcribingPill(.ptBR))
        #expect(model.handoffBanner?.contains("Arquivo grande ou longo demais") == true)
        model.uiLanguage = .enUS
        #expect(model.handoffBanner?.contains("File too large or too long") == true)
        #expect(FileManager.default.fileExists(atPath: empty.path))
        #expect(!FileManager.default.fileExists(atPath: tooLarge.path))
        #expect(FileManager.default.fileExists(atPath: unreadable.path))
    }

    /// Decoding a long file costs seconds of CPU, so each failure waits for the next launch.
    @MainActor @Test func failedSharedFilesWaitForTheNextLaunch() async throws {
        let inbox = try SyntheticInbox()
        defer { inbox.remove() }
        let failing = try inbox.addAudio("a-fails.wav")
        try inbox.addAudio("b-works.wav")

        let model = AppModel()
        var decodes: [String: Int] = [:]
        @MainActor func scan(_ model: AppModel, times: Int = 1) async {
            for _ in 0..<times {
                await model.processSharedFiles(in: inbox.url) { _, _, name in
                    decodes[name, default: 0] += 1
                    model.status = .file(name)
                    return name == "b-works.wav"
                }
            }
        }

        await scan(model, times: 5)
        #expect(decodes == ["a-fails.wav": 1, "b-works.wav": 1])
        #expect(inbox.files() == ["a-fails.wav"])
        #expect(model.statusText == "a-fails.wav", "the later success must not hide the failure")

        // Anything that can change the result earns one more try.
        let changes: [@MainActor () -> Void] = [
            { model.selectedLanguage = model.selectedLanguage == .en ? .pt : .en },
            { model.selectedMode = model.selectedMode == .clean ? .verbatim : .clean },
            { model.companionPreference = model.companionPreference == .localOnly ? .auto : .localOnly },
            { model.coreMLInstalled.toggle() },
            { model.kirinkiInstalled.toggle() },
            { _ = try? inbox.addAudio(failing.lastPathComponent, frames: 3200) },
        ]
        for (index, change) in changes.enumerated() {
            change()
            await scan(model, times: 3)
            #expect(decodes["a-fails.wav"] == index + 2, "change \(index)")
        }

        await scan(AppModel(), times: 3)
        #expect(decodes["a-fails.wav"] == changes.count + 2, "the next launch tries again, once")
        #expect(inbox.files() == ["a-fails.wav"])
    }

    @MainActor @Test func interruptedSharedFilesAreRetried() async throws {
        let inbox = try SyntheticInbox()
        defer { inbox.remove() }
        try inbox.addAudio("interrupted.wav")
        let model = AppModel()
        var decodes = 0

        // Leaving the foreground can take the GPU away from a running recognition.
        for _ in 0..<2 {
            await model.processSharedFiles(in: inbox.url) { _, _, _ in
                decodes += 1
                model.scenePhaseChanged(to: .background)
                model.scenePhaseChanged(to: .active)
                return false
            }
        }
        #expect(decodes == 2)

        // A follow-up scan can also start after the app has left.
        model.scenePhaseChanged(to: .background)
        for _ in 0..<2 {
            await model.processSharedFiles(in: inbox.url) { _, _, _ in
                decodes += 1
                return false
            }
        }
        #expect(decodes == 4)

        // The app can return while such a scan is still running.
        await model.processSharedFiles(in: inbox.url) { _, _, _ in
            decodes += 1
            model.scenePhaseChanged(to: .active)
            return false
        }
        #expect(decodes == 5)

        // The key of a failure must match the settings that produced it.
        let language = model.selectedLanguage
        await model.processSharedFiles(in: inbox.url) { _, _, _ in
            decodes += 1
            model.selectedLanguage = language == .en ? .pt : .en
            return false
        }
        model.selectedLanguage = language
        #expect(decodes == 6)

        for _ in 0..<2 {
            await Task {
                await model.processSharedFiles(in: inbox.url) { _, _, _ in
                    decodes += 1
                    withUnsafeCurrentTask { $0?.cancel() }
                    return false
                }
            }.value
        }
        #expect(decodes == 8)

        for _ in 0..<2 {
            await model.processSharedFiles(in: inbox.url) { _, _, _ in
                decodes += 1
                return false
            }
        }
        #expect(decodes == 9)
        #expect(inbox.files() == ["interrupted.wav"])
    }

    @MainActor @Test func unreadableSharedFileReportsOncePerLaunch() async throws {
        let inbox = try SyntheticInbox()
        defer { inbox.remove() }
        try Data("not audio".utf8).write(to: inbox.url.appendingPathComponent("a-unreadable.m4a"))
        try Data("not audio".utf8).write(to: inbox.url.appendingPathComponent("a2-unreadable.m4a"))
        try inbox.addAudio("b-works.wav")
        let model = AppModel()

        await model.processSharedFiles(in: inbox.url) { _, _, _ in true }
        #expect(model.handoffBanner?.hasPrefix("a-unreadable.m4a: ") == true)
        #expect(model.handoffBanner?.contains("\na2-unreadable.m4a: ") == true, "every failure is reported")

        // A dismissed banner stays dismissed, so the file was not read again.
        model.dismissHandoffBanner()
        await model.processSharedFiles(in: inbox.url) { _, _, _ in true }
        #expect(model.handoffBanner == nil)
        #expect(inbox.files() == ["a-unreadable.m4a", "a2-unreadable.m4a"])

        // A refused file in the same scan must not replace the only report of another failure.
        let relaunched = AppModel()
        let tooLarge = inbox.url.appendingPathComponent("c-large.m4a")
        try Data("not audio".utf8).write(to: tooLarge)
        let sparse = try FileHandle(forWritingTo: tooLarge)
        try sparse.truncate(atOffset: UInt64(AudioFileDecoder.defaultMaxInputFileBytes) + 1)
        try sparse.close()
        await relaunched.processSharedFiles(in: inbox.url) { _, _, _ in true }
        #expect(relaunched.handoffBanner?.contains("a-unreadable.m4a: ") == true)
        // The test target compiles its own copy of the strings.
        let language = try #require(AppUILanguage(rawValue: relaunched.uiLanguage.rawValue))
        #expect(relaunched.handoffBanner?.contains(L10n.fileLimits(language)) == true)
        #expect(inbox.files() == ["a-unreadable.m4a", "a2-unreadable.m4a"])
    }

    @Test func appGroupHandoffAndWALRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ios-wal-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let wal = AudioCaptureWAL(directory: dir)
        let samples: [Float] = [0.25, -0.5, 0.75]
        try wal.append(samples: samples, jobID: "ios-job")
        #expect(try wal.readSamples(jobID: "ios-job") == samples)

        let req = KeyboardLaunchRequest.startRecording(jobID: "ios-job", requestedAt: 1_000, language: .pt)
        #expect(KeyboardLaunchRequest(url: req.url()) == req)
    }

    /// Uses the real UIKit constants: their raw values (`new-password`, `one-time-code`, `email`, `cc-number`, …)
    /// are not the Swift identifiers, which a string denylist once got wrong.
    @Test func keyboardNeverLearnsWordsInSensitiveUIKitContentTypes() {
        let sensitive: [UITextContentType] = [
            .username, .password, .newPassword, .oneTimeCode, .emailAddress, .URL, .telephoneNumber,
            .creditCardNumber, .creditCardSecurityCode, .creditCardExpiration, .postalCode,
            .fullStreetAddress, .streetAddressLine1, .addressCity, .birthdate, .cellularEID,
            .shipmentTrackingNumber, .flightNumber
        ]
        for type in sensitive {
            let allowed = KeyboardLearningPolicy.shouldLearnTypedWords(
                autocorrectEnabled: true,
                isSecureTextEntry: false,
                textContentType: type.rawValue,
                keyboardKind: .standard,
                spellCheckingDisabled: false
            )
            #expect(!allowed, "learned words in a \(type.rawValue) field")
        }
        #expect(KeyboardLearningPolicy.shouldLearnTypedWords(
            autocorrectEnabled: true,
            isSecureTextEntry: false,
            textContentType: nil,
            keyboardKind: .standard,
            spellCheckingDisabled: false
        ))
    }

    @Test func keyboardVoiceBarUsesTheSelectedLanguageAndRealCaptureAction() {
        #expect(KeyboardVoiceStatus.badge(for: .pt) == "PT-BR")
        #expect(KeyboardVoiceStatus.badge(for: .auto) == "AUTO")
        #expect(KeyboardVoiceStatus.badge(for: .en) == "EN")
        #expect(KeyboardVoiceStatus.badge(for: .ja) == "JA")
        #expect(KeyboardVoiceStatus.ready.title(in: .ptBR) == "Pronto")
        #expect(KeyboardVoiceStatus.ready.action(in: .ptBR) == "Ditar")
        #expect(KeyboardVoiceStatus.recording.title(in: .ptBR) == "Gravando")
        #expect(KeyboardVoiceStatus.recording.action(in: .ptBR) == "Parar")
        #expect(KeyboardVoiceStatus.starting.action(in: .enUS) == "Stop")
        #expect(KeyboardVoiceStatus.transcribing.action(in: .ptBR) == nil)
        #expect(KeyboardVoiceStatus.needsAccess.title(in: .enUS) != "Ready")
    }

    @Test func keyboardVoiceBarKeepsStopAndCancelApartWithoutCoveringTheMeter() {
        for width in stride(from: CGFloat(280), through: 1366, by: 1) {
            let size = CGSize(width: width, height: 44)
            let idle = KeyboardVoiceLayout(size: size, capturing: false, titleWidth: 64)
            let history = KeyboardVoiceLayout(size: size, capturing: false, titleWidth: 132, showsHistory: true)
            #expect(history.action == idle.action)
            #expect(history.middle.width >= 44)
            #expect(history.middle.minX >= history.title.maxX)
            #expect(history.middle.maxX <= history.language.minX)
            for titleWidth: CGFloat in [80, 132] {
                let live = KeyboardVoiceLayout(size: size, capturing: true, titleWidth: titleWidth)
                #expect(live.action == idle.action)
                #expect(live.action.width >= 76)
                #expect(live.action.maxX == width)
                #expect(live.cancel.width >= 44 && live.cancel.height >= 44)
                #expect(live.cancel.maxX <= live.dot.minX)
                #expect(live.dot.maxX <= live.title.minX)
                #expect(live.title.width >= 64)
                #expect(live.title.maxX <= live.middle.minX)
                #expect(live.middle.width >= 28)
                #expect(live.middle.maxX <= live.language.minX)
                #expect(live.language.width >= 48)
                #expect(live.language.maxX <= live.action.minX)
            }
        }
    }

    @Test @MainActor func keyboardLayoutEngineSupportsOfflineTypingAccentsAndIPadClearance() async throws {
        var engine = KeyboardLayoutEngine(plane: .lettersLower)
        engine.toggleShift(at: 100.0)
        #expect(engine.plane == .lettersUpper)
        engine.toggleShift(at: 100.15)
        #expect(engine.plane == .capsLock)
        engine.toggleShift(at: 100.5)
        #expect(engine.plane == .lettersLower)

        #expect(KeyboardLayoutEngine.accentVariants["a"]?.prefix(2) == ["á", "ã"])
        #expect(KeyboardLayoutEngine.accentVariants["O"]?.prefix(2) == ["Ó", "Õ"])
        #expect(KeyboardLayoutEngine.accentVariants["1"] == ["1º", "1ª"])
        #expect(KeyboardLayoutEngine.accentVariants["c"] == ["ç"])
        #expect(KeyboardLayoutEngine.shouldAutoCapitalize(contextBefore: "Olá. "))
        #expect(!KeyboardLayoutEngine.shouldAutoCapitalize(contextBefore: "olá "))

        let firstSpace = engine.handleSpaceTap(contextBefore: "olá", at: 200.0)
        #expect(!firstSpace)
        let secondSpace = engine.handleSpaceTap(contextBefore: "olá ", at: 200.15)
        #expect(secondSpace)

        #expect(KeyboardLayoutEngine.topClearancePoints(isPad: true, isFloating: false) == 44.0)
        #expect(KeyboardLayoutEngine.topClearancePoints(isPad: true, isFloating: true) == 0.0)
        #expect(KeyboardLayoutEngine.topClearancePoints(isPad: false, isFloating: false) == 0.0)

        var engineForSuggestions = KeyboardAutocorrectEngine()
        func offersContact(_ lexicon: KeyboardLexicon?) -> Bool {
            engineForSuggestions.suggestions(
                contextBefore: "suss", primaryLanguage: .pt, checker: LexiconOnlyChecker(),
                learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: ["Sussurro", "Swift"],
                lexicon: lexicon).contains { $0.replacement == "Sussurro" }
        }
        #expect(!offersContact(nil))
        let plugins = try #require(Bundle.main.builtInPlugInsURL)
        let bundle = try #require(Bundle(url: plugins.appendingPathComponent("SussurroKeyboard.appex")))
        #expect(await offersContact(KeyboardLexicon.load(from: bundle)))

        let withNumAndEmoji = engine.rowsForCurrentPlane(includeNumberRow: true, includeEmojiKey: true)
        #expect(withNumAndEmoji.count == 5)
        #expect(withNumAndEmoji.last?.contains("😀") == true)
        for plane in [KeyboardLayoutEngine.Plane.numbers, .symbols] {
            var keyboard = KeyboardLayoutEngine(plane: plane)
            _ = keyboard.handleSpaceTap(contextBefore: "123", returnToLetters: false)
            #expect(keyboard.plane == plane)
            _ = keyboard.handleSpaceTap(contextBefore: "123")
            #expect(keyboard.plane == .lettersLower)
        }
    }

    @Test @MainActor func emojiGridPreservesRecentOrderAndFitsPhoneAndPad() {
        let items = KeyboardLayoutEngine.EmojiGroup.all.orderedItems(recents: ["🚀", "❤️", "🚀", "invalid"])
        #expect(Array(items.prefix(2)) == ["🚀", "❤️"])
        #expect(Set(items) == Set(KeyboardLayoutEngine.emojiItems))
        #expect(items.count == Set(items).count)
        #expect(KeyboardLayoutEngine.EmojiGroup.gestures.items.contains("👍"))
        for width: CGFloat in [307, 362, 380, 427, 756, 1012, 1354] {
            for height: CGFloat in [112, 157, 169, 177, 233, 320] {
                let grid = KeyboardLayoutEngine.emojiGrid(width: width, height: height, isPad: width > 750)
                #expect(grid.cell.width >= 44 && grid.cell.height >= 44)
                #expect(width.truncatingRemainder(dividingBy: grid.cell.width) < 32)
                #expect(grid.height <= height && grid.height.truncatingRemainder(dividingBy: grid.cell.height) == 0)
            }
        }
    }

    @Test func dictationChoicesFollowTheInterfaceLanguage() {
        #expect(L10n.dictationSubtitle(.ptBR, style: .polished, lang: .pt) == "Revisado · Português (Brasil)")
        #expect(L10n.dictationSubtitle(.enUS, style: .polished, lang: .pt) == "Polished · Portuguese (Brazil)")
        #expect(L10n.dictationSubtitle(.ptBR, style: .notes, lang: .auto) == "Notas · Detectar idioma")
        #expect(L10n.languageName(.en, .ptBR) == "Inglês")
        #expect(L10n.languageName(.zh, .enUS) == "Chinese (Mandarin)")
        #expect(L10n.transcriptModeName(.clean, .ptBR) == "Limpa")
        #expect(L10n.transcriptModeName(.clean, .enUS) == "Clean")
        #expect(L10n.polishModeName(.fixPunctuationAndTerms, .ptBR) == "Pontuação e termos")
        #expect(L10n.polishModeName(.fixPunctuationAndTerms, .enUS) == "Punctuation and terms")

        // An untranslated choice or two indistinguishable choices both make the picker ambiguous.
        func checkOptions<T>(_ options: [T], _ title: (T, AppUILanguage) -> String) {
            let portuguese = options.map { title($0, .ptBR) }
            let english = options.map { title($0, .enUS) }
            #expect(Set(portuguese).count == options.count)
            #expect(Set(english).count == options.count)
            #expect(!portuguese.contains("") && !english.contains(""))
            #expect(Set(portuguese).isDisjoint(with: english))
        }
        checkOptions(SupportedLanguage.allCases, L10n.languageName)
        checkOptions(TranscriptMode.allCases, L10n.transcriptModeName)
        checkOptions(PolishMode.allCases, L10n.polishModeName)
        checkOptions(SubtitleExportFormat.allCases, L10n.exportFormatName)
    }

    @MainActor @Test func localizedStatusAndHistoryPreserveUserContent() {
        #expect(L10n.historySource("iOS Mic", .ptBR) == "Microfone")
        #expect(L10n.historySource("Teclado", .enUS) == "Keyboard")
        #expect(L10n.historySource("Keyboard", .ptBR) == "Teclado")
        #expect(L10n.historySource("WAL Recovery", .enUS) == "Recovered audio")
        for language in AppUILanguage.allCases {
            #expect(L10n.historySource("Teclado.m4a", language) == "Teclado.m4a")
        }
        #expect(L10n.loadProtection(failures: 1, .ptBR) == "1 interrupção")
        #expect(L10n.loadProtection(failures: 2, .ptBR) == "Modelo pausado após 2 interrupções")
        #expect(L10n.intelligenceStatus(.unavailable("raw diagnostic"), .ptBR) == "Indisponível")
        #expect(L10n.intelligenceStatus(.appleIntelligenceNotEnabled, .enUS).contains("Settings"))
        #expect(L10n.message(for: AppleSpeechError.emptyAudio, .ptBR) == L10n.noSpeechCaptured(.ptBR))
        #expect(L10n.message(for: CompanionClientError.timeout, .enUS).contains("time"))
        #expect(!L10n.message(for: AudioDecodeError.invalidURL("private-file-path"), .ptBR).contains("private-file-path"))
    }

    @MainActor @Test func dictationSettingsInBothLanguages() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true }
        let model = AppModel()
        model.selectedLanguage = .pt
        model.selectedMode = .clean
        model.formatting = DictationFormattingOptions(style: .polished)
        model.polishMode = .fixPunctuationAndTerms
        model.personalVocabulary = []
        model.replacementRules = []

        for language in [SussurroIOS.AppUILanguage.ptBR, .enUS] {
            model.uiLanguage = language
            for large in [false, true] {
                let view = NavigationStack { DictationSettingsIOSView(model: model) }
                    .environment(\.locale, language.effectiveLocale)
                    .environment(\.dynamicTypeSize, large ? .accessibility5 : .large)
                let host = UIHostingController(rootView: view)
                window.overrideUserInterfaceStyle = language == .ptBR ? .dark : .light
                window.rootViewController = host
                window.isHidden = false
                try await Task.sleep(for: .milliseconds(200))
                let root = try #require(host.view)
                root.layoutIfNeeded()
                let renderer = UIGraphicsImageRenderer(bounds: root.bounds)
                let image = renderer.image { _ in root.drawHierarchy(in: root.bounds, afterScreenUpdates: true) }
                let name = "dictation-\(language.rawValue)-\(large ? "large" : "standard").png"
                Attachment.record(try #require(image.pngData()), named: name)
                #expect(model.selectedLanguage == .pt)
                #expect(model.selectedMode == .clean)
                #expect(model.polishMode == .fixPunctuationAndTerms)
            }
        }
    }

    @Test func localizationAndThemesCoverPtBRAndEnUS() {
        #expect(L10n.continueCTA(.ptBR) == "Continuar")
        #expect(L10n.continueCTA(.enUS) == "Continue")
        #expect(L10n.fullAccessTitle(.ptBR) == "Permitir Acesso Total")
        #expect(L10n.fullAccessTitle(.enUS) == "Allow Full Access")
        #expect(L10n.onDeviceNoThirdPartyAISummary(.ptBR).contains("o áudio pode ser enviado"))
        #expect(L10n.onDeviceNoThirdPartyAISummary(.enUS).contains("audio can be sent"))
        #expect(!L10n.message(for: AudioCaptureError.invalidInputFormat, .ptBR).contains("Ajustes"))
        #expect(!L10n.continueCTA(.ptBR).localizedCaseInsensitiveContains("Permitir"))
        #expect(!L10n.continueCTA(.enUS).localizedCaseInsensitiveContains("Allow"))
        #expect(L10n.kbdSpace(.ptBR) == "espaço")
        #expect(L10n.kbdSpace(.enUS) == "space")
        #expect(L10n.kbdReturn(.ptBR, typeCode: 7) == "enviar")
        #expect(L10n.kbdReturn(.enUS, typeCode: 7) == "send")
        #expect(L10n.kbdReturn(.ptBR, typeCode: UIReturnKeyType.continue.rawValue) == "continuar")
        #expect(L10n.kbdReturn(.enUS, typeCode: UIReturnKeyType.join.rawValue) == "join")
        #expect(KeyboardColorTheme.allCases.count == 7)
    }

    @Test func phase0DeviceTelemetryAndBenchmarks() async throws {
        let baseline = MachMemoryTelemetry.sample()
        let gpuName = MTLCreateSystemDefaultDevice()?.name ?? "Unavailable"
        let hasANE = CohereCoreMLActor.hasNeuralEngine
        print("[PHASE0] Device: \(ProcessInfo.processInfo.hostName) | OS: \(ProcessInfo.processInfo.operatingSystemVersionString)")
        print(String(format: "[PHASE0] RAM: %.2f GB | GPU: %@ | ANE: %@ | Baseline footprint: %.1f MB | Available: %.1f MB | EstLimit: %.1f MB",
                     Double(baseline.physicalMemoryBytes) / 1_073_741_824.0,
                     gpuName,
                     hasANE ? "YES" : "NO",
                     baseline.footprintMB,
                     baseline.availableMB,
                     baseline.limitMB))

        let bundle = Bundle(for: TestBundleAnchor.self)
        let fixtures: [(name: String, lang: SupportedLanguage)] = [
            ("pt_br_sample", .pt),
            ("en_us_sample", .en),
            ("code_switch_sample", .pt),
        ]

        var decodedClips: [(name: String, lang: SupportedLanguage, samples: [Float])] = []
        for fx in fixtures {
            if let url = bundle.url(forResource: fx.name, withExtension: "wav") ?? Bundle.main.url(forResource: fx.name, withExtension: "wav") {
                let samples = try await AudioFileDecoder.decode16kMonoFloat(url: url)
                #expect(!samples.isEmpty)
                decodedClips.append((fx.name, fx.lang, samples))
            }
        }
        #expect(decodedClips.count == 3)

        // 1. Apple SpeechAnalyzer (skip in simulator where asset downloads are unavailable)
        #if !targetEnvironment(simulator)
        let appleSpeech = AppleSpeechActor(installedOnly: true)
        for clip in decodedClips {
            do {
                let res = try await appleSpeech.transcribe(
                    samples: clip.samples,
                    language: clip.lang,
                    mode: .clean,
                    timestamps: false,
                    quantization: .int8,
                    encoder: .neuralEngine
                )
                print(String(format: "[PHASE0][AppleSpeech] %@ (%.2fs): %.1f ms | text=\"%@\"",
                             clip.name, res.timing.audioSeconds, res.timing.totalMs, res.text))
                // The controlled A/B changes only the recognizer hints. Both passes use
                // the same explicit vocabulary for final spelling. No user data or Companion.
                let terms = switch clip.name {
                case "pt_br_sample": ["Sussurro", "iPhone"]
                case "code_switch_sample": ["Metal", "Swift"]
                default: ["Marcus", "benchmark"]
                }
                let distractors = clip.lang == .pt ? ["sussurros", "Marcos"] : ["markets", "bench mark"]
                func hits(_ text: String, terms: [String]) -> Int {
                    terms.filter { text.localizedCaseInsensitiveContains($0) }.count
                }
                for (variant, hints) in [("post", [String]()), ("approved", terms), ("control", distractors)] {
                    let result: TranscriptionResult
                    if hints.isEmpty {
                        result = res
                    } else {
                        let trial = AppleSpeechActor(installedOnly: true, approvedHints: hints)
                        result = try await trial.transcribe(samples: clip.samples, language: clip.lang, mode: .clean,
                                                            timestamps: false, quantization: .int8, encoder: .neuralEngine)
                    }
                    let final = ReplacementDictionary.apply(result.text, rules: [], vocabulary: terms)
                    print("[SpeechHints] \(clip.name) \(variant) wanted=\(hits(final, terms: terms)) "
                          + "controls=\(hits(final, terms: distractors)) ms=\(result.timing.totalMs)")
                }
            } catch {
                print("[PHASE0][AppleSpeech] \(clip.name): unavailable/error (\(error.localizedDescription))")
            }
        }
        #endif

        // 2. CohereMetal (Metal 4 GPU + word timestamps when supported): verify bundled discovery everywhere,
        // and execute Metal 4 kernels on physical device hardware (Simulator GPU lacks MetalPerformancePrimitives).
        let metalStatus = CohereMetalActor.bestAvailableModelFolder()
        print("[PHASE0][CohereMetal] folder=\(metalStatus.folderURL.path) kind=\(metalStatus.bundleKind.displayLabel) ready=\(metalStatus.hasRequiredWeights) missing=\(metalStatus.missingFiles)")
        #expect(metalStatus.hasRequiredWeights)
        #expect(metalStatus.hasWordTimestamps)
        #if !targetEnvironment(simulator)
        if metalStatus.hasRequiredWeights {
            let metal = CohereMetalActor(folderURL: metalStatus.folderURL)
            let warmStart = ContinuousClock.now
            try await metal.warmUp(quantization: .int4, encoder: .gpu)
            let coldLoadMs = Self.elapsedMs(since: warmStart)
            let afterLoad = MachMemoryTelemetry.sample()
            print(String(format: "[PHASE0][CohereMetal] Cold load: %.1f ms | footprint=%.1f MB", coldLoadMs, afterLoad.footprintMB))

            for clip in decodedClips {
                let res = try await metal.transcribe(
                    samples: clip.samples,
                    language: clip.lang,
                    mode: .clean,
                    timestamps: metalStatus.hasWordTimestamps,
                    quantization: .int4,
                    encoder: .gpu
                )
                let post = MachMemoryTelemetry.sample()
                print(String(format: "[PHASE0][CohereMetal] %@ (%.2fs): total=%.1f ms RTFx=%.1fx words=%d footprint=%.1f MB text=\"%@\"",
                             clip.name, res.timing.audioSeconds, res.timing.totalMs,
                             res.timing.rtfx, res.words.count, post.footprintMB, res.text))
                #expect(!res.text.isEmpty)
            }
            await metal.unload()
        }
        #endif

        // 3. CohereCoreML (ANE int8) if compiled bundle present
        if let installed = CohereCoreMLModelStore.installed(requiresMarker: false) {
            let aneRatio = await CohereCoreMLActor.encoderNeuralEngineRatio(encoderURL: installed.encoder)
            let coreML = CohereCoreMLActor(modelDirectoryURL: installed.directory, requireMarker: false)
            let t0 = ContinuousClock.now
            try await coreML.warmUp(quantization: .int8, encoder: .neuralEngine)
            let coldMs = Self.elapsedMs(since: t0)
            let afterLoad = MachMemoryTelemetry.sample()
            print(String(format: "[PHASE0][CohereCoreML] ANE ratio=%.3f | Cold load: %.1f ms | footprint=%.1f MB",
                         aneRatio, coldMs, afterLoad.footprintMB))

            for clip in decodedClips {
                let res = try await coreML.transcribe(
                    samples: clip.samples,
                    language: clip.lang,
                    mode: .clean,
                    timestamps: true,
                    quantization: .int8,
                    encoder: .neuralEngine
                )
                let post = MachMemoryTelemetry.sample()
                print(String(format: "[PHASE0][CohereCoreML] %@ (%.2fs): total=%.1f ms RTFx=%.1fx words=%d footprint=%.1f MB text=\"%@\"",
                             clip.name, res.timing.audioSeconds, res.timing.totalMs,
                             res.timing.rtfx, res.words.count, post.footprintMB, res.text))
                #expect(!res.text.isEmpty)
                #expect(!res.words.isEmpty)
            }
            await coreML.unload()
        }
    }

    @Test @MainActor func keyboardWebKitDeliversOnlyCurrentAudiblePCM() async throws {
        let configuration = WKWebViewConfiguration()
        // Exercise the actual capture page, message handler, resampler and level meter without a live mic.
        let fixture = """
        const track = {readyState: "live", stop() {}};
        const stream = {getTracks: () => [track], getAudioTracks: () => [track]};
        Object.defineProperty(navigator, "mediaDevices", {value: {getUserMedia: async () => stream}});
        window.AudioContext = class {
          sampleRate = 48000;
          state = "running";
          resume() { return Promise.resolve(); }
          close() { return Promise.resolve(); }
          createMediaStreamSource() { return {connect() {}}; }
          createScriptProcessor() {
            return {connect() {
              const input = value => ({inputBuffer: {getChannelData: () => new Float32Array(3072).fill(value)}});
              window.webkit.messageHandlers.sussurro.postMessage({type:"pcm", id:-1, rate:16000, data:"/38="});
              this.onaudioprocess(input(0));
              this.onaudioprocess(input(0.01));
              this.onaudioprocess(input(0.25));
            }};
          }
        };
        """
        configuration.userContentController.addUserScript(WKUserScript(
            source: fixture, injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        let host = UIView()
        let capture = WebKitKeyboardCapture(host: host, configuration: configuration)
        defer { capture.tearDown() }
        // The keyboard preloads its page before recording. Keep cold WebKit launch out of the audio deadline.
        let pageDeadline = ContinuousClock.now + .seconds(10)
        while !capture.isPageLoaded, ContinuousClock.now < pageDeadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(capture.isPageLoaded)
        var chunks: [[Float]] = []
        var levels: [Float] = []
        var failure: String?
        capture.startCapture(onSamples: { chunk, level in
            chunks.append(chunk)
            levels.append(level)
        }, onFailure: { failure = $0 })
        let deadline = ContinuousClock.now + .seconds(8)
        while levels.count < 2, failure == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(failure == nil)
        try #require(levels.count == 2)
        #expect(levels[0] > 0.2 && levels[0] < levels[1] && levels[1] <= 1)
        #expect(chunks.map(\.count) == [1024, 1024])
        #expect(chunks[0].allSatisfy { abs($0 - 0.01) < 0.0001 })
        #expect(chunks[1].allSatisfy { abs($0 - 0.25) < 0.0001 })
        capture.stopCapture(discardPendingBuffer: true)
    }

    private static func elapsedMs(since start: ContinuousClock.Instant) -> Double {
        let elapsed = ContinuousClock.now - start
        return Double(elapsed.components.seconds) * 1_000.0 + Double(elapsed.components.attoseconds) / 1e15
    }
}
