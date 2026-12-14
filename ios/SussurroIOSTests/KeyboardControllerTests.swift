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
private final class TypingController: KeyboardViewController {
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
