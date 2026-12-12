#if os(macOS)
import Carbon
import Foundation

@MainActor
public final class CarbonHotKeyManager {
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var onTrigger: (() -> Void)?

    private static let signature: OSType = 0x53555352 // 'SUSR'
    private let hotKeyID: UInt32

    public init(id: UInt32 = 1) { hotKeyID = id }

    isolated deinit {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
        }
    }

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
            { _, event, userData -> OSStatus in
                guard let event, let userData else { return OSStatus(eventNotHandledErr) }
                var key = EventHotKeyID()
                guard GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                        EventParamType(typeEventHotKeyID), nil,
                                        MemoryLayout<EventHotKeyID>.size, nil, &key) == noErr else {
                    return OSStatus(eventNotHandledErr)
                }
                return MainActor.assumeIsolated {
                    let manager = Unmanaged<CarbonHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                    guard key.signature == CarbonHotKeyManager.signature, key.id == manager.hotKeyID else {
                        return OSStatus(eventNotHandledErr)
                    }
                    manager.onTrigger?()
                    return noErr
                }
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
        handlerRef = installedHandler

        let hkID = EventHotKeyID(signature: Self.signature, id: hotKeyID)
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
        hotKeyRef = ref
        return true
    }

    public func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
        onTrigger = nil
    }
}
#endif
