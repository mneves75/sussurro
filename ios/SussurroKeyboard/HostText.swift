import SussurroCore
import UIKit

/// The text around the cursor.
struct TypingContext {
    let before: String?
    let target: KeyboardDocumentSnapshot
    /// False while the host still shows an older text, or if it has refused the last edit.
    let isConfirmed: Bool

    @MainActor init(_ proxy: any UITextDocumentProxy) {
        before = proxy.documentContextBeforeInput
        target = KeyboardDocumentSnapshot(
            documentID: KeyboardDocumentProxySafety.documentIdentifier(of: proxy),
            beforeInput: before, selectedText: proxy.selectedText, afterInput: proxy.documentContextAfterInput
        )
        isConfirmed = true
    }

    /// What `text` leaves in place of the selection or of the last `count` characters.
    init(_ context: TypingContext, replacing count: Int, with text: String) {
        let kept = (context.before ?? "").dropLast(context.target.selectedText.isEmpty ? count : 0)
        before = kept + text
        target = KeyboardDocumentSnapshot(documentID: context.target.documentID, beforeInput: before,
                                          selectedText: nil, afterInput: context.target.afterInputHead)
        isConfirmed = false
    }
}

/// Edits the text of the host and remembers the result. iOS 27.3 shows every edit at once, but does not promise it. Nothing may
/// be deleted by looking at an older text, because the word before the cursor is already another.
@MainActor
final class HostText: NSObject, UIKeyInput {
    private let proxy: @MainActor () -> any UITextDocumentProxy
    #if SUSSURRO_DIAGNOSTICS
    private let timings: KeyboardTimings?
    #endif
    /// The text after the last edit, as far as the keyboard knows.
    private(set) var written: TypingContext?
    /// What the host may show until then, oldest first.
    private var older: [KeyboardDocumentSnapshot] = []
    var hasText: Bool { proxy().hasText }

    init(timings: KeyboardTimings? = nil, _ proxy: @escaping @MainActor () -> any UITextDocumentProxy) {
        self.proxy = proxy
        #if SUSSURRO_DIAGNOSTICS
        self.timings = timings
        #endif
    }

    func read() -> TypingContext {
        let shown = TypingContext(proxy())
        if let written, let index = older.firstIndex(of: shown.target) {
            // It shows the edits in order, so the texts before this one are over. A letter and a Backspace lead back to an older
            // text, so that one proves nothing even if it is the last one too.
            older.removeFirst(index)
            return written
        }
        // The host is up to date, or something else has changed the text.
        #if SUSSURRO_DIAGNOSTICS
        if let written, !written.isConfirmed, written.target == shown.target {
            timings?.confirmKey()
        }
        #endif
        older = []
        written = shown
        return shown
    }

    func forget() {
        older = []
        written = nil
    }

    func insertText(_ text: String) {
        // A quick host shows the last deletion by now. Otherwise “mensage” would look old when it replaces “mensagem”.
        if !older.isEmpty { _ = read() }
        expect(replacing: 0, with: text)
        proxy().insertText(text)
    }

    func deleteBackward() {
        expect(replacing: 1, with: "")
        proxy().deleteBackward()
    }

    /// Comes before the edit, because UIKit may report the new text at once.
    private func expect(replacing count: Int, with text: String) {
        guard let last = written else { return }
        let next = TypingContext(last, replacing: count, with: text)
        guard next.target != last.target else { return }
        #if SUSSURRO_DIAGNOSTICS
        timings?.mark(.editRequested, since: .lift)
        #endif
        older.append(last.target)
        // Some apps always return the same text. That one stays first.
        if older.count > 64 { older.remove(at: 1) }
        written = next
    }
}
