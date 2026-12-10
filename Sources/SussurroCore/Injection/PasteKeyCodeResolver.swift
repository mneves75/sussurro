#if os(macOS)
import Carbon.HIToolbox
import Foundation

/// Resolves the physical `CGKeyCode` that produces `'v'` under Command (`cmdKey`), supporting Dvorak, Dvorak-QWERTY ⌘, ABNT2, and non-Latin layouts.
public enum PasteKeyCodeResolver {
    public static let fallbackQWERTYKeyCode: CGKeyCode = CGKeyCode(kVK_ANSI_V) // 9
    private static let vCharUTF16: UniChar = 118 // 'v'

    @MainActor private static var cachedSourceID: String?
    @MainActor private static var cachedKeyCode: CGKeyCode?
    @MainActor private static var layoutObserver: NSObjectProtocol?

    @MainActor
    public static func currentKeyCode() -> CGKeyCode {
        ensureObserverInstalled()
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() else {
            return fallbackQWERTYKeyCode
        }
        let sourceID = inputSourceID(source)
        if let sourceID, sourceID == cachedSourceID, let cachedKeyCode {
            return cachedKeyCode
        }

        guard let rawPointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return fallbackQWERTYKeyCode
        }
        let layoutData = Unmanaged<CFData>.fromOpaque(rawPointer).takeUnretainedValue() as Data
        let resolved = resolvePasteKeyCode(layoutData: layoutData, keyboardType: UInt32(LMGetKbdType()))
        cachedSourceID = sourceID
        cachedKeyCode = resolved
        return resolved
    }

    @MainActor
    public static func invalidateCache() {
        cachedSourceID = nil
        cachedKeyCode = nil
    }

    /// Pure layout scanner over a binary `UCKeyboardLayout` buffer; deterministic and unit-testable without live TIS state.
    public static func resolvePasteKeyCode(layoutData: Data?, keyboardType: UInt32) -> CGKeyCode {
        guard let layoutData, layoutData.count >= MemoryLayout<UCKeyboardLayout>.size else {
            return fallbackQWERTYKeyCode
        }
        return layoutData.withUnsafeBytes { rawBuffer -> CGKeyCode in
            guard let base = rawBuffer.baseAddress else { return fallbackQWERTYKeyCode }
            let layout = base.assumingMemoryBound(to: UCKeyboardLayout.self)
            var chars = [UniChar](repeating: 0, count: 4)

            for keyCode in UInt16(0)..<UInt16(128) {
                var deadKeyState: UInt32 = 0
                var actualLength = 0
                let status = UCKeyTranslate(
                    layout,
                    keyCode,
                    UInt16(kUCKeyActionDisplay),
                    UInt32(cmdKey >> 8),
                    keyboardType,
                    OptionBits(kUCKeyTranslateNoDeadKeysMask),
                    &deadKeyState,
                    chars.count,
                    &actualLength,
                    &chars
                )
                if status == noErr, actualLength == 1, chars[0] == vCharUTF16 {
                    return CGKeyCode(keyCode)
                }
            }
            return fallbackQWERTYKeyCode
        }
    }

    @MainActor
    private static func ensureObserverInstalled() {
        guard layoutObserver == nil else { return }
        layoutObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                invalidateCache()
            }
        }
    }

    private static func inputSourceID(_ source: TISInputSource) -> String? {
        guard let ptr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
        return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
    }
}
#endif
