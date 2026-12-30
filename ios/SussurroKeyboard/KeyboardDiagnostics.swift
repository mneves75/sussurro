import CoreGraphics
import Foundation
import os
import SussurroCore
import UIKit

/// Plan 004 Phase 0 evidence. Every call compiles to a no-op unless `xcodebuild` passes
/// `SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) SUSSURRO_DIAGNOSTICS'`, so App Store and
/// TestFlight builds never log. Diagnostic builds log reason codes in any field. Coordinates and
/// typed text are logged only while the host app's practice field holds `practiceKey`. Lines also go
/// to `Library/Caches/susdiag.log` in the app group, which stays on the phone until
/// `devicectl device copy from --domain-type appGroupDataContainer` pulls it.
@MainActor
enum KeyboardDiagnostics {
    static let practiceKey = "diag.practiceUntil"
    static let suiteName = CohereCoreMLModelStore.appGroupIdentifier

#if SUSSURRO_DIAGNOSTICS
    static let enabled = true
    private static let log = Logger(subsystem: "dev.mneves.sussurro.diag", category: "keyboard")
    private static let defaults = UserDefaults(suiteName: suiteName)
    /// A forgotten diagnostic install stops logging on 2027-01-31 03:00 UTC.
    private static let expiry = Date(timeIntervalSince1970: 1_801_364_400)
    private static var sequence = 0
    private static var counts: [String: Int] = [:]
    private static var probedSpelling = false
    private(set) static var stroke = 0
    private static let pid = ProcessInfo.processInfo.processIdentifier
    /// Several keyboard processes can share the file, so every write seeks to the current end.
    private static let file: FileHandle? = {
        guard let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: suiteName) else { return nil }
        let url = base.appending(path: "Library/Caches/susdiag.log")
        if !FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
            FileManager.default.createFile(atPath: url.path(percentEncoded: false), contents: nil)
        }
        return try? FileHandle(forWritingTo: url)
    }()

    static func event(_ name: String, _ detail: @autoclosure () -> String = "") {
        guard Date() < expiry else { return }
        sequence += 1
        counts[name, default: 0] += 1
        let text = detail()
        log.notice("SUSDIAG \(sequence, privacy: .public) \(name, privacy: .public) s=\(stroke, privacy: .public) \(text, privacy: .public)")
        let line = String(format: "%.3f", Date().timeIntervalSince1970) + " SUSDIAG p=\(pid) \(sequence) \(name) s=\(stroke) \(text)\n"
        guard let file, let end = try? file.seekToEnd(), end < 16_000_000, let data = line.data(using: .utf8) else { return }
        try? file.write(contentsOf: data)
    }

    static func beginStroke() -> Int {
        stroke += 1
        return stroke
    }

    static var practiceActive: Bool {
        guard Date() < expiry else { return false }
        let until = defaults?.double(forKey: practiceKey) ?? 0
        return Date().timeIntervalSince1970 < until
    }

    /// Unified logging truncates long messages, so large payloads go out in numbered parts.
    static func chunked(_ name: String, _ payload: @autoclosure () -> String) {
        let text = payload()
        let size = 700
        let total = max(1, (text.count + size - 1) / size)
        var start = text.startIndex
        var part = 0
        repeat {
            let end = text.index(start, offsetBy: size, limitedBy: text.endIndex) ?? text.endIndex
            part += 1
            event(name, "part=\(part)/\(total) \(text[start..<end])")
            start = end
        } while start < text.endIndex
    }

    static func summary() {
        guard !counts.isEmpty else { return }
        event("session.summary", counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))
        counts.removeAll()
    }

    /// Fixed synthetic words only. Answers whether this device has the pt_BR and en_US dictionaries
    /// and whether `guesses` already returns the accented or expanded form first.
    static func probeSpelling() {
        guard !probedSpelling else { return }
        probedSpelling = true
        let available = UITextChecker.availableLanguages
        let relevant = available.filter { $0.hasPrefix("pt") || $0.hasPrefix("en") }.sorted()
        event("spell.languages", "count=\(available.count) relevant=\(relevant.joined(separator: ","))")
        let box = SharedUITextCheckerBox.shared
        for locale in ["pt_BR", "en_US"] {
            event("spell.health", "\(locale) nonsenseValid=\(box.isWordValid(KeyboardAutocorrectEngine.healthProbeWord, language: locale))")
        }
        func top(_ word: String, _ locale: String) -> String {
            "\(word)>" + box.guesses(forWord: word, language: locale).prefix(3).joined(separator: "|")
        }
        event("spell.probe", "pt_BR você=\(box.isWordValid("você", language: "pt_BR")) faca=\(box.isWordValid("faca", language: "pt_BR")) "
            + [top("familia", "pt_BR"), top("voce", "pt_BR"), top("nao", "pt_BR"), top("acao", "pt_BR")].joined(separator: " "))
        event("spell.probe", "en_US " + [top("teh", "en_US"), top("dont", "en_US"), top("im", "en_US")].joined(separator: " "))
    }
#else
    static let enabled = false
    @inline(__always) static func event(_ name: String, _ detail: @autoclosure () -> String = "") {}
    @inline(__always) static func beginStroke() -> Int { 0 }
    static var stroke: Int { 0 }
    static var practiceActive: Bool { false }
    @inline(__always) static func chunked(_ name: String, _ payload: @autoclosure () -> String) {}
    @inline(__always) static func summary() {}
    @inline(__always) static func probeSpelling() {}
#endif

    static func points(_ points: [CGPoint]) -> String {
        points.map { String(format: "%.1f,%.1f", $0.x, $0.y) }.joined(separator: " ")
    }

    static func number(_ value: CGFloat) -> String { String(format: "%.2f", value) }

    /// Which snapshot fields differ, as booleans and lengths. Never the text itself.
    static func difference(_ a: KeyboardDocumentSnapshot, _ b: KeyboardDocumentSnapshot) -> String {
        "doc=\(a.documentID == b.documentID) docNil=\(a.documentID == nil)/\(b.documentID == nil)"
            + " before=\(a.beforeInputTail == b.beforeInputTail) lenBefore=\(a.beforeInputTail.count)/\(b.beforeInputTail.count)"
            + " sel=\(a.selectedText.count)/\(b.selectedText.count)"
            + " after=\(a.afterInputHead == b.afterInputHead) lenAfter=\(a.afterInputHead.count)/\(b.afterInputHead.count)"
    }
}

/// Per-touch evidence carried by the key plane. Only diagnostic builds fill it.
struct KeyboardStrokeProbe {
    var id = 0
    var began: TimeInterval = 0
    var moves = 0
    var coalesced = 0
    var maxDistance: CGFloat = 0
    /// Why a letter touch could not become a swipe, captured when it began.
    var unarmed: String?
    /// Practice field only: every coalesced sample, for offline replay.
    var capture = false
    var raw: [CGPoint] = []
}

/// Durations are collected only in instrumented builds. No field content, identifiers or input samples.
@MainActor
final class KeyboardTimings {
    enum Origin { case launch, touch, lift, movement, edit, speech, stop }
    enum Event {
        case frame, acceptedKey, vocabulary, feedback, lifted, editRequested, hostConfirmed
        case useful, settled, keyWork, swipeRanked, firstPCM, firstWord, finalText
        case persisted, offered, requested, observed, refused, unknown
    }
    enum Phase { case launch, lists, typing, emoji, capture, preview, recognition, dismissed }

    #if SUSSURRO_DIAGNOSTICS
    private var origins: [Origin: ContinuousClock.Instant] = [:]
    private var seen: [Origin: Set<Event>] = [:]
    private(set) var durations: [Event: [Duration]] = [:]
    private(set) var memory: [Phase: (peak: UInt64, minimumAvailable: UInt64)] = [:]

    func confirmKey() {
        guard seen[.lift]?.contains(.editRequested) == true else { return }
        mark(.hostConfirmed, since: .lift)
        mark(.acceptedKey, since: .launch)
    }
    #endif

    func begin(_ origin: Origin) {
        #if SUSSURRO_DIAGNOSTICS
        origins[origin] = .now
        seen[origin] = []
        #endif
    }

    func mark(_ event: Event, since origin: Origin) {
        #if SUSSURRO_DIAGNOSTICS
        guard let start = origins[origin], seen[origin, default: []].insert(event).inserted else { return }
        if durations[event, default: []].count >= 2048 { durations[event]?.removeFirst(1024) }
        durations[event, default: []].append(start.duration(to: .now))
        #endif
    }

    func sample(_ phase: Phase) {
        #if SUSSURRO_DIAGNOSTICS
        let current = MachMemoryTelemetry.sample()
        memory[phase] = (max(memory[phase]?.peak ?? 0, current.physFootprintBytes),
                         min(memory[phase]?.minimumAvailable ?? .max, current.availableBytes))
        #endif
    }
}
