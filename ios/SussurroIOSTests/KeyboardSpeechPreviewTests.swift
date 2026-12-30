import CoreMedia
import SussurroCore
import Synchronization
import Testing
import UIKit

extension KeyboardControllerTests {
    @Test func previewReplacesOnlyOpenSpeechSegments() {
        var segments = KeyboardPreviewSegments()
        let first = CMTimeRange(start: .zero, duration: CMTime(value: 1, timescale: 1))
        let next = CMTimeRange(start: first.end, duration: first.duration)
        #expect(segments.receive("Bom", range: first, final: false)?.volatile == "Bom")
        #expect(segments.receive("Bom dia", range: first, final: true)?.confirmed == "Bom dia")
        #expect(segments.receive("Bom dia", range: first, final: true) == nil)
        #expect(segments.receive("Ana", range: next, final: false)?.fullText == "Bom dia Ana")
        #expect(segments.receive("Bom", range: first, final: false) == nil)
        #expect(segments.receive(" Alice", range: next, final: true) == .init(confirmed: "Bom dia Alice", volatile: ""))
    }

    @Test func previewDropsStaleAudioAndLateCallbacks() async throws {
        for changeDocument in [false, true] {
            var values = [String]()
            let eligible = Mutex(true)
            let released = Mutex(false)
            let preview = KeyboardSpeechPreview { _, stream, publish in
                for await slice in stream {
                    await publish(.init(confirmed: "", volatile: slice == [0.25, -0.25] ? "ok" : "wrong"))
                }
                await publish(.init(confirmed: "late", volatile: ""))
                released.withLock { $0 = true }
            }
            preview.start(jobID: "one", language: .en, isEligible: { eligible.withLock { $0 } }) {
                values.append($0?.fullText ?? "clear")
            }
            preview.append([1], jobID: "old")
            preview.append([0.25, -0.25], jobID: "one")
            let deadline = ContinuousClock.now + .seconds(2)
            while values.isEmpty, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(5))
            }
            try #require(values == ["ok"])
            if changeDocument {
                eligible.withLock { $0 = false }
                preview.append([0.5], jobID: "one")
            } else {
                preview.stop()
            }
            await preview.waitForRelease()
            let didRelease = released.withLock { $0 }
            #expect(didRelease)
            #expect(values == (changeDocument ? ["ok", "clear"] : ["ok"]))
        }
    }

    @Test func stalledAnalyzerCannotHoldTheFinalOrStartASecondPreview() async throws {
        let gate = Mutex<CheckedContinuation<Void, Never>?>(nil)
        let preview = KeyboardSpeechPreview { _, _, _ in
            await withCheckedContinuation { c in gate.withLock { $0 = c } }
        }
        preview.start(jobID: "test", language: .pt, isEligible: { true }, onUpdate: { _ in })
        let deadline = ContinuousClock.now + .seconds(1)
        while gate.withLock({ $0 == nil }), ContinuousClock.now < deadline { await Task.yield() }
        let release = try #require(gate.withLock { $0 })
        preview.stop()
        await preview.waitForRelease(timeout: .milliseconds(10))
        #expect(preview.isReleasing)
        preview.start(jobID: "next", language: .en, isEligible: { true }, onUpdate: { _ in })
        #expect(preview.isReleasing)
        release.resume()
        await preview.waitForRelease()
        #expect(!preview.isReleasing)
    }

    @Test func previewStopsOnBackpressureBeforeRecognitionStarts() async {
        var updates = 0
        let preview = KeyboardSpeechPreview { _, _, _ in Issue.record("Stalled consumer should be cancelled") }
        preview.start(jobID: "one", language: .pt, isEligible: { true }) { _ in updates += 1 }
        for _ in 0..<13 { preview.append([0.2], jobID: "one") }
        await preview.waitForRelease()
        #expect(updates == 1)
    }

    @Test func recordingPreviewKeepsTargetsAndFollowsAppearance() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let host = UIViewController()
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        for width: CGFloat in [320, 440, 852] {
            let canvas = UIView(frame: CGRect(x: 0, y: 0, width: width, height: width > 500 ? 168 : 258))
            let strip = SussurroStripView(frame: CGRect(x: 0, y: 0, width: width, height: 44))
            let preview = KeyboardPreviewView(frame: CGRect(x: 0, y: 44, width: width, height: canvas.bounds.height - 44))
            host.view.addSubview(canvas)
            defer { canvas.removeFromSuperview() }
            canvas.addSubview(strip)
            canvas.addSubview(preview)
            let target = strip.voiceLayout.action
            let keyArea = preview.frame
            let meter = try #require(strip.subviews.flatMap(\.subviews).compactMap { $0 as? RecordingMeterView }.first)
            for (index, style) in [UIUserInterfaceStyle.light, .dark, .light].enumerated() {
                let portuguese = index != 1
                let language: AppUILanguage = portuguese ? .ptBR : .enUS
                let traits = UITraitCollection(userInterfaceStyle: style)
                let palette = SussurroKeyboardPalette.make(theme: index == 2 ? .navy : .automatic, traitCollection: traits)
                canvas.backgroundColor = style == .dark ? .black : .systemGray5
                let category: UIContentSizeCategory = index == 0 ? .large : .accessibilityExtraExtraExtraLarge
                canvas.traitOverrides.preferredContentSizeCategory = category
                canvas.traitOverrides.userInterfaceStyle = style
                canvas.updateTraitsIfNeeded()
                preview.updateTraitsIfNeeded()
                #expect(preview.traitCollection.preferredContentSizeCategory == category)
                strip.apply(palette: palette)
                preview.apply(palette: palette)
                for status: KeyboardVoiceStatus in [.ready, .warm, .needsAccess, .degraded, .starting, .recording, .transcribing, .ready] {
                    strip.setVoiceKey(status: status, language: portuguese ? .pt : .en, uiLanguage: language)
                    canvas.layoutIfNeeded()
                    #expect(strip.voiceLayout.action == target)
                    #expect(!strip.voiceLayout.cancel.intersects(target))
                    #expect(preview.frame == keyArea)
                    switch status {
                    case .starting:
                        strip.setLevel(1)
                        #expect(meter.levels.allSatisfy { $0 == 0 })
                    case .recording:
                        let labels = strip.subviews.flatMap(\.subviews).compactMap { $0 as? UILabel }
                        #expect(labels.contains { $0.text == "0:00" && !$0.isHidden })
                        let start = ContinuousClock.now
                        let levels: [CGFloat] = [0, 0.1, 0.3, 0.9, 0.6, 0.2]
                        for i in 0..<36 {
                            meter.push(levels[i % levels.count], at: start + .milliseconds(i * 70))
                        }
                        #expect(meter.levels.contains { $0 > 0.8 })
                        let prefix = portuguese ? "Vamos nos encontrar amanhã. " : "Let's meet tomorrow. "
                        let text = index == 0
                            ? LivePreviewTranscript(confirmed: "Uma vez o Flamengo", volatile: "sempre Flamengo")
                            : LivePreviewTranscript(confirmed: String(repeating: prefix, count: 5),
                                                    volatile: portuguese ? "Bom dia" : "Good morning")
                        preview.display(text)
                        canvas.layoutIfNeeded()
                        #expect(preview.accessibilityLabel == text.fullText)
                        #expect(canvas.hitTest(CGPoint(x: width / 2, y: 100), with: nil) === preview)
                        let image = UIGraphicsImageRenderer(size: canvas.bounds.size).image { context in
                            canvas.layer.render(in: context.cgContext)
                        }
                        Attachment.record(try #require(image.pngData()), named: "voice-preview-\(Int(width))-\(index).png")
                    case .transcribing:
                        #expect(!preview.isHidden)
                    default:
                        preview.display(nil)
                        #expect(preview.isHidden && preview.accessibilityLabel == nil)
                    }
                }
            }
        }
    }
}
