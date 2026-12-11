import UIKit

/// Opens a URL from the keyboard extension (approach adapted from Hex `ContainingAppOpener`,
/// MIT, Copyright (c) 2026 Christopher Langton).
///
/// `extensionContext.open` is a no-op in keyboard extensions. The extension process still has a
/// `UIApplication` at the end of its responder chain, and its `open(_:options:completionHandler:)`
/// works, but it is unavailable to extensions at compile time, so it is called through the
/// Objective-C runtime.
@MainActor
enum ContainingAppOpener {
    private typealias OpenFunction = @convention(c) (
        AnyObject, Selector, NSURL, NSDictionary, AnyObject?
    ) -> Void

    @discardableResult
    static func open(_ url: URL, from responder: UIResponder) -> Bool {
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        guard let application = application(from: responder),
              application.responds(to: selector) else {
            return false
        }
        let implementation = application.method(for: selector)
        let open = unsafeBitCast(implementation, to: OpenFunction.self)
        open(application, selector, url as NSURL, NSDictionary(), nil)
        return true
    }

    private static func application(from responder: UIResponder) -> UIResponder? {
        var current: UIResponder? = responder
        while let candidate = current {
            if candidate.isKind(of: UIApplication.self) {
                return candidate
            }
            current = candidate.next
        }
        return (UIApplication.self as AnyObject).value(forKey: "sharedApplication") as? UIResponder
    }
}
