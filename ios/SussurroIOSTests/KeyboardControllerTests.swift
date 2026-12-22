import SussurroCore
import Testing
import UIKit

@MainActor
private final class GlideTouch: UITouch {
    var point = CGPoint.zero
    override func location(in view: UIView?) -> CGPoint { point }
}

@MainActor
private final class TypingProxy: NSObject, UITextDocumentProxy {
    var text = ""
    var delayedContext: String?
    var reads = 0
    var documentContextBeforeInput: String? {
        reads += 1
        return delayedContext ?? text
    }
    var documentContextAfterInput: String?
    var selectedText: String?
    var documentInputMode: UITextInputMode? { nil }
    let documentIdentifier = UUID()
    var spellCheckingType = UITextSpellCheckingType.default
    var keyboardType = UIKeyboardType.default
    var isSecureTextEntry = false
    var autocorrectionType = UITextAutocorrectionType.yes
    var autocapitalizationType = UITextAutocapitalizationType.sentences
    var hasText: Bool { !text.isEmpty }
    func adjustTextPosition(byCharacterOffset offset: Int) {}
    func setMarkedText(_ markedText: String, selectedRange: NSRange) {}
    func unmarkText() {}
    func insertText(_ string: String) { text += string }
    func deleteBackward() { if !text.isEmpty { text.removeLast() } }
}

@MainActor
private class TypingController: KeyboardViewController {
    let field = TypingProxy()
    let suite = "keyboard-tests-" + UUID().uuidString
    override var keyboardDefaults: UserDefaults? { UserDefaults(suiteName: suite) }
    override var textDocumentProxy: any UITextDocumentProxy { field }
    override var hasFullAccess: Bool { false }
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

    private struct Unavailable: KeyboardSpellChecking {
        func isWordValid(_ word: String, language: String) -> Bool { true }
        func guesses(forWord word: String, language: String) -> [String] { [] }
        func completions(forPartialWord partial: String, language: String) -> [String] { [] }
    }

    @Test func refreshesTypedWordAfterVocabularyRecovery() async throws {
        let plugins = try #require(Bundle.main.builtInPlugInsURL)
        let bundle = try #require(Bundle(url: plugins.appendingPathComponent("SussurroKeyboard.appex")))
        final class RecoveryController: TypingController {
            override var spellChecker: any KeyboardSpellChecking { Unavailable() }
            // The simulator reports zero. Model a device that has regained sufficient headroom.
            override func availableMemoryBytes() -> UInt64 { KeyboardLaunchWork.optionalHeadroomNeeded }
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
        try await waitUntil { strip.primarySuggestion?.replacement == "português" }
        #expect(keyboard.glideTarget == nil)
        let plane = try #require(keyboard.view.subviews.compactMap { $0 as? SussurroKeyPlaneView }.first)
        keyboard.keyPlane(plane, didPerform: .space)
        #expect(keyboard.field.text == "português ")
    }

    @Test func bundledCorrectionWithoutSystemDictionaries() async throws {
        let plugins = try #require(Bundle.main.builtInPlugInsURL)
        let bundle = try #require(Bundle(url: plugins.appendingPathComponent("SussurroKeyboard.appex")))
        let vocabulary = await GlideVocabulary.readIndexes(in: bundle)
        var engine = KeyboardAutocorrectEngine()
        for language in [SupportedLanguage.pt, .en] {
            for (prefix, expected) in [("confir", language == .pt ? "confirmação" : "confirmation"),
                                       ("transcri", language == .pt ? "transcrição" : "transcription"),
                                       ("autent", "autenticação"), ("screensh", "screenshot"),
                                       ("Transcriç", "Transcrição"), ("workfl", "workflow")] {
                let choices = engine.suggestions(contextBefore: prefix, primaryLanguage: language, checker: Unavailable(),
                    learnedWords: [], personalVocabulary: [], replacementRules: [], lexiconTerms: [],
                    bundledCorrection: vocabulary.correction(for:), bundledCompletions: vocabulary.completions(for:language:))
                #expect(choices.first?.replacement == prefix)
                #expect(choices.dropFirst().first?.replacement == expected, "Prefix \(prefix) in \(language)")
                #expect(choices.allSatisfy { !$0.willAutoReplace })
            }
            func replacement(_ word: String, learned: [String] = []) -> String? {
                engine.suggestions(contextBefore: word, primaryLanguage: language, checker: Unavailable(),
                    learnedWords: learned, personalVocabulary: [], replacementRules: [], lexiconTerms: [],
                    bundledCorrection: vocabulary.correction(for:))
                    .first(where: \.willAutoReplace)?.replacement
            }
            for (typed, expected) in [
                ("informacoes", "informações"), ("instituicao", "instituição"), ("explicacao", "explicação"),
                ("Porutgues", "Português"), ("mensgaem", "mensagem"), ("bceause", "because"),
                ("recieve", "receive"), ("freind", "friend"), ("tomorow", "tomorrow"),
                ("langauge", "language"), ("definately", "definitely"), ("writting", "writing"),
                ("screesnhot", "screenshot"), ("worklfow", "workflow"),
                ("agendmaento", "agendamento"), ("comprovnate", "comprovante"), ("bolteo", "boleto")
            ] {
                #expect(replacement(typed) == expected, "Offline \(typed)")
            }
            for literal in ["casa", "porque", "saúde", "sauce", "teclado", "writing", "ill", "uma faca",
                            "tEclado", "https://example.org/freind", "recieve2", "que ele saude", "Espero que a saude", "Ele quer que a saude"] {
                #expect(replacement(literal) == nil, "Literal \(literal)")
            }
            #expect(replacement("Minha saude") == "saúde")
            #expect(replacement("Cuide da saude") == "saúde")
            #expect(replacement("freind", learned: ["freind"]) == nil)
            engine.isAutocorrectEnabled = false
            #expect(replacement("informacoes") == nil)
            engine.isAutocorrectEnabled = true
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
        // A lift just below the bottom row is still inside the decoder's endpoint tolerance.
        try swipe("bom", overshoot: 34)
        // Repeated letters share a point, so the preferred dictionary breaks this tie.
        #expect(field.text == (priority == .ptBR ? "casa hello bom" : "casa hello boom"))
        try swipe("casa") { field.text = "changed" }
        #expect(field.text == "changed")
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
            for ch in typed { keyboard.keyPlane(plane, didPerform: .character(String(ch))) }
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

    @Test func delayedHostUpdatesPreserveUndoAndConsecutiveSpaces() throws {
        let keyboard = TypingController(nibName: nil, bundle: nil)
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
}
