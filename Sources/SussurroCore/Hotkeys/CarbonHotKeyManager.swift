import Carbon
import Foundation

@MainActor
public final class CarbonHotKeyManager {
    private final class CleanupBox: @unchecked Sendable {
        var hotKeyRef: EventHotKeyRef?
        var handlerRef: EventHandlerRef?

        deinit {
            if let hotKeyRef {
                UnregisterEventHotKey(hotKeyRef)
            }
            if let handlerRef {
                RemoveEventHandler(handlerRef)
            }
        }
    }

    private let box = CleanupBox()
    private var onTrigger: (() -> Void)?

    private static let signature: OSType = 0x53555352 // 'SUSR'
    private static let hotKeyID: UInt32 = 1

    public init() {}

    @discardableResult
    public func register(keyCode: UInt32, modifiers: UInt32, onTrigger: @escaping () -> Void) -> Bool {
        unregister()
        self.onTrigger = onTrigger

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        var installedHandler: EventHandlerRef?
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData -> OSStatus in
                guard let userData else { return noErr }
                MainActor.assumeIsolated {
                    let manager = Unmanaged<CarbonHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                    manager.onTrigger?()
                }
                return noErr
            },
            1,
            &eventSpec,
            selfPtr,
            &installedHandler
        )
        guard installStatus == noErr else {
            self.onTrigger = nil
            return false
        }
        box.handlerRef = installedHandler

        let hkID = EventHotKeyID(signature: Self.signature, id: Self.hotKeyID)
        var ref: EventHotKeyRef?
        let regStatus = RegisterEventHotKey(
            keyCode,
            modifiers,
            hkID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        guard regStatus == noErr, let ref else {
            unregister()
            return false
        }
        box.hotKeyRef = ref
        return true
    }

    public func unregister() {
        if let hotKeyRef = box.hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            box.hotKeyRef = nil
        }
        if let handlerRef = box.handlerRef {
            RemoveEventHandler(handlerRef)
            box.handlerRef = nil
        }
        onTrigger = nil
    }
}
