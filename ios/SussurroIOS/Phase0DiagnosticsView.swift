import Foundation
import Metal
import SussurroCore
import SwiftUI

struct Phase0BenchmarkReport: Codable, Sendable {
    let deviceModel: String
    let osVersion: String
    let baselineMemory: MachMemorySample
    let metal4Status: String
    let metal4TotalMs: Double?
    let metal4PeakMB: Double?
    let coreMLStatus: String
    let coreMLTotalMs: Double?
    let coreMLPeakMB: Double?
    let coreMLANERatio: Double?
    let appleSpeechStatus: String
    let appleSpeechTotalMs: Double?
    let foundationModelsStatus: String
    let foundationModelsMs: Double?
    let thermalState: String
    let generatedAt: Date
}

/// Hex-inspired Labs & Diagnostics page: experimental Signature, Voice Isolation, plus hardware benchmark runner.
struct Phase0DiagnosticsView: View {
    @Bindable var model: AppModel
    @State private var memory = MachMemoryTelemetry.sample()
    @State private var reportText = ""
    @State private var isRunning = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var l: AppUILanguage { model.uiLanguage }

    var body: some View {
        List {
            Section(l.resolvedIsPortuguese ? "Recursos Experimentais (Labs)" : "Labs") {
                Toggle(l.resolvedIsPortuguese ? "Isolamento de voz (Hardware)" : "Voice isolation", isOn: Binding(
                    get: { model.keyboardPrefs.voiceIsolation },
                    set: {
                        model.keyboardPrefs.voiceIsolation = $0
                        model.persistSettings()
                    }
                ))

                TextField(
                    l.resolvedIsPortuguese ? "Assinatura opcional ao final do ditado" : "Optional signature appended to dictations",
                    text: Binding(
                        get: { model.formatting.signature ?? "" },
                        set: {
                            let trimmed = $0.trimmingCharacters(in: .whitespaces)
                            model.formatting.signature = trimmed.isEmpty ? nil : String($0.prefix(200))
                            model.persistSettings()
                        }
                    )
                )
            }

            Section(l.resolvedIsPortuguese ? "Telemetria Mach VM e Hardware" : "Mach VM & Device Telemetry") {
                LabeledContent("RAM", value: String(format: "%.2f GB", Double(memory.physicalMemoryBytes) / 1_073_741_824))
                    .monospacedDigit()
                LabeledContent("phys_footprint", value: String(format: "%.1f MB", memory.footprintMB))
                    .monospacedDigit()
                LabeledContent("os_proc_available_memory", value: String(format: "%.1f MB", memory.availableMB))
                    .monospacedDigit()
                LabeledContent(l.resolvedIsPortuguese ? "Limite estimado" : "Estimated Limit", value: String(format: "%.1f MB", memory.limitMB))
                    .monospacedDigit()
                LabeledContent("Metal GPU", value: MTLCreateSystemDefaultDevice()?.name ?? "Unavailable")
                LabeledContent("Neural Engine", value: CohereCoreMLActor.hasNeuralEngine ? "Available" : "Unavailable")
                LabeledContent("Apple Intelligence", value: FoundationModelsPolisher.availability().label)
                Button(l.resolvedIsPortuguese ? "Atualizar Telemetria" : "Refresh Telemetry") {
                    memory = MachMemoryTelemetry.sample()
                }
                .frame(minHeight: 44)
            }

            Section(l.resolvedIsPortuguese ? "Benchmark Real no Aparelho" : "Hardware Falsification Bench") {
                Button(
                    isRunning
                        ? (l.resolvedIsPortuguese ? "Executando benchmark…" : "Running Bench…")
                        : (l.resolvedIsPortuguese ? "Executar Benchmark (Cohere + ANE + Apple Speech)" : "Run Bench (Cohere + ANE + Apple Speech)")
                ) {
                    Task { await runBench() }
                }
                .disabled(isRunning)

                if !reportText.isEmpty {
                    Text(reportText)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
        }
        .navigationTitle(L10n.labsDiagnosticsTitle(l))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if !reportText.isEmpty {
                    if #available(iOS 26.0, *), !reduceTransparency {
                        Button(l.resolvedIsPortuguese ? "Copiar JSON" : "Copy JSON") {
                            ClipboardManager.writeText(reportText)
                        }
                        .buttonStyle(.glass)
                    } else {
                        Button(l.resolvedIsPortuguese ? "Copiar JSON" : "Copy JSON") {
                            ClipboardManager.writeText(reportText)
                        }
                    }
                }
            }
        }
    }

    private func runBench() async {
        isRunning = true
        defer { isRunning = false }

        let baseline = MachMemoryTelemetry.sample()
        let samples: [Float]
        if let wavURL = Bundle.main.url(forResource: "pt_br_sample", withExtension: "wav"),
           let decoded = try? await AudioFileDecoder.decode16kMonoFloat(url: wavURL),
           !decoded.isEmpty {
            samples = decoded
        } else {
            samples = (0..<32_000).map { i in
                0.15 * sin(2.0 * Float.pi * 440.0 * Float(i) / 16_000.0)
            }
        }

        var metalStatus = "Missing weights"
        var metalMs: Double?
        var metalPeakMB: Double?
        let metalStatusCheck = CohereMetalActor.bestAvailableModelFolder()
        if metalStatusCheck.hasRequiredWeights {
            do {
                let res = try await model.runMetal4Benchmark(samples: samples)
                metalStatus = "OK [\(metalStatusCheck.bundleKind.displayLabel)] (\(res.timing.tokenCount) tok, \(res.words.count) words)"
                metalMs = res.timing.totalMs
                metalPeakMB = MachMemoryTelemetry.sample().footprintMB
            } catch {
                metalStatus = "Failed: \(error.localizedDescription)"
            }
        }

        var coreMLStatus = "Missing bundle"
        var coreMLMs: Double?
        var coreMLPeakMB: Double?
        var aneRatio: Double?
        if let installed = CohereCoreMLModelStore.installed() {
            aneRatio = await CohereCoreMLActor.encoderNeuralEngineRatio(encoderURL: installed.encoder)
            do {
                let res = try await model.runCoreMLBenchmark(samples: samples)
                coreMLStatus = "OK (\(res.timing.tokenCount) tok)"
                coreMLMs = res.timing.totalMs
                coreMLPeakMB = MachMemoryTelemetry.sample().footprintMB
            } catch {
                coreMLStatus = "Failed: \(error.localizedDescription)"
            }
        }

        var appleStatus = "Not run"
        var appleMs: Double?
        do {
            let res = try await model.runAppleSpeechBenchmark(samples: samples)
            appleStatus = "OK"
            appleMs = res.timing.totalMs
        } catch {
            appleStatus = "Failed: \(error.localizedDescription)"
        }

        let fmAvail = FoundationModelsPolisher.availability()
        var fmMs: Double?
        if fmAvail.isAvailable {
            let start = ContinuousClock.now
            _ = await FoundationModelsPolisher.polish("ola teste sussurro", mode: .fixPunctuationAndTerms, language: .pt)
            let elapsed = ContinuousClock.now - start
            fmMs = Double(elapsed.components.seconds) * 1_000.0 + Double(elapsed.components.attoseconds) / 1e15
        }

        let report = Phase0BenchmarkReport(
            deviceModel: ProcessInfo.processInfo.hostName,
            osVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            baselineMemory: baseline,
            metal4Status: metalStatus,
            metal4TotalMs: metalMs,
            metal4PeakMB: metalPeakMB,
            coreMLStatus: coreMLStatus,
            coreMLTotalMs: coreMLMs,
            coreMLPeakMB: coreMLPeakMB,
            coreMLANERatio: aneRatio,
            appleSpeechStatus: appleStatus,
            appleSpeechTotalMs: appleMs,
            foundationModelsStatus: fmAvail.label,
            foundationModelsMs: fmMs,
            thermalState: "\(ProcessInfo.processInfo.thermalState.rawValue)",
            generatedAt: Date()
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(report), let json = String(data: data, encoding: .utf8) {
            reportText = json
        }
        memory = MachMemoryTelemetry.sample()
    }
}
