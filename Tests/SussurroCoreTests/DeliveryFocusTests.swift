#if os(macOS)
import AppKit
import ApplicationServices
import Testing
@testable import SussurroCore

@MainActor
struct DeliveryFocusTests {
    @MainActor
    private final class FocusProbe {
        var current: DeliveryFocus?
        init(_ initial: DeliveryFocus) { current = initial }
    }

    // Opaque AX references serve only as equality tokens. No attributes are read.
    private func target(field: pid_t = 1, window: pid_t = 2, secure: Bool = false) -> DeliveryFocus {
        DeliveryFocus(
            pid: 55, field: AXUIElementCreateApplication(field),
            window: AXUIElementCreateApplication(window), secure: secure
        )
    }

    @Test func movedBeforeDeliveryOnlyCopies() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let original = target()
        let other = target(field: 3)
        let outcome = TextInjector.inject(
            "dictation", autoPaste: true, restoreDelayMs: 40, expectedAppPID: 55,
            expectedFocus: original, pasteboard: board,
            isAccessibilityTrusted: { true }, isSecureInputActive: { false },
            frontmostPIDProvider: { 55 }, focusProvider: { _ in other },
            assessTarget: { _ in .editable(role: "AXTextField") },
            directInserter: { _, _ in
                Issue.record("Wrote into another field")
                return .failed(reason: "unexpected")
            },
            postPasteEvent: { _ in Issue.record("Pasted into another field"); return false }
        )
        #expect(outcome == .copiedFocusChanged)
        #expect(board.string(forType: .string) == "dictation")
    }

    @Test func movedAfterDirectInsertionSuppressesSubmitAndConfirmation() {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let original = target()
        let other = target(field: 3)
        let probe = FocusProbe(original)
        var verdict: PasteVerificationVerdict?
        let outcome = TextInjector.inject(
            "dictation", autoPaste: true, restoreDelayMs: 40, expectedAppPID: 55,
            expectedFocus: original, autoSubmitKey: .returnKey, pasteboard: board,
            onVerification: { verdict = $0 },
            isAccessibilityTrusted: { true }, isSecureInputActive: { false },
            frontmostPIDProvider: { 55 }, focusProvider: { _ in probe.current },
            assessTarget: { _ in .editable(role: "AXTextField") },
            directInserter: { _, _ in
                probe.current = other
                return .inserted(verificationMethod: "ax_character_count")
            },
            postPasteEvent: { _ in Issue.record("Double paste"); return false },
            postSubmitEvent: { _ in Issue.record("Submitted into another field"); return false }
        )
        #expect(outcome == .insertedDirectly)
        #expect(verdict == .unknown(reason: "focus_changed"))
    }

    enum Change: CaseIterable { case none, field, window, disappeared, secure, clipboard }

    @Test(arguments: Change.allCases)
    func onlyUnchangedDeliverySubmitsAfterReceipt(_ change: Change) async {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("old", forType: .string)
        let original = target()
        let probe = FocusProbe(original)
        var submitted = false
        var finished = false
        let outcome = TextInjector.inject(
            "dictation", autoPaste: true, restoreDelayMs: 40, expectedAppPID: 55,
            expectedFocus: original, directAXInsertion: false, autoSubmitKey: .returnKey, pasteboard: board,
            isAccessibilityTrusted: { true }, isSecureInputActive: { false },
            frontmostPIDProvider: { 55 }, focusProvider: { _ in probe.current },
            assessTarget: { _ in .editable(role: "AXTextField") },
            directInserter: { _, _ in .failed(reason: "unused") },
            postPasteEvent: { _ in true }, postSubmitEvent: { _ in submitted = true; return true },
            postReadGraceOverrideMs: 20, onRestoreCompleted: { finished = true }
        )
        #expect(outcome == .pasted)
        #expect(board.string(forType: .string) == "dictation")
        switch change {
        case .none: probe.current = target()
        case .field: probe.current = target(field: 3)
        case .window: probe.current = target(window: 4)
        case .disappeared: probe.current = nil
        case .secure: probe.current = target(secure: true)
        case .clipboard:
            board.clearContents()
            board.setString("replacement", forType: .string)
        }
        let deadline = ContinuousClock.now + .seconds(2)
        while !finished && ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(finished)
        #expect(submitted == (change == .none))
        #expect(board.string(forType: .string) == (change == .clipboard ? "replacement" : "old"))
    }

    @Test(arguments: [false, true])
    func observationEndsBeforeReadingAnotherField(_ moved: Bool) async {
        let original = target()
        let other = target(field: 3)
        let text = "Eu uso coerimetal no Mac."
        var probes = 0
        var reads = 0
        var suggestion: DictionaryCorrectionSuggestion?
        let monitor = PostPasteCorrectionMonitor(
            currentFocus: { _ in
                probes += 1
                return moved && probes > 1 ? other : original
            },
            read: { _ in
                reads += 1
                let value = reads == 1 ? text : "Eu uso cohere-metal no Mac."
                return (value, NSRange(location: value.utf16.count, length: 0))
            },
            checkpoints: [.zero]
        )
        monitor.beginWatching(
            focus: original, pastedText: text, existingRulesProvider: { [] },
            onSuggestion: { suggestion = $0 }
        )
        let deadline = ContinuousClock.now + .seconds(2)
        while probes < 2 && ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        monitor.cancel()
        #expect(probes >= 2)
        #expect(reads == (moved ? 1 : 2))
        #expect(suggestion?.corrected == (moved ? nil : "cohere-metal"))
    }
}
#endif
