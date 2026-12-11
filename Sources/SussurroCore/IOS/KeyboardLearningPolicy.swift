import Foundation

/// Platform-neutral keyboard type of the host text field (mirrors the `UIKeyboardType` cases that matter for privacy).
public enum KeyboardFieldKeyboardKind: Sendable, Equatable {
    case standard
    case emailAddress
    case url
    case webSearch
    case numberPad
    case phonePad
    case decimalPad
    case asciiCapableNumberPad
}

/// Privacy boundary for passive learning: the keyboard may add unknown typed words to the learned
/// dictionary only in ordinary prose fields. Credentials, e-mail addresses, URLs, numeric and payment
/// fields must never feed the learned-words store (that would turn the dictionary into a keylogger).
///
/// Fail-closed on `textContentType`: prose fields normally declare none, while every sensitive field
/// (UIKit raw values such as `"new-password"`, `"one-time-code"`, `"email"`, `"cc-number"`, `"tel"`)
/// declares one. Any declared type therefore disables learning, including types added in future iOS
/// releases, instead of relying on a hand-maintained denylist of raw strings.
public enum KeyboardLearningPolicy {
    public static func shouldLearnTypedWords(
        autocorrectEnabled: Bool,
        isSecureTextEntry: Bool,
        textContentType: String?,
        keyboardKind: KeyboardFieldKeyboardKind,
        spellCheckingDisabled: Bool
    ) -> Bool {
        guard autocorrectEnabled, !isSecureTextEntry, !spellCheckingDisabled else { return false }
        guard keyboardKind == .standard else { return false }
        if let type = textContentType, !type.isEmpty { return false }
        return true
    }
}
