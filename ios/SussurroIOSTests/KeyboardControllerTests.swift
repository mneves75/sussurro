import SussurroCore
import Synchronization
import Testing
import UIKit

@MainActor
private final class GlideTouch: UITouch {
    var point = CGPoint.zero
    var time: TimeInterval = 0
    override var timestamp: TimeInterval { time }
    override func location(in view: UIView?) -> CGPoint { point }
}

/// An event that brings the points of several frames, as after a slow one.
private final class LateEvent: UIEvent {
    var samples: [UITouch] = []
    override func coalescedTouches(for touch: UITouch) -> [UITouch]? { samples }
}

/// SplitMix64, so every run draws the same strokes.
private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

@MainActor
private final class TypingProxy: NSObject, UITextDocumentProxy {
    var text = ""
    var delayedContext: String?
    /// A full field refuses more letters.
    var limit = Int.max
    /// What a web page really holds. Its script puts the old text back above `limit`, and iOS never tells the keyboard. iOS
    /// joins the insertions of one turn.
    var page: String?
    private var joined = ""
    var reads = 0
    var documentContextBeforeInput: String? {
        reads += 1
        return delayedContext ?? text
    }
    var documentContextAfterInput: String?
    var selectedText: String?
    var documentInputMode: UITextInputMode? { nil }
    var documentIdentifier = UUID()
    var connected = true
    var textContentType: UITextContentType?
    override func value(forKey key: String) -> Any? {
        if key == "documentIdentifier", !MainActor.assumeIsolated({ connected }) { return nil }
        return super.value(forKey: key)
    }
    var spellCheckingType = UITextSpellCheckingType.default
    var keyboardType = UIKeyboardType.default
    var returnKeyType = UIReturnKeyType.default
    var isSecureTextEntry = false
    var autocorrectionType = UITextAutocorrectionType.yes
    var autocapitalizationType = UITextAutocapitalizationType.sentences
    var smartQuotesType = UITextSmartQuotesType.default
    var smartDashesType = UITextSmartDashesType.default
    var hasText: Bool { !text.isEmpty }
    func adjustTextPosition(byCharacterOffset offset: Int) {}
    func setMarkedText(_ markedText: String, selectedRange: NSRange) {}
    func unmarkText() {}
    func insertText(_ string: String) {
        guard page != nil else {
            if text.count + string.count <= limit { text += string }
            return
        }
        text += string
        joined += string
        DispatchQueue.main.async { self.landInsertion() }
    }
    func deleteBackward() {
        landInsertion()
        if !text.isEmpty { text.removeLast() }
        if page?.isEmpty == false { page?.removeLast() }
    }
    func landInsertion() {
        if let page, page.count + joined.count <= limit { self.page = page + joined }
        joined = ""
    }
}

@MainActor
private class TypingController: KeyboardViewController {
    let field = TypingProxy()
    let suite = "keyboard-tests-" + UUID().uuidString
    var spelling: (any KeyboardSpellChecking)?
    override var spellChecker: any KeyboardSpellChecking { spelling ?? super.spellChecker }
    override var keyboardDefaults: UserDefaults? { UserDefaults(suiteName: suite) }
    override var learningDefaultsNamespace: String { suite }
    override var textDocumentProxy: any UITextDocumentProxy { field }
    var access = false
    override var hasFullAccess: Bool { access }
    override var needsInputModeSwitchKey: Bool { false }
}

@MainActor @Suite(.serialized)
struct KeyboardControllerTests {
    private func waitUntil(_ ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while !ready(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(ready())
    }

    @Test func stripGivesTheCorrectionRoomOnCompactKeyboards() throws {
        for width: CGFloat in [320, 375, 440] {
            let strip = SussurroStripView(frame: CGRect(x: 0, y: 0, width: width, height: 44))
            strip.setHistoryMenu(UIMenu(children: []), title: "History")
            strip.setSuggestions([
                .init(displayText: "informacoes", replacement: "informacoes", kind: .keepLiteral),
                .init(displayText: "informações", replacement: "informações", kind: .primary(autoReplace: true))
            ])
            strip.layoutIfNeeded()
            let correction = try #require(strip.subviews.first { $0.accessibilityLabel == "informações" })
            #expect(correction.bounds.width >= 100)
            #expect(correction.frame.maxX <= strip.voiceLayout.action.minX - 44)
            strip.setSuggestions([.init(displayText: "“informacoes”", replacement: "informacoes", kind: .revert)])
            strip.layoutIfNeeded()
            let undo = try #require(strip.subviews.first { $0.accessibilityLabel == "informacoes" })
            #expect(undo.frame.minX == 0 && undo.frame.maxX == strip.voiceLayout.action.minX - 44)
            strip.bounds.size.width = 0
            strip.layoutIfNeeded()
            for child in strip.subviews {
                child.layoutIfNeeded()
                #expect(!child.frame.isNull && child.subviews.allSatisfy { !$0.frame.isNull })
            }
        }
    }

    @Test func stripActionsRemainSeparateAcrossCompactAndWideKeyboards() throws {
        for width: CGFloat in [320, 440, 852] {
            let strip = SussurroStripView(frame: CGRect(x: 0, y: 0, width: width, height: 44))
            let voice = strip.voiceLayout.action
            for language: AppUILanguage in [.ptBR, .enUS] {
                strip.setVoiceKey(status: .ready, language: .en, uiLanguage: language)
                strip.showFullAccessHint(in: language)
                strip.layoutIfNeeded()
                let open = L10n.kbdOpenApp(language)
                let close = L10n.close(language)
                for y: CGFloat in [1, 22, 43] {
                    let hits = (0..<Int(voice.minX)).compactMap { x -> String? in
                        strip.hitTest(CGPoint(x: CGFloat(x) + 0.5, y: y), with: nil)?.accessibilityLabel
                    }
                    #expect(hits.filter { $0 == open }.count >= 44)
                    #expect(hits.filter { $0 == close }.count >= 44)
                }
                strip.showChip(.paste, message: nil, actionTitle: L10n.kbdPaste(language), dismissible: true)
                strip.layoutIfNeeded()
                #expect(strip.voiceLayout.action == voice)
                let actions = (0..<Int(voice.minX)).compactMap { x in
                    strip.hitTest(CGPoint(x: x, y: 22), with: nil)?.accessibilityLabel
                }
                #expect(actions.contains(L10n.kbdPaste(language)))
                #expect(!actions.contains(open))
            }
        }
    }

    private struct Unavailable: KeyboardSpellChecking {
        func isWordValid(_ word: String, language: String) -> Bool { true }
        func guesses(forWord word: String, language: String) -> [String] { [] }
    }

    @Test func refreshesTypedWordAfterVocabularyRecovery() async throws {
        let plugins = try #require(Bundle.main.builtInPlugInsURL)
        let bundle = try #require(Bundle(url: plugins.appendingPathComponent("SussurroKeyboard.appex")))
        final class RecoveryController: TypingController {
            override var spellChecker: any KeyboardSpellChecking { Unavailable() }
            private(set) var memoryChecks = 0

            override func availableMemoryBytes() -> UInt64 {
                memoryChecks += 1
                return KeyboardLaunchWork.optionalHeadroomNeeded
            }
        }
        let keyboard = RecoveryController(nibName: nil, bundle: bundle)
        let defaults = try #require(keyboard.keyboardDefaults)
        defer { defaults.removePersistentDomain(forName: keyboard.suite) }
        var prefs = IOSKeyboardPreferences()
        prefs.typing.swipeTyping = false
        prefs.save(to: defaults)
        keyboard.loadViewIfNeeded()
        keyboard.beginAppearanceTransition(true, animated: false)
        keyboard.endAppearanceTransition()
        defer {
            keyboard.beginAppearanceTransition(false, animated: false)
            keyboard.endAppearanceTransition()
        }
        keyboard.didReceiveMemoryWarning()
        let strip = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroStripView }.first)
        keyboard.field.text = "porutgues"
        keyboard.textDidChange(nil)
        #expect(strip.primarySuggestion == nil)
        // Recovery waits a second before checking memory. Observe that check separately
        // from rebuilding the two indexes and refreshing the pending word.
        let checksBeforeRecovery = keyboard.memoryChecks
        try await waitUntil { keyboard.memoryChecks > checksBeforeRecovery }
        try await waitUntil { strip.primarySuggestion?.replacement == "português" }
        #expect(keyboard.field.text == "porutgues")
        #expect(strip.primarySuggestion?.willAutoReplace == true)
        #expect(keyboard.glideTarget == nil)
        let plane = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroKeyPlaneView }.first)
        keyboard.keyPlane(plane, didPerform: .space)
        #expect(keyboard.field.text == "português ")
    }

    @Test func bundledCorrectionWithoutSystemDictionaries() async throws {
        let plugins = try #require(Bundle.main.builtInPlugInsURL)
        let bundle = try #require(Bundle(url: plugins.appendingPathComponent("SussurroKeyboard.appex")))
        let lexicon = await KeyboardLexicon.load(from: bundle)
        var engine = KeyboardAutocorrectEngine()
        for language in [SupportedLanguage.pt, .en] {
            func choices(_ text: String) -> [KeyboardSuggestion] {
                engine.suggestions(contextBefore: text, primaryLanguage: language, checker: Unavailable(), learnedWords: [],
                    personalVocabulary: [], replacementRules: [], lexiconTerms: [], lexicon: lexicon)
            }
            for (prefix, expected) in [("transcri", language == .pt ? "transcrição" : "transcript"), ("autent", "autenticação"),
                                       ("Transcriç", "Transcrição"), ("workfl", "workflow")] {
                #expect(choices(prefix).map(\.replacement).prefix(2) == [prefix, expected], "Prefix \(prefix) in \(language)")
                #expect(choices(prefix).allSatisfy { !$0.willAutoReplace })
            }
            for (typed, expected) in [("porutgues", "português"), ("tomorow", "tomorrow"), ("iphone", "iPhone")] {
                #expect(choices(typed).first(where: \.willAutoReplace)?.replacement == expected, "Offline \(typed)")
            }
        }
    }

    @Test(arguments: [CGSize(width: 440, height: 329), CGSize(width: 320, height: 260), CGSize(width: 852, height: 205)])
    func emojiPanelFitsWholeRowsAndInsertsRepeatedly(_ size: CGSize) throws {
        let keyboard = TypingController(nibName: nil, bundle: nil)
        defer { keyboard.keyboardDefaults?.removePersistentDomain(forName: keyboard.suite) }
        keyboard.loadViewIfNeeded()
        keyboard.view.frame = CGRect(origin: .zero, size: size)
        keyboard.beginAppearanceTransition(true, animated: false)
        keyboard.endAppearanceTransition()
        defer {
            keyboard.beginAppearanceTransition(false, animated: false)
            keyboard.endAppearanceTransition()
        }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.overrideUserInterfaceStyle = .dark
        window.isHidden = false
        defer { window.isHidden = true }
        host.view.addSubview(keyboard.view)
        window.layoutIfNeeded()
        keyboard.view.layoutIfNeeded()
        let plane = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroKeyPlaneView }.first)
        let strip = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroStripView }.first)
        strip.flashConfirmation("OK")
        keyboard.beginAppearanceTransition(false, animated: false)
        keyboard.endAppearanceTransition()
        keyboard.beginAppearanceTransition(true, animated: false)
        keyboard.endAppearanceTransition()
        #expect(strip.activeChip == nil)
        strip.showChip(.paste, message: nil, actionTitle: "Paste", dismissible: true)
        keyboard.keyPlane(plane, didPerform: .emoji)
        #expect(strip.activeChip == nil)
        keyboard.view.layoutIfNeeded()
        let children = keyboard.view.subviews.flatMap(\.subviews)
        let grid = try #require(children.compactMap { $0 as? UICollectionView }.first)
        let bar = try #require(children.compactMap { $0 as? UIStackView }.first { $0.superview === grid.superview })
        let buttons = bar.arrangedSubviews.compactMap { $0 as? UIButton }
        #expect(grid.topEdgeEffect.isHidden && grid.bottomEdgeEffect.isHidden)
        #expect(buttons.filter(\.isSelected).map(\.buttonType) == [.custom])
        for (index, button) in buttons.dropFirst().dropLast().enumerated() {
            window.overrideUserInterfaceStyle = index.isMultiple(of: 2) ? .dark : .light
            window.layoutIfNeeded()
            #expect(keyboard.view.traitCollection.userInterfaceStyle == window.overrideUserInterfaceStyle)
            button.sendActions(for: .touchUpInside)
            grid.layoutIfNeeded()
            #expect(grid.frame.maxY <= bar.frame.minY)
            let image = UIGraphicsImageRenderer(size: keyboard.view.bounds.size).image { context in
                UIColor(sussurroHex: window.overrideUserInterfaceStyle == .dark ? 0x202020 : 0xDFE1E6).setFill()
                context.fill(keyboard.view.bounds)
                keyboard.view.layer.render(in: context.cgContext)
            }
            Attachment.record(try #require(image.pngData()), named: "emoji-\(Int(size.width))-\(button.accessibilityLabel ?? "group").png")
            let frames = grid.visibleCells.map(\.frame)
            #expect(!frames.isEmpty && frames.allSatisfy { grid.bounds.insetBy(dx: -0.5, dy: -0.5).contains($0) })
            #expect(button.isSelected && buttons.filter(\.isSelected).count == 1)
            if grid.contentSize.height > grid.bounds.height {
                var target = CGPoint(x: 0, y: 71)
                let delegate = try #require(grid.delegate)
                delegate.scrollViewWillEndDragging?(grid, withVelocity: .zero, targetContentOffset: &target)
                let row = try #require(frames.first?.height)
                #expect(target.y > 0 && target.y.truncatingRemainder(dividingBy: row) == 0)
                grid.setContentOffset(CGPoint(x: 0, y: grid.contentSize.height - grid.bounds.height), animated: false)
                grid.layoutIfNeeded()
                #expect(!grid.visibleCells.isEmpty)
                #expect(grid.visibleCells.allSatisfy { grid.bounds.insetBy(dx: -0.5, dy: -0.5).contains($0.frame) })
            }
        }
        let first = IndexPath(item: 0, section: 0)
        let delegate = try #require(grid.delegate)
        for _ in 0..<2 { delegate.collectionView?(grid, didSelectItemAt: first) }
        #expect(keyboard.field.text == "❤️❤️")
        buttons.last?.sendActions(for: .touchUpInside)
        #expect(keyboard.field.text == "❤️")
        buttons.first?.sendActions(for: .touchUpInside)
        #expect(!plane.isHidden && grid.superview?.superview == nil)
    }

    @Test(arguments: [KeyboardTypingPreferences.DictionaryLanguage.ptBR, .enUS])
    func bilingualTypingWithSpellCheckingOff(_ priority: KeyboardTypingPreferences.DictionaryLanguage) async throws {
        let plugins = try #require(Bundle.main.builtInPlugInsURL)
        let bundle = try #require(Bundle(url: plugins.appendingPathComponent("SussurroKeyboard.appex")))
        let keyboard = TypingController(nibName: nil, bundle: bundle)
        let defaults = try #require(keyboard.keyboardDefaults)
        defer { defaults.removePersistentDomain(forName: keyboard.suite) }
        var prefs = IOSKeyboardPreferences()
        prefs.typing.language = priority
        prefs.keySounds = false
        prefs.save(to: defaults)
        let field = keyboard.field
        field.autocapitalizationType = .none
        field.spellCheckingType = .no
        keyboard.loadViewIfNeeded()
        keyboard.view.frame = CGRect(x: 0, y: 0, width: 390, height: 270)
        keyboard.beginAppearanceTransition(true, animated: false)
        keyboard.endAppearanceTransition()
        defer {
            keyboard.beginAppearanceTransition(false, animated: false)
            keyboard.endAppearanceTransition()
        }
        keyboard.view.setNeedsLayout()
        keyboard.view.layoutIfNeeded()
        let plane = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroKeyPlaneView }.first)
        func swipe(_ keys: String, offset: CGFloat = 0, overshoot: CGFloat = 0, beforeLift: () -> Void = {}) throws {
            let touch = GlideTouch()
            for (index, letter) in keys.enumerated() {
                let key = try #require(plane.keys.first { $0.character?.lowercased().first == letter })
                touch.point = CGPoint(x: key.frame.midX, y: key.frame.midY)
                if index == 0 {
                    touch.point.x += offset
                    plane.touchesBegan([touch], with: nil)
                } else {
                    plane.touchesMoved([touch], with: nil)
                }
            }
            touch.point.y += overshoot
            beforeLift()
            plane.touchesEnded([touch], with: nil)
        }
        try await waitUntil { keyboard.glideTarget != nil }
        try swipe("casa")
        try swipe("world")
        #expect(field.text == "casa world")
        keyboard.keyPlane(plane, didPerform: .backspace(isRepeat: false))
        #expect(field.text == "casa")
        field.autocorrectionType = .no
        try swipe("helo", offset: 21)
        #expect(field.text == "casa hello")
        // A finger often lifts below the bottom row. Repeated letters share a point, so the language decides.
        try swipe("bom", overshoot: 34)
        #expect(["casa hello bom", "casa hello boom"].contains(field.text))
        field.text = ""
        keyboard.textDidChange(nil)
        field.autocorrectionType = .yes
        for ch in "amanha teh tecaldo keybaord " {
            keyboard.keyPlane(plane, didPerform: ch == " " ? .space : .character(String(ch)))
        }
        #expect(field.text == "amanhã the teclado keyboard ")
        keyboard.keyPlane(plane, didPerform: .backspace(isRepeat: false))
        #expect(field.text == "amanhã the teclado keybaord")
        for (typed, expected) in [
            ("informacoes", "informações"), ("saude", "saúde"), ("parabens", "parabéns"),
            ("comunicacao", "comunicação"), ("organizacao", "organização"), ("obirgado", "obrigado"),
            ("porutgues", "português"), ("mensgaem", "mensagem"), ("bceause", "because"),
            ("recieve", "receive"), ("freind", "friend"), ("tomorow", "tomorrow"),
            ("langauge", "language"), ("definately", "definitely"), ("writting", "writing")
        ] {
            field.text = ""
            keyboard.textDidChange(nil)
            for ch in typed { try tapCenterLetter(String(ch), on: plane) }
            keyboard.keyPlane(plane, didPerform: .space)
            #expect(field.text == expected + " ", "Typed \(typed)")
        }
        field.isSecureTextEntry = true
        #expect(keyboard.glideTarget == nil)
        field.isSecureTextEntry = false
        field.keyboardType = .emailAddress
        #expect(keyboard.glideTarget == nil)
        field.keyboardType = .default
        field.documentContextAfterInput = "2"
        keyboard.textDidChange(nil)
        #expect(keyboard.glideTarget == nil)
    }

    /// A visible keyboard with the bundled lists, an empty field and no automatic capitals.
    private func withKeyboard(_ check: @MainActor (TypingController, SussurroKeyPlaneView) async throws -> Void) async throws {
        let plugins = try #require(Bundle.main.builtInPlugInsURL)
        let bundle = try #require(Bundle(url: plugins.appendingPathComponent("SussurroKeyboard.appex")))
        let keyboard = TypingController(nibName: nil, bundle: bundle)
        let defaults = try #require(keyboard.keyboardDefaults)
        defer { defaults.removePersistentDomain(forName: keyboard.suite) }
        var prefs = IOSKeyboardPreferences()
        prefs.keySounds = false
        prefs.save(to: defaults)
        keyboard.field.autocapitalizationType = .none
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let edge = UIPanGestureRecognizer()
        edge.delaysTouchesBegan = true
        window.addGestureRecognizer(edge)
        let host = UIViewController()
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        keyboard.loadViewIfNeeded()
        keyboard.view.frame = CGRect(x: 0, y: 0, width: 440, height: 290)
        host.view.addSubview(keyboard.view)
        keyboard.beginAppearanceTransition(true, animated: false)
        keyboard.endAppearanceTransition()
        defer {
            keyboard.beginAppearanceTransition(false, animated: false)
            keyboard.endAppearanceTransition()
        }
        #expect(!edge.delaysTouchesBegan, "Keys near the edges must answer at once")
        window.layoutIfNeeded()
        let plane = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroKeyPlaneView }.first)
        try await waitUntil { keyboard.glideTarget != nil }
        try await check(keyboard, plane)
    }

    /// A made-up stroke that cuts corners and misses key centers, as fingers do. Recorded ones are in swipes.tsv.
    private func stroke(_ word: String, on plane: SussurroKeyPlaneView) throws -> [CGPoint] {
        var random = Seeded(state: word.utf8.reduce(1) { $0 &* 31 &+ UInt64($1) })
        let corners = try word.map { letter in
            let key = try #require(plane.keys.first { $0.character?.lowercased().first == letter })
            return CGPoint(x: key.frame.midX + key.frame.width * .random(in: -0.2...0.2, using: &random),
                           y: key.frame.midY + key.frame.height * .random(in: -0.2...0.2, using: &random))
        }
        var line: [CGPoint] = []
        for (from, to) in zip(corners, corners.dropFirst()) {
            let steps = max(1, Int(hypot(to.x - from.x, to.y - from.y) / 9))
            line += (0..<steps).map { step in
                let part = CGFloat(step) / CGFloat(steps)
                return CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part)
            }
        }
        line += corners.suffix(1)
        return line.indices.map { index in
            // Both ends stay where they are. Only the corners get round.
            let reach = min(2, index, line.count - 1 - index)
            let near = line[index - reach...index + reach]
            return CGPoint(x: near.map(\.x).reduce(0, +) / CGFloat(near.count), y: near.map(\.y).reduce(0, +) / CGFloat(near.count))
        }
    }

    private func swipe(_ path: [CGPoint], on plane: SussurroKeyPlaneView, beforeLift: () throws -> Void = {}) throws {
        let touch = GlideTouch()
        for (index, point) in path.enumerated() {
            touch.point = point
            touch.time += 1 / 60
            if index == 0 { plane.touchesBegan([touch], with: nil) } else { plane.touchesMoved([touch], with: nil) }
        }
        try beforeLift()
        plane.touchesEnded([touch], with: nil)
    }

    @Test func swipesFlamengoAndShortWords() async throws {
        try await withKeyboard { keyboard, plane in
            for (word, expected) in [("flamengo", "Flamengo"), ("casa", "casa"), ("mundo", "mundo"), ("churrasco", "churrasco"),
                                     ("de", "de"), ("se", "se"), ("as", "as"), ("vou", "vou"),
                                     ("voce", "você"), ("ate", "até"), ("coracao", "coração")] {
                // An app empties the field like this when it sends the message. The next one starts without a space.
                keyboard.field.text = ""
                keyboard.textDidChange(nil)
                try swipe(stroke(word, on: plane), on: plane)
                #expect(keyboard.field.text == expected, "Swiped \(word)")
            }
            // “Flamengo” ends in the top row, and a quick finger flies on over the suggestions.
            keyboard.field.text = ""
            keyboard.textDidChange(nil)
            var path = try stroke("flamengo", on: plane)
            path.append(CGPoint(x: path[path.count - 1].x + 4, y: -16))
            try swipe(path, on: plane)
            #expect(keyboard.field.text == "Flamengo")
            // No finger types “don’t” with its apostrophe.
            keyboard.field.text = ""
            keyboard.textDidChange(nil)
            try swipe(stroke("dont", on: plane), on: plane)
            #expect(keyboard.field.text == "don't")
        }
    }

    /// Like a tap, a swipe that the finger takes far off the keys before it lifts writes nothing.
    @Test func aSwipeLiftedFarOffTheKeysWritesNothing() async throws {
        try await withKeyboard { keyboard, plane in
            let path = try stroke("casa", on: plane)
            for away in [CGPoint(x: plane.bounds.midX, y: -40), CGPoint(x: plane.bounds.maxX + 40, y: plane.bounds.midY)] {
                keyboard.field.text = "minha"
                keyboard.textDidChange(nil)
                try swipe(path + [away], on: plane)
                #expect(keyboard.field.text == "minha")
                // The finger may come back before it lifts.
                try swipe(path + [away] + path.suffix(1), on: plane)
                #expect(keyboard.field.text != "minha")
            }
        }
    }

    /// “Obrigado” ends where it began, and the finger leaves the first key of “as” long before the event arrives.
    @Test func aSlowFrameLosesNoSwipe() async throws {
        try await withKeyboard { keyboard, plane in
            for word in ["obrigado", "as", "casa"] {
                keyboard.field.text = ""
                keyboard.textDidChange(nil)
                let path = try stroke(word, on: plane)
                let samples = path.enumerated().map { index, point in
                    let sample = GlideTouch()
                    sample.point = point
                    sample.time = 0.5 * Double(index) / Double(path.count - 1)
                    return sample
                }
                plane.touchesBegan([samples[0]], with: nil)
                let touch = samples[0], event = LateEvent()
                event.samples = Array(samples.dropFirst())
                touch.point = path[path.count - 1]
                touch.time = 0.5
                plane.touchesMoved([touch], with: event)
                plane.touchesEnded([touch], with: nil)
                #expect(keyboard.field.text == word, "Swiped \(word) within one frame")

                // A delayed frame can arrive with the lift, without any touchesMoved.
                keyboard.field.text = ""
                keyboard.textDidChange(nil)
                let fast = GlideTouch()
                fast.point = path[0]
                plane.touchesBegan([fast], with: nil)
                fast.point = touch.point
                fast.time = touch.time
                plane.touchesEnded([fast], with: event)
                #expect(keyboard.field.text == word, "Swiped \(word) entirely in the lift event")
            }
        }
    }

    @Test func aSecondFingerEndsTheSwipeAndLosesNothing() async throws {
        try await withKeyboard { keyboard, plane in
            let second = GlideTouch()
            let space = try #require(plane.keys.first { $0.kind == .space })
            second.point = CGPoint(x: space.frame.midX, y: space.frame.midY)
            try swipe(stroke("casa", on: plane), on: plane) { plane.touchesBegan([second], with: nil) }
            plane.touchesEnded([second], with: nil)
            #expect(keyboard.field.text == "casa ")

            // The other thumb is still on Space when the next swipe begins.
            keyboard.field.text = "casa"
            keyboard.textDidChange(nil)
            plane.touchesBegan([second], with: nil)
            try swipe(stroke("mundo", on: plane), on: plane)
            plane.touchesEnded([second], with: nil)
            #expect(keyboard.field.text == "casa mundo")
        }
    }

    @Test func swipesSurviveLateConfirmationsAndNewCapitals() async throws {
        try await withKeyboard { keyboard, plane in
            let field = keyboard.field
            let strip = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroStripView }.first)
            // This host confirms the first word while the finger draws the second one.
            field.delayedContext = ""
            try swipe(stroke("casa", on: plane), on: plane)
            let path = try stroke("mundo", on: plane)
            try swipe(path, on: plane) {
                field.delayedContext = nil
                keyboard.textDidChange(nil)
                #expect(field.text == "casa")
            }
            #expect(field.text == "casa mundo")

            // This one confirms nothing in time. The words still need a space.
            field.text = ""
            keyboard.textDidChange(nil)
            field.delayedContext = ""
            try swipe(stroke("casa", on: plane), on: plane)
            try swipe(path, on: plane)
            field.delayedContext = nil
            keyboard.textDidChange(nil)
            #expect(field.text == "casa mundo")

            // The message is sent, and the next one begins with a tap.
            field.text = ""
            keyboard.textDidChange(nil)
            try swipe(path, on: plane)
            #expect(strip.primarySuggestion?.replacement == "mundo")
            field.text = ""
            keyboard.textDidChange(nil)
            #expect(strip.primarySuggestion == nil)
            keyboard.keyPlane(plane, didPerform: .character("o"))
            #expect(field.text == "o")

            // Capitals arrive in the middle of a stroke.
            field.text = "casa"
            keyboard.textDidChange(nil)
            try swipe(path, on: plane) {
                field.autocapitalizationType = .allCharacters
                keyboard.textDidChange(nil)
            }
            #expect(field.text.lowercased() == "casa mundo")

            // Another field never gets the word.
            field.autocapitalizationType = .none
            field.text = ""
            keyboard.textDidChange(nil)
            try swipe(path, on: plane) { field.documentIdentifier = UUID() }
            #expect(field.text.isEmpty)
        }
    }

    /// Nobody tells the keyboard that a page has put the old text back. Only the letters that a correction changes may go missing.
    @Test func fullWebFieldsKeepTheWord() async throws {
        try await withKeyboard { keyboard, plane in
            let field = keyboard.field
            let strip = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroStripView }.first)
            @MainActor func begin(_ text: String) async throws {
                field.landInsertion()
                (field.text, field.page) = (text, text)
                keyboard.textDidChange(nil)
                try await waitUntil { strip.primarySuggestion != nil }
            }
            field.limit = 10
            try await begin("12345 voce")
            keyboard.keyPlane(plane, didPerform: .space)
            field.landInsertion()
            #expect(field.page == "12345 voc")
            keyboard.keyPlane(plane, didPerform: .backspace(isRepeat: false))
            field.landInsertion()
            // The undo deletes “ê ”, which the page never took.
            #expect(field.page == "12345 ve")

            try await begin("12345 voce")
            keyboard.strip(strip, didSelect: try #require(strip.primarySuggestion))
            field.landInsertion()
            #expect(field.page == "12345 voc")

            // With room to spare the page gets the whole correction.
            field.limit = 11
            try await begin("12345 voce")
            keyboard.keyPlane(plane, didPerform: .space)
            field.landInsertion()
            #expect(field.page == "12345 você ")
        }
    }

    /// A slow app still shows an older text when the next key comes. An edit that looks at it would destroy the new one.
    @Test func slowHostsNeverLoseText() async throws {
        try await withKeyboard { keyboard, plane in
            let field = keyboard.field
            let strip = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroStripView }.first)
            /// What the host shows from now on. Without a text it shows the real one.
            @MainActor func show(_ text: String?) {
                field.delayedContext = text
                keyboard.textDidChange(nil)
            }
            @MainActor func begin(_ text: String) {
                field.text = text
                show(nil)
                show(text)
            }
            @MainActor func type(_ actions: SussurroKeyPlaneView.Action...) {
                for action in actions { keyboard.keyPlane(plane, didPerform: action) }
            }
            // The host shows “voce”, which Space turns into “você”. That would delete the end of “mundo”.
            begin("voce")
            try swipe(stroke("mundo", on: plane), on: plane)
            type(.space, .returnKey)
            #expect(field.text == "voce mundo \n")
            // Space turns “voc” into “você” too, but the field already holds “voce”.
            begin("voc")
            type(.character("e"), .space)
            #expect(field.text == "voce ")
            begin("vocee")
            type(.backspace(isRepeat: false), .space)
            #expect(field.text == "voce ")
            begin("minha casa")
            type(.deleteWord, .deleteWord)
            #expect(field.text == "minha")
            // A letter and a Backspace lead back to the text that the host still shows.
            begin("a voc")
            type(.character("e"), .backspace(isRepeat: false))
            show("a voce")
            type(.space)
            #expect(field.text == "a voc ")
            // The field is full, so the host refuses the swiped word. What stands before it must stay.
            field.limit = 10
            begin("minha casa")
            try swipe(stroke("mundo", on: plane), on: plane)
            type(.backspace(isRepeat: false), .deleteWord)
            #expect(field.text == "minha ca")
            field.limit = .max
            // Taking back “mensagem” deletes it letter by letter, and “mensage” is one of the steps. The strip must not wait.
            begin("mensage")
            show(nil)
            type(.space)
            #expect(field.text == "mensagem ")
            type(.backspace(isRepeat: false))
            #expect(field.text == "mensage")
            keyboard.strip(strip, didSelect: try #require(strip.primarySuggestion))
            #expect(field.text == "mensagem ")

            // The strip waits for the host as well.
            begin("voc")
            let older = try #require(strip.primarySuggestion)
            type(.character("e"))
            keyboard.strip(strip, didSelect: older)
            #expect(field.text == "voce")
            show(nil)
            try await waitUntil { strip.primarySuggestion?.replacement == "você" }
            keyboard.strip(strip, didSelect: try #require(strip.primarySuggestion))
            #expect(field.text == "você ")

            // Two swipes in a row, and the host shows one word after the other.
            for ending in ["casa mundo e", "casa mundo ", "casa"] {
                begin("")
                try swipe(stroke("casa", on: plane), on: plane)
                try swipe(stroke("mundo", on: plane), on: plane)
                show("casa")
                #expect(strip.primarySuggestion?.replacement == "mundo")
                switch ending.last {
                case "e": type(.character("e"))
                case " ": type(.space)
                default:
                    show(nil)
                    type(.backspace(isRepeat: false))
                }
                #expect(field.text == ending)
            }

            // The next sentence begins with a capital at once.
            field.autocapitalizationType = .sentences
            begin("Oi")
            #expect(plane.keys.first?.rawLabel == "q")
            type(.character("."))
            #expect(plane.keys.first?.rawLabel == "Q")
        }
    }

    @Test func slidingTapsStayTapsAndSwipesNeverRedrawTheKeys() async throws {
        try await withKeyboard { keyboard, plane in
            let field = keyboard.field
            let start = try #require(plane.keys.first { $0.character == "r" }), next = try #require(plane.keys.first { $0.character == "t" })
            @MainActor func slide(from: CGPoint, to: CGPoint, resting: TimeInterval) {
                let touch = GlideTouch()
                touch.point = from
                plane.touchesBegan([touch], with: nil)
                touch.time = resting
                for step in 1...6 {
                    touch.point = CGPoint(x: from.x + (to.x - from.x) * CGFloat(step) / 6, y: from.y + (to.y - from.y) * CGFloat(step) / 6)
                    touch.time += 1 / 60
                    plane.touchesMoved([touch], with: nil)
                }
                plane.touchesEnded([touch], with: nil)
            }
            let center = CGPoint(x: start.frame.midX, y: start.frame.midY)
            // A quick tap that drifts half a key still types its letter.
            slide(from: center, to: CGPoint(x: center.x, y: center.y + start.frame.width * 0.45), resting: 0.02)
            #expect(field.text == "r")
            // Someone who waits for the popup and moves one key over corrects the tap.
            field.text = ""
            keyboard.textDidChange(nil)
            slide(from: center, to: CGPoint(x: next.frame.midX, y: next.frame.midY), resting: 0.28)
            #expect(field.text == "t")

            field.text = ""
            keyboard.textDidChange(nil)
            let touch = GlideTouch()
            for (index, point) in try stroke("mundo", on: plane).enumerated() {
                touch.point = point
                touch.time += 1 / 60
                if index == 0 { plane.touchesBegan([touch], with: nil) } else { plane.touchesMoved([touch], with: nil) }
                // The first key pops up and then lets go. From there on only the trail moves.
                if index < 10 { plane.layer.displayIfNeeded() }
                #expect(index < 10 || !plane.layer.needsDisplay(), "Point \(index) redraws the keys")
            }
            plane.touchesEnded([touch], with: nil)
            #expect(field.text == "mundo")
        }
    }

    /// Guesses by iOS take up to 30 ms on the main thread. They may hold up Space, but never a letter.
    @Test func guessesWaitForAPauseOrTheEndOfTheWord() async throws {
        final class Guesser: KeyboardSpellChecking {
            let asked = Mutex(0)
            func isWordValid(_ word: String, language: String) -> Bool { false }
            func guesses(forWord word: String, language: String) -> [String] {
                asked.withLock { $0 += 1 }
                return ["desenvolvimento"]
            }
        }
        try await withKeyboard { keyboard, plane in
            let guesser = Guesser(), typed = "desenvolvimrnyo"
            keyboard.spelling = guesser
            let strip = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroStripView }.first)
            for (index, letter) in typed.enumerated() {
                keyboard.keyPlane(plane, didPerform: .character(String(letter)))
                // The host reports each edit. The strip follows after a frame or two.
                if index % 2 == 0 { keyboard.textDidChange(nil) }
                try await Task.sleep(for: .milliseconds(40))
            }
            #expect(guesser.asked.withLock { $0 } == 0, "A letter waited for iOS")
            keyboard.keyPlane(plane, didPerform: .space)
            #expect(keyboard.field.text == "desenvolvimento ")
            #expect(guesser.asked.withLock { $0 } > 0)

            keyboard.field.text = ""
            keyboard.textDidChange(nil)
            keyboard.field.text = typed
            keyboard.textDidChange(nil)
            #expect(strip.primarySuggestion == nil)
            try await waitUntil { strip.primarySuggestion?.replacement == "desenvolvimento" }
        }
    }

    @Test func editsAndSettingsWhileKeyboardStaysVisible() async throws {
        let keyboard = TypingController(nibName: nil, bundle: nil)
        let defaults = try #require(keyboard.keyboardDefaults)
        defer { defaults.removePersistentDomain(forName: keyboard.suite) }
        var prefs = IOSKeyboardPreferences()
        prefs.typing.autocorrection = false
        prefs.keySounds = false
        prefs.theme = .white
        prefs.save(to: defaults)
        keyboard.loadViewIfNeeded()
        keyboard.view.frame = CGRect(x: 0, y: 0, width: 390, height: 270)
        keyboard.beginAppearanceTransition(true, animated: false)
        keyboard.endAppearanceTransition()
        defer {
            keyboard.beginAppearanceTransition(false, animated: false)
            keyboard.endAppearanceTransition()
        }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.overrideUserInterfaceStyle = .dark
        window.isHidden = false
        host.view.addSubview(keyboard.view)
        defer { window.isHidden = true }
        window.layoutIfNeeded()
        let plane = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroKeyPlaneView }.first)
        let field = keyboard.field
        func enter(_ text: String, delayLast: Bool = false) {
            field.text = ""
            keyboard.textDidChange(nil)
            for (index, ch) in text.enumerated() {
                if delayLast && index == text.count - 1 { field.delayedContext = field.text }
                keyboard.keyPlane(plane, didPerform: ch == " " ? .space : .character(String(ch)))
                field.delayedContext = nil
            }
            keyboard.keyPlane(plane, didPerform: .space)
        }
        enter("Agora faca")
        #expect(field.text == "Agora faca ")
        enter("zqxvplm")
        #expect(defaults.data(forKey: LearnedWordsStore.pendingKey) == nil)
        #expect(!plane.feedback.inputClicks)
        #expect(plane.palette?.keyText == .black)
        prefs.typing.autocorrection = true
        prefs.keySounds = true
        prefs.showNumberRow = true
        prefs.showEmojiKey = false
        prefs.theme = .automatic
        prefs.save(to: defaults)
        KeyboardBridgeStore().postDarwinNotification(KeyboardBridgeStore.preferencesChangedNotification)
        try await waitUntil { plane.feedback.inputClicks }
        field.connected = false
        enter("Agora faca")
        #expect(field.text == "Agora faca ")
        field.connected = true
        enter("zqxvplm")
        #expect(LearnedWordsStore(suiteName: keyboard.suite).pendingCount == 0, "A programmatic edit has no tap evidence")
        #expect(plane.keys.first?.rawLabel == "1")
        #expect(!plane.keys.contains { $0.kind == .emoji })
        for style in [UIUserInterfaceStyle.dark, .light, .dark] {
            window.overrideUserInterfaceStyle = style
            window.layoutIfNeeded()
            #expect(plane.palette?.keyText == (style == .dark ? UIColor.white : UIColor.black))
        }
        enter("Agora faca")
        #expect(field.text == "Agora faça ")
        keyboard.keyPlane(plane, didPerform: .backspace(isRepeat: false))
        #expect(field.text == "Agora faca")
        enter("uma faca")
        #expect(field.text == "uma faca ")
        enter("Agora faca", delayLast: true)
        #expect(field.text == "Agora faça ")
        field.autocorrectionType = .no
        enter("Agora faca")
        #expect(field.text == "Agora faca ")
    }

    @Test func delayedHostUpdatesPreserveUndoAndConsecutiveSpaces() async throws {
        let plugins = try #require(Bundle.main.builtInPlugInsURL)
        let bundle = try #require(Bundle(url: plugins.appendingPathComponent("SussurroKeyboard.appex")))
        let keyboard = TypingController(nibName: nil, bundle: bundle)
        let defaults = try #require(keyboard.keyboardDefaults)
        defer { defaults.removePersistentDomain(forName: keyboard.suite) }
        var settings = AppSettings()
        settings.personalVocabulary = ["SussurroXYZ"]
        settings.save(to: defaults)
        keyboard.loadViewIfNeeded()
        keyboard.beginAppearanceTransition(true, animated: false)
        keyboard.endAppearanceTransition()
        defer {
            keyboard.beginAppearanceTransition(false, animated: false)
            keyboard.endAppearanceTransition()
        }
        let plane = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroKeyPlaneView }.first)
        let strip = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroStripView }.first)
        let field = keyboard.field
        func delayedSpace(after text: String) {
            field.text = text
            keyboard.textDidChange(nil)
            field.delayedContext = text
            keyboard.keyPlane(plane, didPerform: .space)
            field.delayedContext = nil
            keyboard.textDidChange(nil)
        }
        delayedSpace(after: "Agora faca")
        #expect(field.text == "Agora faça ")
        keyboard.keyPlane(plane, didPerform: .backspace(isRepeat: false))
        #expect(field.text == "Agora faca")
        delayedSpace(after: "casa")
        keyboard.keyPlane(plane, didPerform: .space)
        #expect(field.text == "casa. ")

        field.text = "SussurroX"
        keyboard.textDidChange(nil)
        try await waitUntil { strip.primarySuggestion?.replacement == "SussurroXYZ" }
        let completion = try #require(strip.primarySuggestion)
        #expect(completion.replacement == "SussurroXYZ")
        keyboard.keyPlane(plane, didPerform: .character("Y"))
        keyboard.strip(strip, didSelect: completion)
        #expect(field.text == "SussurroXYZ ")

        field.text = "Agora faca"
        keyboard.textDidChange(nil)
        field.delayedContext = field.text
        keyboard.keyPlane(plane, didPerform: .space)
        keyboard.keyPlane(plane, didPerform: .returnKey)
        field.delayedContext = nil
        #expect(field.text == "Agora faça \n")
    }

    @Test func fullFieldKeepsTheWordWhenItRejectsSpace() async throws {
        try await withKeyboard { keyboard, plane in
            let field = keyboard.field
            field.text = "a voce"
            field.limit = field.text.count
            keyboard.textDidChange(nil)
            keyboard.keyPlane(plane, didPerform: .space)
            #expect(field.text == "a você")
        }
    }

    /// iOS joins all insertions of one turn, and an app takes only a lone Return for Search or Send.
    @Test func returnSearchesWithoutCorrecting() async throws {
        try await withKeyboard { keyboard, plane in
            let field = keyboard.field
            for (key, result) in [(UIReturnKeyType.default, "oi você\n"), (.search, "oi voce\n"), (.send, "oi voce\n")] {
                field.returnKeyType = key
                field.text = "oi voce"
                keyboard.textDidChange(nil)
                keyboard.keyPlane(plane, didPerform: .returnKey)
                #expect(field.text == result)
            }
            // Return says nothing about the word, so Space still corrects it.
            field.text = "oi voce"
            keyboard.textDidChange(nil)
            keyboard.keyPlane(plane, didPerform: .space)
            #expect(field.text == "oi você ")
        }
    }

    @Test func typingAndRepeatedHostNotifications() async throws {
        let keyboard = TypingController(nibName: nil, bundle: nil)
        keyboard.loadViewIfNeeded()
        keyboard.beginAppearanceTransition(true, animated: false)
        keyboard.endAppearanceTransition()
        defer {
            keyboard.beginAppearanceTransition(false, animated: false)
            keyboard.endAppearanceTransition()
        }
        let plane = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroKeyPlaneView }.first)
        let field = keyboard.field
        for (text, expected) in [("Agora faca", "Agora faça "), ("uma faca", "uma faca "),
                                 ("meu pais", "meu país "), ("meus pais", "meus pais "),
                                 ("we were", "we were "), ("we’re", "we’re "),
                                 ("Eu nao", "Eu não "), ("voce", "você "), ("I dont", "I don't ")] {
            field.text = text
            keyboard.textDidChange(nil)
            keyboard.keyPlane(plane, didPerform: .space)
            #expect(field.text == expected)
        }
        field.text = "Agora fac"
        keyboard.textDidChange(nil)
        field.delayedContext = field.text
        keyboard.keyPlane(plane, didPerform: .character("a"))
        field.delayedContext = nil
        keyboard.keyPlane(plane, didPerform: .space)
        #expect(field.text == "Agora faça ")
        field.text = ""
        keyboard.textDidChange(nil)
        field.reads = 0
        let sequence = "abcdefghijklmnop"
        for letter in sequence {
            keyboard.keyPlane(plane, didPerform: .character(String(letter)))
            keyboard.textDidChange(nil)
            keyboard.selectionDidChange(nil)
        }
        #expect(field.reads <= sequence.count * 3)
        #expect(field.text == sequence)

        let strip = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroStripView }.first)
        field.text = "Agora fac"
        keyboard.textDidChange(nil)
        keyboard.keyPlane(plane, didPerform: .character("a"))
        try await waitUntil { strip.primarySuggestion?.replacement == "faça" }
        #expect(strip.primarySuggestion?.willAutoReplace == true)
        field.selectedText = "teste"
        keyboard.selectionDidChange(nil)
        #expect(strip.primarySuggestion == nil)
        field.selectedText = nil
        field.documentContextAfterInput = "s"
        keyboard.selectionDidChange(nil)
        #expect(strip.primarySuggestion == nil)
    }

    private struct SilentSpelling: KeyboardSpellChecking {
        var guessesByWord: [String: [String]] = [:]
        func isWordValid(_ word: String, language: String) -> Bool { false }
        func guesses(forWord word: String, language: String) -> [String] {
            guessesByWord[word.lowercased()] ?? []
        }
    }

    /// Taps a point closer to `hit`'s key center than `intended`'s (60% of the way from intended to hit),
    /// still inside `hit`'s key frame, using a real `UITouch` lifecycle on the key plane.
    private func tapBorderLetter(_ intended: String, hitting hit: String, on plane: SussurroKeyPlaneView) throws {
        let iKey = try #require(plane.keys.first { $0.character?.lowercased() == intended })
        let hKey = try #require(plane.keys.first { $0.character?.lowercased() == hit })
        let point = CGPoint(x: 0.40 * iKey.frame.midX + 0.60 * hKey.frame.midX,
                            y: 0.40 * iKey.frame.midY + 0.60 * hKey.frame.midY)
        #expect(SussurroKeyboardLayout.key(at: point, in: plane.keys)?.character?.lowercased() == hit)
        let touch = GlideTouch()
        touch.point = point
        touch.time = ProcessInfo.processInfo.systemUptime
        plane.touchesBegan([touch], with: nil)
        plane.touchesEnded([touch], with: nil)
    }

    private func tapCenterLetter(_ letter: String, on plane: SussurroKeyPlaneView) throws {
        let key = try #require(plane.keys.first { $0.character?.lowercased() == letter })
        let touch = GlideTouch()
        touch.point = CGPoint(x: key.frame.midX, y: key.frame.midY)
        touch.time = ProcessInfo.processInfo.systemUptime
        plane.touchesBegan([touch], with: nil)
        plane.touchesEnded([touch], with: nil)
    }

    @Test func onlyLearnAfterTheHostKeepsTheSeparatorAndNextWord() async throws {
        try await withKeyboard { keyboard, plane in
            let field = keyboard.field
            let store = LearnedWordsStore(suiteName: keyboard.suite)
            @MainActor func word(_ value: String) throws {
                for ch in value { try tapCenterLetter(String(ch), on: plane) }
                // WebKit batches the insertions of a turn. Accept the letters before testing the separator.
                if field.page != nil { field.landInsertion() }
                let space = try #require(plane.keys.first { $0.kind == .space })
                let touch = GlideTouch()
                touch.point = CGPoint(x: space.frame.midX, y: space.frame.midY)
                touch.time = ProcessInfo.processInfo.systemUptime
                plane.touchesBegan([touch], with: nil)
                plane.touchesEnded([touch], with: nil)
            }
            @MainActor func count() -> Int {
                store.reload()
                return store.pendingCount
            }
            field.limit = 7
            field.page = ""
            try word("zqxvplm")
            field.landInsertion()
            #expect(field.page == "zqxvplm")
            #expect(field.text == "zqxvplm ")
            field.text = try #require(field.page)
            keyboard.textDidChange(nil)
            #expect(count() == 0)
            field.limit = .max
            field.page = nil
            field.text = ""
            keyboard.textDidChange(nil)
            try word("zqxvplm")
            #expect(count() == 0)
            keyboard.keyPlane(plane, didPerform: .backspace(isRepeat: false))
            keyboard.keyPlane(plane, didPerform: .space)
            try word("hoje")
            #expect(count() == 0)
            try word("zqxvplm")
            store.clearAll()
            try word("hoje")
            #expect(count() == 0)
            keyboard.field.documentIdentifier = UUID()
            keyboard.field.text = ""
            keyboard.textDidChange(nil)
            KeyboardBridgeStore().postDarwinNotification(KeyboardBridgeStore.preferencesChangedNotification)
            try await Task.sleep(for: .milliseconds(100))
            try word("zqxvplm")
            #expect(count() == 0)
            try word("hoje")
            #expect(count() == 1)
            for session in 2...3 {
                keyboard.beginAppearanceTransition(false, animated: false)
                keyboard.endAppearanceTransition()
                keyboard.beginAppearanceTransition(true, animated: false)
                keyboard.endAppearanceTransition()
                try await waitUntil { keyboard.glideTarget != nil }
                try word("zqxvplm")
                try word("hoje")
                store.reload()
                #expect(store.contains("zqxvplm") == (session == 3))
            }
        }
    }

    @Test func deliveryIsIndependentOfLearningEligibility() async throws {
        try await withKeyboard { keyboard, _ in
            keyboard.access = true
            let field = keyboard.field
            let strip = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroStripView }.first)
            for kind: UIKeyboardType in [.URL, .emailAddress, .webSearch] {
                field.keyboardType = kind
                field.textContentType = kind == .emailAddress ? .emailAddress : nil
                field.text = ""
                keyboard.textDidChange(nil)
                keyboard.deliverPersistedTranscript("Busca", startedAt: TypingContext(field).target)
                #expect(field.text == "Busca ")
                field.isSecureTextEntry = true
                keyboard.deliverPersistedTranscript("Recusado", startedAt: TypingContext(field).target)
                #expect(field.text == "Busca " && strip.activeChip == .message)
                field.isSecureTextEntry = false
            }
        }
    }

    @Test func promptDraftStaysInTheOriginalKeyboardSession() async throws {
        try await withKeyboard { keyboard, plane in
            keyboard.access = true
            let strip = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroStripView }.first)
            enum Change: CaseIterable {
                case field, dismissal, lostAccess, secure, oneTimeCode
                case keyBeforeNotification, submitBeforeNotification
            }
            for change in Change.allCases {
                keyboard.stripVoiceKeySlideUp(strip)
                let menu = try #require(keyboard.view.subviews.flatMap(\.subviews)
                    .compactMap { $0 as? SussurroStyleMenuOverlay }.first)
                menu.onAIPrompt?()
                keyboard.keyPlane(plane, didPerform: .character("a"))
                keyboard.selectionDidChange(nil)
                #expect(strip.activeChip == .aiPrompt && keyboard.field.text.isEmpty)
                switch change {
                case .dismissal:
                    keyboard.beginAppearanceTransition(false, animated: false)
                    keyboard.endAppearanceTransition()
                    keyboard.beginAppearanceTransition(true, animated: false)
                    keyboard.endAppearanceTransition()
                case .keyBeforeNotification:
                    keyboard.field.isSecureTextEntry = true
                    keyboard.keyPlane(plane, didPerform: .character("x"))
                case .submitBeforeNotification:
                    keyboard.field.documentIdentifier = UUID()
                    keyboard.strip(strip, didTapChipAction: .aiPrompt)
                case .field:
                    keyboard.field.documentIdentifier = UUID()
                    keyboard.textDidChange(nil)
                case .lostAccess:
                    keyboard.access = false
                    keyboard.textDidChange(nil)
                case .secure:
                    keyboard.field.isSecureTextEntry = true
                    keyboard.textDidChange(nil)
                case .oneTimeCode:
                    keyboard.field.textContentType = .oneTimeCode
                    keyboard.textDidChange(nil)
                }
                #expect(keyboard.field.text.isEmpty)
                keyboard.access = true
                keyboard.field.isSecureTextEntry = false
                keyboard.field.textContentType = nil
                #expect(strip.activeChip != .aiPrompt)
                keyboard.keyPlane(plane, didPerform: .character("b"))
                #expect(keyboard.field.text == "b")
                keyboard.keyPlane(plane, didPerform: .backspace(isRepeat: false))
            }
        }
    }

    @Test func aGeneratedReplyDoesNotReplaceASelectionOrCopyToAnotherField() async throws {
        try await withKeyboard { keyboard, _ in
            let field = keyboard.field
            let strip = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroStripView }.first)
            keyboard.access = true
            let clipboard = UIPasteboard.general.changeCount
            field.selectedText = "original"
            keyboard.deliverGeneratedReply("reply", startedAt: TypingContext(field).target)
            #expect(strip.activeChip == .copyReply && field.text.isEmpty)
            field.documentIdentifier = UUID()
            keyboard.strip(strip, didTapChipAction: .copyReply)
            #expect(strip.activeChip == .message && UIPasteboard.general.changeCount == clipboard)
            field.isSecureTextEntry = true
            keyboard.deliverGeneratedReply("private", startedAt: TypingContext(field).target)
            #expect(strip.activeChip == .message && field.text.isEmpty)
            field.isSecureTextEntry = false
            field.selectedText = nil
            keyboard.deliverGeneratedReply("reply", startedAt: TypingContext(field).target)
            #expect(field.text == "reply" && UIPasteboard.general.changeCount == clipboard)
        }
    }

    @Test func savedDictationRechecksTheOfferedDestination() async throws {
        try await withKeyboard { keyboard, _ in
            let field = keyboard.field
            let strip = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroStripView }.first)
            let initial = TypingContext(field).target
            keyboard.access = true
            let clipboard = UIPasteboard.general.changeCount
            field.documentIdentifier = UUID()
            keyboard.textDidChange(nil)
            keyboard.deliverPersistedTranscript("Flamengo", startedAt: initial)
            #expect(field.text.isEmpty && strip.activeChip == .fieldChanged)
            #expect(UIPasteboard.general.changeCount == clipboard)
            field.documentIdentifier = UUID()
            keyboard.strip(strip, didTapChipAction: .fieldChanged)
            #expect(field.text.isEmpty)
            keyboard.deliverPersistedTranscript("Flamengo", startedAt: nil)
            keyboard.access = false
            keyboard.strip(strip, didTapChipAction: .fieldChanged)
            #expect(field.text.isEmpty)
            keyboard.access = true
            field.connected = false
            keyboard.deliverPersistedTranscript("Flamengo", startedAt: TypingContext(field).target)
            #expect(field.text.isEmpty && strip.activeChip != .fieldChanged)
            field.connected = true
            keyboard.deliverPersistedTranscript("Flamengo", startedAt: nil)
            keyboard.strip(strip, didTapChipAction: .fieldChanged)
            keyboard.strip(strip, didTapChipAction: .fieldChanged)
            #expect(field.text == "Flamengo ")
            keyboard.strip(strip, didTapChipAction: .undoDictation)
            #expect(field.text.isEmpty)
            keyboard.deliverPersistedTranscript("Hoje", startedAt: TypingContext(field).target)
            #expect(field.text == "Hoje ")
            field.selectedText = "Hoje"
            keyboard.deliverPersistedTranscript("skip", startedAt: TypingContext(field).target)
            #expect(field.text == "Hoje " && strip.activeChip != .fieldChanged)
        }
    }

    @Test func typedCorrectionMatchesStripAndUndo() async throws {
        try await withKeyboard { keyboard, plane in
            let strip = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroStripView }.first)
            let field = keyboard.field
            for (typed, expected) in [("keybaord", "keyboard"), ("tomorow", "tomorrow"), ("mensgaem", "mensagem")] {
                field.text = ""
                keyboard.textDidChange(nil)
                for ch in typed { try tapCenterLetter(String(ch), on: plane) }
                try await waitUntil { strip.primarySuggestion?.replacement == expected }
                #expect(strip.primarySuggestion?.willAutoReplace == true)
                #expect(field.text == typed)
                keyboard.keyPlane(plane, didPerform: .space)
                #expect(field.text == expected + " ")
                keyboard.keyPlane(plane, didPerform: .backspace(isRepeat: false))
                #expect(field.text == typed)
                keyboard.keyPlane(plane, didPerform: .space)
                #expect(field.text == typed + " ")
            }
        }
    }

    @Test func systemCompletionAfterPause() async throws {
        struct SystemOnly: KeyboardSpellChecking {
            func isWordValid(_ word: String, language: String) -> Bool { word == "zztrans" }
            func guesses(forWord word: String, language: String) -> [String] { [] }
            func completions(forPartialWord word: String, language: String) -> [String] {
                word == "zztrans" ? ["zztransmit"] : []
            }
        }
        try await withKeyboard { keyboard, plane in
            keyboard.spelling = SystemOnly()
            let strip = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroStripView }.first)
            for ch in "zztrans" { try tapCenterLetter(String(ch), on: plane) }
            try await waitUntil { strip.primarySuggestion?.replacement == "zztransmit" }
            let completion = try #require(strip.primarySuggestion)
            #expect(!completion.willAutoReplace)
            #expect(keyboard.field.text == "zztrans")
            keyboard.strip(strip, didSelect: completion)
            #expect(keyboard.field.text == "zztransmit ")
        }
    }

    @Test func borderTapsFixMultiSubstitutionTyposEndToEnd() async throws {
        try await withKeyboard { keyboard, plane in
            keyboard.spelling = SilentSpelling()
            let field = keyboard.field

            // Without touch evidence, the same nearest-key string is not a 1-slip neighbor of "mundo".
            field.text = ""
            keyboard.textDidChange(nil)
            for ch in "nindo" { keyboard.keyPlane(plane, didPerform: .character(String(ch))) }
            #expect(field.text == "nindo")
            keyboard.keyPlane(plane, didPerform: .space)
            #expect(field.text == "nindo ")

            // Real border taps: m's tap lands inside n, u's tap inside i; finger near m and u decodes "mundo".
            field.text = ""
            keyboard.textDidChange(nil)
            try tapBorderLetter("m", hitting: "n", on: plane)
            try tapBorderLetter("u", hitting: "i", on: plane)
            try tapCenterLetter("n", on: plane)
            try tapCenterLetter("d", on: plane)
            try tapCenterLetter("o", on: plane)
            #expect(field.text == "nindo")
            keyboard.keyPlane(plane, didPerform: .space)
            #expect(field.text == "mundo ")

            // Three border substitutions: t->y, e->r, c->x, rest centered -> typed "yrxlado", meant "teclado".
            field.text = ""
            keyboard.textDidChange(nil)
            try tapBorderLetter("t", hitting: "y", on: plane)
            try tapBorderLetter("e", hitting: "r", on: plane)
            try tapBorderLetter("c", hitting: "x", on: plane)
            for letter in ["l", "a", "d", "o"] { try tapCenterLetter(letter, on: plane) }
            #expect(field.text == "yrxlado")
            keyboard.keyPlane(plane, didPerform: .space)
            #expect(field.text == "teclado ")
        }
    }

    @Test func deadCenterTapsDoNotAutoRewriteUnknownNamesInUIKit() async throws {
        try await withKeyboard { keyboard, plane in
            keyboard.spelling = SilentSpelling(guessesByWord: ["fadil": ["fazer", "fácil"]])
            let field = keyboard.field
            for letter in ["f", "a", "d", "i", "l"] { try tapCenterLetter(letter, on: plane) }
            #expect(field.text == "fadil")
            keyboard.keyPlane(plane, didPerform: .space)
            #expect(field.text == "fadil ")
        }
    }

    @Test func doubleSpaceDoesNotInsertPeriodInURLOrEmailFields() async throws {
        try await withKeyboard { keyboard, plane in
            let field = keyboard.field
            for kind in [UIKeyboardType.URL, UIKeyboardType.emailAddress] {
                field.keyboardType = kind
                field.text = "exemplo"
                keyboard.textDidChange(nil)
                keyboard.keyPlane(plane, didPerform: .space)
                keyboard.keyPlane(plane, didPerform: .space)
                #expect(field.text == "exemplo  ", "No auto-period in URL/email fields")
            }
            field.keyboardType = .default
            field.text = "exemplo"
            keyboard.textDidChange(nil)
            keyboard.keyPlane(plane, didPerform: .space)
            keyboard.keyPlane(plane, didPerform: .space)
            #expect(field.text == "exemplo. ")
        }
    }

    @Test func clearingLearnedWordsRefreshesTheVisibleStrip() async throws {
        try await withKeyboard { keyboard, _ in
            keyboard.spelling = SilentSpelling()
            let strip = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroStripView }.first)
            let store = LearnedWordsStore(suiteName: keyboard.suite)
            let word = "zqxvelora"
            store.learnExplicitly(word)
            keyboard.field.text = "zqxvel"
            keyboard.textDidChange(nil)
            @MainActor func offersWord() -> Bool {
                for view in strip.subviews where !view.isHidden {
                    if view.accessibilityLabel == word { return true }
                }
                return false
            }
            let bridge = KeyboardBridgeStore()
            bridge.postDarwinNotification(KeyboardBridgeStore.preferencesChangedNotification)
            try await waitUntil { offersWord() }
            #expect(store.clearAll())
            bridge.postDarwinNotification(KeyboardBridgeStore.preferencesChangedNotification)
            try await waitUntil { !offersWord() }
            #expect(keyboard.field.text == "zqxvel")
        }
    }

    @Test func repeatedRevertsPersistPairRejectionAndRespectPrivacy() async throws {
        try await withKeyboard { keyboard, plane in
            keyboard.spelling = SilentSpelling()
            let field = keyboard.field
            let store = LearnedWordsStore(suiteName: keyboard.suite)
            let pair = RejectedCorrectionPair(typed: "mensage", correction: "mensagem")

            field.text = "mensage"
            keyboard.textDidChange(nil)
            keyboard.keyPlane(plane, didPerform: .space)
            #expect(field.text == "mensagem ")
            keyboard.keyPlane(plane, didPerform: .backspace(isRepeat: false))
            #expect(field.text == "mensage")
            store.reload()
            #expect(store.rejectedPairs().isEmpty, "First revert must not hard-block in future sessions")

            // Next word Space clears the single-word session suppression, like continued typing does.
            keyboard.keyPlane(plane, didPerform: .space)
            #expect(field.text == "mensage ")
            field.text = "mensage"
            keyboard.textDidChange(nil)
            keyboard.keyPlane(plane, didPerform: .space)
            #expect(field.text == "mensagem ")
            keyboard.keyPlane(plane, didPerform: .backspace(isRepeat: false))
            #expect(field.text == "mensage")
            store.reload()
            #expect(store.rejectedPairs().contains(pair), "Second rejection of the same pair persists")
            #expect(LearnedWordsStore(suiteName: keyboard.suite).rejectedPairs().contains(pair))

            // Clear session suppression with a boundary, then type the token fresh: persisted rejection still blocks.
            keyboard.keyPlane(plane, didPerform: .space)
            field.text = "mensage"
            keyboard.textDidChange(nil)
            keyboard.keyPlane(plane, didPerform: .space)
            #expect(field.text == "mensage ")
        }

        // Same repeated reverts in a sensitive/non-prose field must never persist.
        try await withKeyboard { keyboard, plane in
            keyboard.spelling = SilentSpelling()
            let field = keyboard.field
            field.textContentType = .emailAddress
            for _ in 0..<2 {
                field.text = "mensage"
                keyboard.textDidChange(nil)
                keyboard.keyPlane(plane, didPerform: .space)
                keyboard.keyPlane(plane, didPerform: .backspace(isRepeat: false))
                #expect(field.text == "mensage")
                keyboard.keyPlane(plane, didPerform: .space)
            }
            let defaults = try #require(keyboard.keyboardDefaults)
            #expect(defaults.data(forKey: LearnedWordsStore.rejectionsKey) == nil)
            #expect(LearnedWordsStore(suiteName: keyboard.suite).rejectedPairs().isEmpty)
        }
    }

    @Test func realTouchTypingFixesAccentedPortugueseAndContextualWordsWithUndo() async throws {
        try await withKeyboard { keyboard, plane in
            let field = keyboard.field
            @MainActor func typeAndSpace(_ phrase: String) throws {
                field.text = ""
                keyboard.textDidChange(nil)
                for ch in phrase {
                    if ch == " " {
                        keyboard.keyPlane(plane, didPerform: .space)
                    } else {
                        try tapCenterLetter(String(ch), on: plane)
                    }
                }
                keyboard.keyPlane(plane, didPerform: .space)
            }
            for (typed, expected) in [("rapidp", "rápido "), ("coracai", "coração "),
                                      ("eu so", "eu só "), ("manda um audio", "manda um áudio ")] {
                try typeAndSpace(typed)
                #expect(field.text == expected, "Typed \(typed)")
                keyboard.keyPlane(plane, didPerform: .backspace(isRepeat: false))
                #expect(field.text == typed, "Undo \(typed)")
            }

            // Rare accent ("fuça") must yield to border-tap spatial decoding ("fica") both immediately and after pause.
            for waitForPause in [false, true] {
                field.text = ""
                keyboard.textDidChange(nil)
                try tapCenterLetter("f", on: plane)
                try tapBorderLetter("i", hitting: "u", on: plane)
                try tapCenterLetter("c", on: plane)
                try tapCenterLetter("a", on: plane)
                if waitForPause {
                    try await Task.sleep(for: .milliseconds(220))
                }
                keyboard.keyPlane(plane, didPerform: .space)
                #expect(field.text == "fica ", "fuca border tap waitForPause=\(waitForPause)")
            }
        }
    }

    @Test func portugueseAccentedTapsAndContextInUIKit() async throws {
        try await withKeyboard { keyboard, plane in
            let field = keyboard.field
            let strip = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroStripView }.first)
            @MainActor func tapKey(_ kind: KeyboardKeyModel.Kind) throws {
                let key = try #require(plane.keys.first { $0.kind == kind })
                let touch = GlideTouch()
                touch.point = CGPoint(x: key.frame.midX, y: key.frame.midY)
                touch.time = ProcessInfo.processInfo.systemUptime
                plane.touchesBegan([touch], with: nil)
                plane.touchesEnded([touch], with: nil)
            }
            @MainActor func typeWord(_ typed: String) throws {
                field.text = ""
                keyboard.textDidChange(nil)
                for ch in typed {
                    if ch == " " {
                        try tapKey(.space)
                    } else if ch.isUppercase {
                        try tapKey(.shift)
                        try tapCenterLetter(ch.lowercased(), on: plane)
                    } else {
                        try tapCenterLetter(String(ch), on: plane)
                    }
                }
            }
            for (typed, expected) in [
                ("tanbem", "também "),
                ("prpximo", "próximo "),
                ("famila", "família "),
                ("amga", "amga "),
                ("Minha irma", "Minha irmã "),
                ("no cafe", "no café "),
                ("o video", "o vídeo "),
                ("fadil", "fadil "),
                ("no audio", "no audio "),
                ("oque", "oque "),
            ] {
                try typeWord(typed)
                try tapKey(.space)
                #expect(field.text == expected, "UIKit tap '\(typed)' expected '\(expected)', got '\(field.text)'")
            }

            // Protected shorthand "oque" offers "o que" on tap without auto-replacing.
            // Run before Backspace undo so the 1.2 s revert confirmation chip does not hide the suggestion slots.
            try typeWord("oque")
            try await waitUntil { strip.primarySuggestion?.replacement == "o que" }
            let completion = try #require(strip.primarySuggestion)
            #expect(!completion.willAutoReplace)
            let oQueControl = try #require(
                strip.subviews.compactMap { $0 as? UIControl }.first { !$0.isHidden && $0.accessibilityLabel == "o que" }
            )
            oQueControl.sendActions(for: .touchUpInside)
            #expect(field.text == "o que ")

            // Space after strip highlight, followed by one-Backspace undo, through real key-plane touches.
            try typeWord("tanbem")
            try await waitUntil { strip.primarySuggestion?.replacement == "também" }
            #expect(strip.primarySuggestion?.willAutoReplace == true)
            try tapKey(.space)
            #expect(field.text == "também ")
            try tapKey(.backspace)
            #expect(field.text == "tanbem")
            try tapKey(.space)
            #expect(field.text == "tanbem ")
        }
    }

    @Test func smartPunctuationHeldSpaceChordedShiftDictationSpacingAndDuoMetrics() async throws {
        // Duo cover layout (Hex #4871) and iPhone SE height calibration.
        let duoOld = KeyboardMetrics.resolve(KeyboardMetrics.Environment(
            isPad: false, isFloating: false, isLandscape: false, containerWidth: 466, screenMaxDimension: 852,
            systemMajorVersion: 27, systemMinorVersion: 2
        ))
        let duoNew = KeyboardMetrics.resolve(KeyboardMetrics.Environment(
            isPad: false, isFloating: false, isLandscape: false, containerWidth: 466, screenMaxDimension: 852,
            systemMajorVersion: 27, systemMinorVersion: 3
        ))
        let se = KeyboardMetrics.resolve(KeyboardMetrics.Environment(
            isPad: false, isFloating: false, isLandscape: false, containerWidth: 375, screenMaxDimension: 667,
            systemMajorVersion: 27, systemMinorVersion: 3
        ))
        #expect(duoOld.side == 6.5)
        #expect(duoNew.side == 18.5)
        #expect(se.keyHeight == 42)

        // Enhanced auto-capitalization (CC = 9).
        #expect(KeyboardLayoutEngine.shouldAutoCapitalize(contextBefore: "He said \"Hi.\" "))
        #expect(KeyboardLayoutEngine.shouldAutoCapitalize(contextBefore: "Fim… "))
        #expect(!KeyboardLayoutEngine.shouldAutoCapitalize(contextBefore: nil, hasText: true))
        #expect(KeyboardLayoutEngine.shouldAutoCapitalize(contextBefore: nil, hasText: false))

        try await withKeyboard { keyboard, plane in
            let field = keyboard.field
            let strip = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroStripView }.first)
            keyboard.access = true

            // 1. Suggestion joiner drops the suggestion's trailing space before comma/period, including next-word suggestions.
            field.text = ""
            keyboard.textDidChange(nil)
            for ch in "oque" { try tapCenterLetter(String(ch), on: plane) }
            try await waitUntil { strip.primarySuggestion?.replacement == "o que" }
            keyboard.strip(strip, didSelect: try #require(strip.primarySuggestion))
            #expect(field.text == "o que ")
            keyboard.keyPlane(plane, didPerform: .character(","))
            #expect(field.text == "o que,")

            field.text = "good "
            field.documentContextAfterInput = nil
            keyboard.textDidChange(nil)
            keyboard.strip(strip, didSelect: KeyboardSuggestion(displayText: "morning", replacement: "morning", kind: .nextWord))
            #expect(field.text == "good morning ")
            keyboard.keyPlane(plane, didPerform: .character(","))
            #expect(field.text == "good morning,")

            field.text = "good "
            field.documentContextAfterInput = " team"
            keyboard.textDidChange(nil)
            keyboard.strip(strip, didSelect: KeyboardSuggestion(displayText: "morning", replacement: "morning", kind: .nextWord))
            #expect(field.text == "good morning")
            field.documentContextAfterInput = nil

            // 2. Mid-sentence held space avoids double space before existing space, flushes before next word, opening quote, and emoji.
            field.text = ""
            field.documentContextAfterInput = " fox"
            keyboard.textDidChange(nil)
            keyboard.keyPlane(plane, didPerform: .character("b"))
            keyboard.keyPlane(plane, didPerform: .character("i"))
            keyboard.keyPlane(plane, didPerform: .character("g"))
            keyboard.keyPlane(plane, didPerform: .space)
            #expect(field.text == "big")
            keyboard.keyPlane(plane, didPerform: .character("c"))
            #expect(field.text == "big c")

            field.text = ""
            field.documentContextAfterInput = " fox"
            field.smartQuotesType = .yes
            keyboard.textDidChange(nil)
            for ch in "big" { keyboard.keyPlane(plane, didPerform: .character(String(ch))) }
            keyboard.keyPlane(plane, didPerform: .space)
            keyboard.keyPlane(plane, didPerform: .character("\""))
            #expect(field.text == "big “")

            field.text = "big"
            field.documentContextAfterInput = "\"quoted\""
            keyboard.textDidChange(nil)
            keyboard.keyPlane(plane, didPerform: .space)
            #expect(field.text == "big ")
            field.documentContextAfterInput = nil

            // 3. Smart quotes & em dashes in prose fields, respecting .no, sensitive content types, ASCII-only, and HostText safety.
            field.text = ""
            field.smartQuotesType = .yes
            field.smartDashesType = .yes
            keyboard.textDidChange(nil)
            keyboard.keyPlane(plane, didPerform: .character("\""))
            keyboard.keyPlane(plane, didPerform: .character("h"))
            keyboard.keyPlane(plane, didPerform: .character("i"))
            keyboard.keyPlane(plane, didPerform: .character("\""))
            #expect(field.text == "“hi”")
            keyboard.keyPlane(plane, didPerform: .character("-"))
            keyboard.keyPlane(plane, didPerform: .character("-"))
            keyboard.keyPlane(plane, didPerform: .character("\""))
            #expect(field.text == "“hi”—“")

            // Curly apostrophe word deletion deletes the entire contraction.
            field.text = "don’t"
            keyboard.textDidChange(nil)
            keyboard.keyPlane(plane, didPerform: .deleteWord)
            #expect(field.text == "")

            // Unconfirmed full field or non-empty selection never deletes a real character on `--`.
            field.text = "ab"
            field.limit = 2
            keyboard.textDidChange(nil)
            keyboard.keyPlane(plane, didPerform: .character("-"))
            keyboard.keyPlane(plane, didPerform: .character("-"))
            #expect(field.text == "ab")
            field.limit = Int.max

            field.text = "a-"
            field.selectedText = "x"
            keyboard.textDidChange(nil)
            keyboard.keyPlane(plane, didPerform: .character("-"))
            #expect(field.text == "a--")
            field.selectedText = nil

            // Sensitive fields and ASCII-only keyboards never apply smart punctuation even when not secure.
            field.text = ""
            field.isSecureTextEntry = false
            field.textContentType = .password
            keyboard.textDidChange(nil)
            keyboard.keyPlane(plane, didPerform: .character("\""))
            keyboard.keyPlane(plane, didPerform: .character("-"))
            keyboard.keyPlane(plane, didPerform: .character("-"))
            #expect(field.text == "\"--")
            field.textContentType = nil

            field.text = ""
            field.keyboardType = .asciiCapable
            keyboard.textDidChange(nil)
            keyboard.keyPlane(plane, didPerform: .character("'"))
            keyboard.keyPlane(plane, didPerform: .character("-"))
            keyboard.keyPlane(plane, didPerform: .character("-"))
            #expect(field.text == "'--")
            field.keyboardType = .default

            field.text = ""
            field.smartQuotesType = .no
            field.smartDashesType = .no
            keyboard.textDidChange(nil)
            keyboard.keyPlane(plane, didPerform: .character("\""))
            keyboard.keyPlane(plane, didPerform: .character("-"))
            keyboard.keyPlane(plane, didPerform: .character("-"))
            #expect(field.text == "\"--")
            field.smartQuotesType = .default
            field.smartDashesType = .default

            // 4. Chorded Shift: works mid-sentence AND at sentence start (auto-cap active), while tapping Shift at sentence start still cancels auto-cap.
            field.text = "hello "
            keyboard.textDidChange(nil)
            let shiftKey = try #require(plane.keys.first { $0.kind == .shift })
            let shiftTouch = GlideTouch()
            shiftTouch.point = CGPoint(x: shiftKey.frame.midX, y: shiftKey.frame.midY)
            shiftTouch.time = ProcessInfo.processInfo.systemUptime
            plane.touchesBegan([shiftTouch], with: nil)
            try tapCenterLetter("a", on: plane)
            try tapCenterLetter("b", on: plane)
            plane.touchesEnded([shiftTouch], with: nil)
            try tapCenterLetter("c", on: plane)
            #expect(field.text == "hello ABc")

            field.autocapitalizationType = .sentences
            field.text = ""
            keyboard.textDidChange(nil)
            #expect(plane.keys.contains { $0.character == "A" })
            let startShiftTouch = GlideTouch()
            startShiftTouch.point = CGPoint(x: shiftKey.frame.midX, y: shiftKey.frame.midY)
            startShiftTouch.time = ProcessInfo.processInfo.systemUptime
            plane.touchesBegan([startShiftTouch], with: nil)
            try tapCenterLetter("a", on: plane)
            try tapCenterLetter("b", on: plane)
            plane.touchesEnded([startShiftTouch], with: nil)
            try tapCenterLetter("c", on: plane)
            #expect(field.text == "ABc")

            field.text = ""
            keyboard.textDidChange(nil)
            #expect(plane.keys.contains { $0.character == "A" })
            let tapShiftTouch = GlideTouch()
            tapShiftTouch.point = CGPoint(x: shiftKey.frame.midX, y: shiftKey.frame.midY)
            tapShiftTouch.time = ProcessInfo.processInfo.systemUptime
            plane.touchesBegan([tapShiftTouch], with: nil)
            plane.touchesEnded([tapShiftTouch], with: nil)
            try tapCenterLetter("a", on: plane)
            #expect(field.text == "a")
            field.autocapitalizationType = .none

            // 5. Smart dictation spacing: leading space after word, no double space before existing space, Undo exact.
            field.text = "Olá"
            field.documentContextAfterInput = nil
            keyboard.textDidChange(nil)
            keyboard.deliverPersistedTranscript("Mundo", startedAt: TypingContext(field).target)
            #expect(field.text == "Olá Mundo ")
            keyboard.strip(strip, didTapChipAction: .undoDictation)
            #expect(field.text == "Olá")

            field.text = "Olá "
            field.documentContextAfterInput = " hoje"
            keyboard.textDidChange(nil)
            keyboard.deliverPersistedTranscript("bom", startedAt: TypingContext(field).target)
            #expect(field.text == "Olá bom")
            field.documentContextAfterInput = nil

            // 6. Lockdown Mode chip and localized capture error codes.
            strip.showLockdownHint(in: .enUS)
            #expect(strip.activeChip == .lockdownHint)
            strip.hideChip(.lockdownHint)
            #expect(strip.activeChip == nil)
            #expect(WebKitKeyboardCapture.localizedError(code: "mic_denied", language: .ptBR) == "Permissão de microfone negada.")
            #expect(WebKitKeyboardCapture.localizedError(code: "mic_denied", language: .enUS) == "Microphone permission denied.")
            #expect(WebKitKeyboardCapture.localizedError(code: "mic_busy", language: .ptBR) == "Microfone ocupado por outro app.")
            #expect(WebKitKeyboardCapture.localizedError(code: nil, language: .enUS) == "Audio capture error.")
        }
    }
}
