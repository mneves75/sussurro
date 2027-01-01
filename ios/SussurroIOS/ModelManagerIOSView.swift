import SussurroCore
import SwiftUI
import UniformTypeIdentifiers

struct ModelManagerIOSView: View {
    @Bindable var model: AppModel
    @State private var customZipURLString = ""
    @State private var showZipImporter = false
    @State private var showKirinkiZipImporter = false
    @State private var killCount = LoadGuard(modelKey: "cohereCoreML").consecutiveKills
    @State private var kirinkiKillCount = LoadGuard(modelKey: "kirinkiCoreML").consecutiveKills

    private var l: AppUILanguage { model.uiLanguage }

    private var discardLabel: String {
        l.resolvedIsPortuguese ? "Descartar download incompleto" : "Discard Partial Download"
    }

    var body: some View {
        List {
            Section {
                SettingsSummary(
                    symbol: "cpu",
                    title: "Cohere Nano · Metal 4",
                    detail: model.bundledModelReady
                        ? L10n.bundledModelSubtitle(l, sizeMB: model.bundledModelSizeMB)
                        : (l.resolvedIsPortuguese ? "Modelo ausente no app." : "No model bundled with this app.")
                )
                LabeledContent(
                    l.resolvedIsPortuguese ? "Embarcado no App" : "Bundled in App",
                    value: model.bundledModelSizeMB != nil
                        ? (l.resolvedIsPortuguese ? "Sim" : "Yes")
                        : (l.resolvedIsPortuguese ? "Não" : "No")
                )
                if let sizeMB = model.bundledModelSizeMB {
                    LabeledContent(
                        l.resolvedIsPortuguese ? "Tamanho" : "Bundle Size",
                        value: "\(sizeMB) MB"
                    )
                    .monospacedDigit()
                }
                LabeledContent(
                    l.resolvedIsPortuguese ? "Precisão" : "Precision",
                    value: model.metalStatus.bundleKind.displayLabel
                )
                LabeledContent(
                    l.resolvedIsPortuguese ? "Carimbo por palavra" : "Word Timestamps",
                    value: model.metalStatus.hasWordTimestamps
                        ? (l.resolvedIsPortuguese ? "Sim" : "Yes")
                        : (l.resolvedIsPortuguese ? "Não" : "No")
                )
            } footer: {
                Text(
                    l.resolvedIsPortuguese
                        ? "Modelo de pesos abertos (Apache 2.0) executado 100% offline na GPU do aparelho. Nenhum áudio ou texto é enviado à Cohere ou a qualquer serviço de IA na nuvem."
                        : "Open-weight model (Apache 2.0) running 100% offline on-device GPU. No audio or text is ever sent to Cohere or any cloud AI service."
                )
            }

            Section {
                SettingsSummary(
                    symbol: "brain.head.profile",
                    title: "Cohere Transcribe 2 Nano · Core ML",
                    detail: l.resolvedIsPortuguese
                        ? "519 MB · janelas 5/15/35 s no Neural Engine + carimbo por palavra de 10 ms (Whisper Notes, Apache 2.0)."
                        : "519 MB · 5/15/35 s Neural Engine windows + 10 ms word timestamps (Whisper Notes, Apache 2.0)."
                )
                LabeledContent(
                    "Status",
                    value: model.coreMLInstalled
                        ? (l.resolvedIsPortuguese ? "Instalado e compilado (.mlmodelc)" : "Installed & Compiled (.mlmodelc)")
                        : (l.resolvedIsPortuguese ? "Não instalado" : "Not Installed")
                )
                LabeledContent(
                    l.resolvedIsPortuguese ? "Elegível no teclado (8 GB+)" : "Keyboard Eligible (8 GB+)",
                    value: CohereCoreMLModelStore.isKeyboardEligible()
                        ? (l.resolvedIsPortuguese ? "Sim" : "Yes")
                        : (l.resolvedIsPortuguese ? "Não (App / Companion)" : "No (App / Companion)")
                )
                LabeledContent(
                    "Jetsam Kill Guard",
                    value: killCount >= 2 ? "Tripped (\(killCount))" : "OK (\(killCount)/2)"
                )
                .monospacedDigit()

                if killCount > 0 {
                    Button(l.resolvedIsPortuguese ? "Reiniciar Kill Guard" : "Reset Keyboard Kill Guard") {
                        LoadGuard(modelKey: "cohereCoreML").reset()
                        killCount = 0
                    }
                }

                if !model.coreMLInstalled {
                    Button(l.resolvedIsPortuguese ? "Baixar e compilar modelo Core ML (~519 MB)" : "Download & Compile Core ML Model (~519 MB)") {
                        Task { await model.installCoreML(.official) }
                    }
                    .disabled(model.isInstallingCoreML || CohereCoreMLModelStore.isUsingOverrideDirectory)
                }

                Button(l.resolvedIsPortuguese ? "Instalar de arquivo .zip local…" : "Install from Local .zip Archive…") {
                    showZipImporter = true
                }
                .disabled(model.isInstallingCoreML || CohereCoreMLModelStore.isUsingOverrideDirectory)

                HStack(spacing: 12) {
                    TextField(l.resolvedIsPortuguese ? "URL HTTPS opcional (.zip)" : "Optional HTTPS .zip URL", text: $customZipURLString)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button(l.resolvedIsPortuguese ? "Baixar" : "Download") {
                        Task { await model.installCoreML(.mirror(customZipURLString)) }
                    }
                    .buttonStyle(.borderless)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minHeight: 44)
                    .disabled(model.isInstallingCoreML || AppModel.ModelSource.mirrorURL(customZipURLString) == nil || CohereCoreMLModelStore.isUsingOverrideDirectory)
                }

                if model.isInstallingCoreML {
                    ProgressView(model.coreMLInstallMessage)
                }
                if !model.coreMLInstalled, !model.isInstallingCoreML, CohereCoreMLInstaller.hasKeptDownload() {
                    Button(discardLabel, role: .destructive) {
                        Task { await model.discardPartialCoreMLDownload() }
                    }
                    .disabled(CohereCoreMLModelStore.isUsingOverrideDirectory)
                }
                if model.coreMLInstalled {
                    Button(l.resolvedIsPortuguese ? "Remover pacote Core ML" : "Remove Core ML Bundle", role: .destructive) {
                        Task { await model.removeCoreMLModel() }
                    }
                    .disabled(model.isInstallingCoreML || model.isCoreMLBusyWithDictation || CohereCoreMLModelStore.isUsingOverrideDirectory)
                }
                if CohereCoreMLModelStore.isUsingOverrideDirectory {
                    Text(
                        l.resolvedIsPortuguese
                            ? "Diretório personalizado (SUSSURRO_COHERE_COREML_DIR) é somente leitura."
                            : "Custom directory override (SUSSURRO_COHERE_COREML_DIR) is read-only."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            } header: {
                Text(l.resolvedIsPortuguese ? "Cohere Core ML (Teclado no Neural Engine)" : "Cohere Core ML (Keyboard on ANE)")
            } footer: {
                Text(
                    l.resolvedIsPortuguese
                        ? "Baixar busca apenas pesos estáticos somente leitura (verificados via SHA-256) do Hugging Face ou da URL HTTPS informada; nenhum áudio, transcrição ou dado pessoal é enviado."
                        : "Downloading fetches only read-only static model weights (SHA-256 verified) from Hugging Face or your HTTPS URL; no audio, transcripts, or personal data are uploaded."
                )
            }

            Section {
                SettingsSummary(
                    symbol: "waveform.badge.magnifyingglass",
                    title: "Kirinki-110M · English Core ML",
                    detail: l.resolvedIsPortuguese
                        ? "74 MB · ~27 MB RAM no teclado + remoção de vícios em 1,2 ms (Edit-14M) e ITN. Apenas inglês."
                        : "74 MB · ~27 MB keyboard RAM + 1.2 ms Edit-14M cleanup and ITN. English only."
                )
                LabeledContent(
                    "Status",
                    value: model.kirinkiInstalled
                        ? (l.resolvedIsPortuguese ? "Instalado (.mlmodelc)" : "Installed (.mlmodelc)")
                        : (l.resolvedIsPortuguese ? "Não instalado" : "Not Installed")
                )
                LabeledContent(
                    l.resolvedIsPortuguese ? "Elegível no teclado (4 GB+)" : "Keyboard Eligible (4 GB+)",
                    value: KirinkiCoreMLModelStore.isKeyboardEligible()
                        ? (l.resolvedIsPortuguese ? "Sim" : "Yes")
                        : (l.resolvedIsPortuguese ? "Não" : "No")
                )
                LabeledContent(
                    "Kirinki Kill Guard",
                    value: kirinkiKillCount >= 2 ? "Tripped (\(kirinkiKillCount))" : "OK (\(kirinkiKillCount)/2)"
                )
                .monospacedDigit()
                if kirinkiKillCount > 0 {
                    Button(l.resolvedIsPortuguese ? "Reiniciar Kirinki Kill Guard" : "Reset Kirinki Kill Guard") {
                        LoadGuard(modelKey: "kirinkiCoreML").reset()
                        kirinkiKillCount = 0
                    }
                }
                if !model.kirinkiInstalled {
                    Button(l.resolvedIsPortuguese ? "Baixar Kirinki-110M (EN · ~74 MB)" : "Download Kirinki-110M (EN · ~74 MB)") {
                        Task { await model.installKirinki(.official) }
                    }
                    .disabled(model.isInstallingCoreML || KirinkiCoreMLModelStore.isUsingOverrideDirectory)
                }
                Button(l.resolvedIsPortuguese ? "Instalar Kirinki de .zip local…" : "Install Kirinki from Local .zip…") {
                    showKirinkiZipImporter = true
                }
                .disabled(model.isInstallingCoreML || KirinkiCoreMLModelStore.isUsingOverrideDirectory)
                if model.isInstallingCoreML && !model.kirinkiInstallMessage.isEmpty {
                    ProgressView(model.kirinkiInstallMessage)
                }
                if !model.kirinkiInstalled, !model.isInstallingCoreML, KirinkiCoreMLInstaller.hasKeptDownload() {
                    Button(discardLabel, role: .destructive) {
                        Task { await model.discardPartialKirinkiDownload() }
                    }
                    .disabled(KirinkiCoreMLModelStore.isUsingOverrideDirectory)
                }
                if model.kirinkiInstalled {
                    Button(l.resolvedIsPortuguese ? "Remover Kirinki-110M" : "Remove Kirinki-110M", role: .destructive) {
                        Task { await model.removeKirinkiModel() }
                    }
                    .disabled(model.isInstallingCoreML || model.isCoreMLBusyWithDictation || KirinkiCoreMLModelStore.isUsingOverrideDirectory)
                }
                if !model.isInstallingCoreML && !model.kirinkiInstallMessage.isEmpty {
                    Text(model.kirinkiInstallMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text(l.resolvedIsPortuguese ? "Kirinki-110M (Inglês rápido no teclado)" : "Kirinki-110M (Fast English Keyboard)")
            } footer: {
                Text(
                    l.resolvedIsPortuguese
                        ? "Baixar busca apenas o pacote Core ML estático em inglês (~74 MB, verificado via SHA-256) do Hugging Face ou .zip local; roda localmente no Neural Engine sem enviar áudio ou texto."
                        : "Downloading fetches only the static English Core ML bundle (~74 MB, SHA-256 verified) from Hugging Face or a local .zip; runs locally on the Neural Engine with no audio or text uploaded."
                )
            }

            Section("Apple SpeechAnalyzer (iOS 26+)") {
                LabeledContent(
                    "Fallback",
                    value: l.resolvedIsPortuguese
                        ? "Integrado ao iOS (pode baixar pacote de idioma da Apple)"
                        : "System fallback (may download Apple language assets)"
                )
            }

            if !model.isInstallingCoreML && !model.coreMLInstallMessage.isEmpty {
                Section(l.resolvedIsPortuguese ? "Registro" : "Installer Log") {
                    Text(model.coreMLInstallMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(L10n.speechModelTitle(l))
        .onAppear(perform: refreshStatuses)
        .fileImporter(isPresented: $showZipImporter, allowedContentTypes: [.zip]) { result in
            if case let .success(url) = result {
                Task { await model.installCoreML(.archive(url)) }
            }
        }
        .fileImporter(isPresented: $showKirinkiZipImporter, allowedContentTypes: [.zip]) { result in
            if case let .success(url) = result {
                Task { await model.installKirinki(.archive(url)) }
            }
        }
    }

    private func refreshStatuses() {
        killCount = LoadGuard(modelKey: "cohereCoreML").consecutiveKills
        kirinkiKillCount = LoadGuard(modelKey: "kirinkiCoreML").consecutiveKills
        model.refreshSetupStatus()
    }
}
