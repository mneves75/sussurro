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
public enum KeyboardLearningPolicy {
    private static let sensitiveContentTypes: Set<String> = [
        "username", "password", "newpassword", "onetimecode", "emailaddress", "url",
        "telephonenumber", "postalcode", "fullstreetaddress", "streetaddressline1", "streetaddressline2",
        "addresscity", "addressstate", "addresscityandstate", "sublocality", "countryname", "location",
        "cellulareid", "cellularimei", "shipmenttrackingnumber", "flightnumber", "datetime",
        "nickname"
    ]

    public static func shouldLearnTypedWords(
        autocorrectEnabled: Bool,
        isSecureTextEntry: Bool,
        textContentType: String?,
        keyboardKind: KeyboardFieldKeyboardKind,
        spellCheckingDisabled: Bool
    ) -> Bool {
        guard autocorrectEnabled, !isSecureTextEntry, !spellCheckingDisabled else { return false }
        switch keyboardKind {
        case .standard:
            break
        case .emailAddress, .url, .webSearch, .numberPad, .phonePad, .decimalPad, .asciiCapableNumberPad:
            return false
        }
        if let type = textContentType?.lowercased(), !type.isEmpty {
            if sensitiveContentTypes.contains(type) { return false }
            if type.hasPrefix("creditcard") || type.hasPrefix("birthdate") || type.hasPrefix("bank") {
                return false
            }
        }
        return true
    }
}
