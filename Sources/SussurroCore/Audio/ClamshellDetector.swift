#if os(macOS)
import Foundation
import IOKit

/// Queries MacBook lid state natively via IOKit (`IOPMrootDomain/AppleClamshellState`) in < 1 ms
/// without spawning external `ioreg` or `pmset` subprocesses.
public enum ClamshellDetector {
    public static func isClamshellClosed() -> Bool {
        guard let matching = IOServiceMatching("IOPMrootDomain") else { return false }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != IO_OBJECT_NULL else { return false }
        defer { IOObjectRelease(service) }

        guard let prop = IORegistryEntryCreateCFProperty(
            service,
            "AppleClamshellState" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return false
        }
        if let flag = prop as? Bool {
            return flag
        }
        if let num = prop as? NSNumber {
            return num.boolValue
        }
        return false
    }

    /// Selects `clamshellUID` when the lid is closed and that device is currently connected;
    /// otherwise keeps `pinnedUID` so AirPods stay in A2DP playback when the laptop is open.
    public static func resolveInputDeviceUID(
        pinnedUID: String?,
        clamshellUID: String?,
        isClamshellClosed: Bool,
        availableUIDs: Set<String>
    ) -> String? {
        if isClamshellClosed,
           let clamshellUID = clamshellUID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !clamshellUID.isEmpty,
           availableUIDs.contains(clamshellUID) {
            return clamshellUID
        }
        return pinnedUID
    }
}
#endif
