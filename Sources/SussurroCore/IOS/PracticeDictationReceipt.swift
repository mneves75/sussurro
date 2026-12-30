import Foundation

/// Shared only while the practice field is focused. No text or document identifier crosses processes.
public enum PracticeDictationReceipt {
    private static let focusKey = "sussurro.practice.focus"
    private static let receiptKey = "sussurro.practice.delivery"

    public static var activeID: UUID? {
        activeID(in: KeyboardBridgeStore().sharedDefaults, now: Date())
    }

    public static var isActive: Bool { activeID != nil }

    public static func markDelivered() {
        markDelivered(in: KeyboardBridgeStore().sharedDefaults, now: Date())
    }

    static func markDelivered(in defaults: UserDefaults?, now: Date) {
        guard let id = activeID(in: defaults, now: now) else { return }
        defaults?.set(id.uuidString, forKey: receiptKey)
    }

    static func activeID(in defaults: UserDefaults?, now: Date) -> UUID? {
        guard let focus = defaults?.dictionary(forKey: focusKey),
              let value = focus["id"] as? String, let refreshed = focus["date"] as? Date,
              (0..<1.5).contains(now.timeIntervalSince(refreshed)) else { return nil }
        return UUID(uuidString: value)
    }

    public static func refresh(_ id: UUID, in defaults: UserDefaults?, now: Date = Date()) -> Bool {
        defaults?.set(["id": id.uuidString, "date": now], forKey: focusKey)
        guard defaults?.string(forKey: receiptKey) == id.uuidString else { return false }
        defaults?.removeObject(forKey: receiptKey)
        return true
    }

    public static func end(_ id: UUID, in defaults: UserDefaults?) {
        if defaults?.dictionary(forKey: focusKey)?["id"] as? String == id.uuidString {
            defaults?.removeObject(forKey: focusKey)
        }
        if defaults?.string(forKey: receiptKey) == id.uuidString {
            defaults?.removeObject(forKey: receiptKey)
        }
    }
}


/// A single practice screen owns the counters. No text or feedback is persisted.
public struct PracticeDictationReview: Sendable {
    public private(set) var kept = 0
    public private(set) var edited = 0
    public private(set) var total = 0
    public private(set) var awaitingReview = false
    public var unconfirmed: Int { total - kept - edited }

    public init() {}

    public mutating func received() {
        total += 1
        awaitingReview = true
    }

    public mutating func confirm(kept unchanged: Bool) {
        guard awaitingReview else { return }
        awaitingReview = false
        if unchanged { kept += 1 } else { edited += 1 }
    }
}
