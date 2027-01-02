import AVFoundation
import Foundation
import Speech

public enum AppleSpeechError: Error, LocalizedError, Sendable {
    case localeUnsupported(String)
    case modelNotInstalled
    case emptyAudio
    case converterFailed

    public var errorDescription: String? {
        switch self {
        case let .localeUnsupported(id):
            String(localized: "Apple Speech does not support locale '\(id)' on this device.")
        case .modelNotInstalled:
            String(localized: "On-device speech recognition is unavailable for this language. Open Sussurro to recover the recording.")
        case .emptyAudio:
            String(localized: "No audible samples to transcribe with Apple Speech.")
        case .converterFailed:
            String(localized: "Could not prepare audio buffer for SpeechAnalyzer.")
        }
    }
}

/// On-device `SpeechAnalyzer` actor (`SpeechTranscriber` primary, `DictationTranscriber` fallback)
/// for iOS 26+ and macOS 26+. Requires zero extra RAM budget inside keyboard extensions.
public actor AppleSpeechActor: TranscriptionEngine {
    public enum ModuleKind: String, Sendable {
        case speechTranscriber
        case dictationTranscriber
    }

    private let installedOnly: Bool
    private let hints: [String]

    public init(installedOnly: Bool = false, approvedHints: [String] = []) {
        self.installedOnly = installedOnly
        hints = Array(approvedHints.lazy.filter { !$0.isEmpty && $0.utf8.count <= 128 }.prefix(64))
    }

    public func status() async -> EngineStatus {
        .ready(quantization: .int8, encoder: .neuralEngine)
    }

    public func warmUp(quantization: QuantizationMode, encoder: EncoderPreference) async throws {}
    public func keepWarm() async {}
    public func unload() async {}

    public static func localeIdentifier(for language: SupportedLanguage) -> String {
        switch language {
        case .pt: "pt-BR"
        case .en: "en-US"
        case .auto: Locale.current.identifier
        case .es: "es-ES"
        case .fr: "fr-FR"
        case .de: "de-DE"
        case .it: "it-IT"
        case .nl: "nl-NL"
        case .pl: "pl-PL"
        case .el: "el-GR"
        case .ar: "ar-SA"
        case .ja: "ja-JP"
        case .ko: "ko-KR"
        case .vi: "vi-VN"
        case .zh: "zh-CN"
        }
    }

    public func resolveModule(for language: SupportedLanguage) async throws -> (module: any SpeechModule, kind: ModuleKind, locale: Locale) {
        let requested = Locale(identifier: Self.localeIdentifier(for: language))
        if SpeechTranscriber.isAvailable,
           let stLocale = await SpeechTranscriber.supportedLocale(equivalentTo: requested) {
            let module = SpeechTranscriber(locale: stLocale, preset: .timeIndexedTranscriptionWithAlternatives)
            if try await prepare(module) { return (module, .speechTranscriber, stLocale) }
        }
        if let dtLocale = await DictationTranscriber.supportedLocale(equivalentTo: requested) {
            let module = DictationTranscriber(locale: dtLocale, preset: .longDictation)
            if try await prepare(module) { return (module, .dictationTranscriber, dtLocale) }
        }
        if installedOnly { throw AppleSpeechError.modelNotInstalled }
        throw AppleSpeechError.localeUnsupported(requested.identifier)
    }

    private func prepare(_ module: any SpeechModule) async throws -> Bool {
        let status = await AssetInventory.status(forModules: [module])
        if status == .installed { return true }
        guard !installedOnly, status == .supported || status == .downloading else { return false }
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            try await request.downloadAndInstall()
        }
        return await AssetInventory.status(forModules: [module]) == .installed
    }

    public func transcribe(
        samples: [Float],
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        quantization: QuantizationMode,
        encoder: EncoderPreference
    ) async throws -> TranscriptionResult {
        guard !samples.isEmpty else { throw AppleSpeechError.emptyAudio }
        let started = ContinuousClock.now
        let resolved = try await resolveModule(for: language)
        let audioSeconds = Double(samples.count) / 16_000.0

        guard let sourceFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: 16_000,
            channels: 1,
            interleaved: false
        ) else {
            throw AppleSpeechError.converterFailed
        }
        let targetFormat = await SpeechAnalyzer.bestAvailableAudioFormat(
            compatibleWith: [resolved.module],
            considering: sourceFormat
        ) ?? sourceFormat

        let context = AnalysisContext()
        if !hints.isEmpty { context.contextualStrings[.general] = hints }
        let analyzer = SpeechAnalyzer(modules: [resolved.module])
        if !hints.isEmpty { try await analyzer.setContext(context) }

        let inputs = SampleChunkSequence(
            samples: samples,
            sourceFormat: sourceFormat,
            targetFormat: targetFormat
        )
        let collector = Task { try await Self.collectFinalResults(from: resolved) }
        do {
            _ = try await analyzer.analyzeSequence(inputs)
            try await analyzer.finalizeAndFinishThroughEndOfInput()
            let textParts = try await collector.value
            return Self.makeResult(textParts: textParts, audioSeconds: audioSeconds, started: started)
        } catch {
            collector.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
    }

    /// Pull-based chunked `AnalyzerInput` stream so in-memory PCM feeds `SpeechAnalyzer` with O(1) memory,
    /// natural backpressure, and zero risk of dropping chunks on long dictations.
    private struct SampleChunkSequence: AsyncSequence, Sendable {
        typealias Element = AnalyzerInput

        let samples: [Float]
        let sourceFormat: AVAudioFormat
        let targetFormat: AVAudioFormat
        let chunkFrames: Int = 16_000

        struct AsyncIterator: AsyncIteratorProtocol {
            let samples: [Float]
            let sourceFormat: AVAudioFormat
            let targetFormat: AVAudioFormat
            let chunkFrames: Int
            var offset: Int = 0
            var converter: AVAudioConverter?
            var converterInitialized: Bool = false

            mutating func next() async throws -> AnalyzerInput? {
                if !converterInitialized {
                    converterInitialized = true
                    if targetFormat != sourceFormat {
                        guard let conv = AVAudioConverter(from: sourceFormat, to: targetFormat) else {
                            throw AppleSpeechError.converterFailed
                        }
                        converter = conv
                    }
                }
                let ratio = targetFormat.sampleRate / sourceFormat.sampleRate
                while offset < samples.count {
                    try Task.checkCancellation()
                    let count = Swift.min(chunkFrames, samples.count - offset)
                    let frameCount = AVAudioFrameCount(count)
                    guard let srcBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: frameCount),
                          let srcCh = srcBuffer.floatChannelData?[0] else {
                        throw AppleSpeechError.converterFailed
                    }
                    srcBuffer.frameLength = frameCount
                    samples.withUnsafeBufferPointer { buf in
                        if let base = buf.baseAddress {
                            srcCh.update(from: base.advanced(by: offset), count: count)
                        }
                    }
                    offset += count

                    let outBuffer: AVAudioPCMBuffer
                    if let converter {
                        let cap = AVAudioFrameCount(ceil(Double(count) * ratio)) + 512
                        guard let converted = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: cap) else {
                            throw AppleSpeechError.converterFailed
                        }
                        var fed = false
                        var convError: NSError?
                        let isLast = offset >= samples.count
                        converter.convert(to: converted, error: &convError) { _, outStatus in
                            if fed {
                                outStatus.pointee = isLast ? .endOfStream : .noDataNow
                                return nil
                            }
                            fed = true
                            outStatus.pointee = .haveData
                            return srcBuffer
                        }
                        if let convError { throw convError }
                        guard converted.frameLength > 0 else { continue }
                        outBuffer = converted
                    } else {
                        outBuffer = srcBuffer
                    }
                    return AnalyzerInput(buffer: outBuffer)
                }
                return nil
            }
        }

        func makeAsyncIterator() -> AsyncIterator {
            AsyncIterator(
                samples: samples,
                sourceFormat: sourceFormat,
                targetFormat: targetFormat,
                chunkFrames: chunkFrames
            )
        }
    }

    public func transcribeFile(
        url: URL,
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        quantization: QuantizationMode,
        encoder: EncoderPreference
    ) async throws -> TranscriptionResult {
        let started = ContinuousClock.now
        let resolved = try await resolveModule(for: language)
        let audioFile = try AVAudioFile(forReading: url)
        let audioSeconds = Double(audioFile.length) / max(audioFile.processingFormat.sampleRate, 1.0)

        let context = AnalysisContext()
        if !hints.isEmpty { context.contextualStrings[.general] = hints }
        let analyzer = try await SpeechAnalyzer(
            inputAudioFile: audioFile,
            modules: [resolved.module],
            analysisContext: context,
            finishAfterFile: true
        )

        let textParts = try await Self.collectFinalResults(from: resolved)
        _ = analyzer
        return Self.makeResult(textParts: textParts, audioSeconds: audioSeconds, started: started)
    }

    private static func collectFinalResults(
        from resolved: (module: any SpeechModule, kind: ModuleKind, locale: Locale)
    ) async throws -> [String] {
        var textParts: [String] = []
        switch resolved.kind {
        case .speechTranscriber:
            if let st = resolved.module as? SpeechTranscriber {
                for try await result in st.results {
                    if result.isFinal {
                        textParts.append(String(result.text.characters))
                    }
                }
            }
        case .dictationTranscriber:
            if let dt = resolved.module as? DictationTranscriber {
                for try await result in dt.results {
                    if result.isFinal {
                        textParts.append(String(result.text.characters))
                    }
                }
            }
        }
        return textParts
    }

    private static func makeResult(
        textParts: [String],
        audioSeconds: Double,
        started: ContinuousClock.Instant
    ) -> TranscriptionResult {
        let elapsed = ContinuousClock.now - started
        let totalMs = Double(elapsed.components.seconds) * 1_000.0 + Double(elapsed.components.attoseconds) / 1e15
        let fullText = textParts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")

        return TranscriptionResult(
            text: fullText,
            words: [],
            timing: TimingMetrics(
                audioSeconds: audioSeconds,
                melMs: 0,
                encoderMs: 0,
                decoderMs: totalMs,
                alignMs: 0,
                totalMs: totalMs,
                tokenCount: 0
            )
        )
    }
}
