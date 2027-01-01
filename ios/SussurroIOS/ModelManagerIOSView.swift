import SussurroCore
import SwiftUI
import UniformTypeIdentifiers

struct ModelManagerIOSView: View {
    @Bindable var model: AppModel
    @State private var showProgress = false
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
                    l.resolvedIsPortuguese ? "Incluído no app" : "Included in app",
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
                    value: L10n.modelName(model.metalStatus.bundleKind, l)
                )
                LabeledContent(
                    l.resolvedIsPortuguese ? "Tempo de cada palavra" : "Word Timestamps",
                    value: model.metalStatus.hasWordTimestamps
                        ? (l.resolvedIsPortuguese ? "Sim" : "Yes")
                        : (l.resolvedIsPortuguese ? "Não" : "No")
                )
            } footer: {
                Text(
                    l.resolvedIsPortuguese
                        ? "Este modelo de pesos abertos (Apache 2.0) funciona offline. Nenhum áudio ou texto é enviado à Cohere ou a serviços de IA na nuvem."
                        : "This open-weight model (Apache 2.0) works offline. No audio or text is sent to Cohere or cloud AI services."
                )
            }

            Section {
                SettingsSummary(
                    symbol: "brain.head.profile",
                    title: "Cohere Transcribe 2.0 Nano · Core ML",
                    detail: l.resolvedIsPortuguese
                        ? "519 MB · trechos de 5, 15 ou 35 s no Neural Engine e marcação de tempo por palavra a cada 10 ms (WhisperNotes, Apache 2.0)."
                        : "519 MB · 5, 15, or 35 s segments on the Neural Engine and 10 ms word timestamps (WhisperNotes, Apache 2.0)."
                )
                LabeledContent(
                    "Status",
                    value: model.coreMLInstalled
                        ? (l.resolvedIsPortuguese ? "Instalado e compilado" : "Installed and compiled")
                        : (l.resolvedIsPortuguese ? "Não instalado" : "Not Installed")
                )
                LabeledContent(
                    l.resolvedIsPortuguese ? "Compatível com o teclado (8 GB+)" : "Keyboard support (8 GB+)",
                    value: CohereCoreMLModelStore.isKeyboardEligible()
                        ? (l.resolvedIsPortuguese ? "Sim" : "Yes")
                        : (l.resolvedIsPortuguese ? "Não" : "No")
                )
                LabeledContent(
                    l.resolvedIsPortuguese ? "Proteção do teclado" : "Keyboard protection",
                    value: L10n.loadProtection(failures: killCount, l)
                )
                .monospacedDigit()

                if killCount > 0 {
                    Button(l.resolvedIsPortuguese ? "Redefinir proteção" : "Reset protection") {
                        LoadGuard(modelKey: "cohereCoreML").reset()
                        killCount = 0
                    }
                }

                if !model.coreMLInstalled {
                    Button(l.resolvedIsPortuguese ? "Baixar e compilar o modelo (519 MB)" : "Download and compile model (519 MB)") {
                        Task { await model.installCoreML(.official) }
                    }
                    .disabled(model.isInstallingCoreML || CohereCoreMLModelStore.isUsingOverrideDirectory)
                }

                Button(l.resolvedIsPortuguese ? "Instalar de um arquivo ZIP…" : "Install from a ZIP file…") {
                    showZipImporter = true
                }
                .disabled(model.isInstallingCoreML || CohereCoreMLModelStore.isUsingOverrideDirectory)

                VStack(alignment: .leading, spacing: 10) {
                    TextField(l.resolvedIsPortuguese ? "Endereço HTTPS do arquivo ZIP" : "HTTPS address of the ZIP file", text: $customZipURLString)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if !customZipURLString.isEmpty && AppModel.ModelSource.mirrorURL(customZipURLString) == nil {
                        Text(l.resolvedIsPortuguese ? "Insira um endereço HTTPS válido." : "Enter a valid HTTPS address.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Button(l.resolvedIsPortuguese ? "Baixar" : "Download") {
                        Task { await model.installCoreML(.mirror(customZipURLString)) }
                    }
                    .buttonStyle(.borderless)
                    .frame(minHeight: 44)
                    .disabled(model.isInstallingCoreML || AppModel.ModelSource.mirrorURL(customZipURLString) == nil || CohereCoreMLModelStore.isUsingOverrideDirectory)
                }

                if showProgress && model.modelOperation == .cohere {
                    ProgressView(model.coreMLInstallMessage)
                } else if !model.isInstallingCoreML && !model.coreMLInstallMessage.isEmpty {
                    Text(model.coreMLInstallMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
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
                Text(l.resolvedIsPortuguese ? "Cohere Core ML no teclado" : "Cohere Core ML for keyboard")
            } footer: {
                Text(
                    l.resolvedIsPortuguese
                        ? "O app baixa o modelo do Hugging Face ou do endereço informado e verifica o arquivo com SHA-256. Nenhum áudio, texto ou dado pessoal é enviado."
                        : "The app downloads the model from Hugging Face or the address you enter and verifies it with SHA-256. No audio, text, or personal data is uploaded."
                )
            }

            Section {
                SettingsSummary(
                    symbol: "waveform.badge.magnifyingglass",
                    title: l.resolvedIsPortuguese ? "Kirinki-110M · Inglês" : "Kirinki-110M · English",
                    detail: l.resolvedIsPortuguese
                        ? "74 MB · Usa cerca de 27 MB de memória no teclado. Remove hesitações e formata números em inglês."
                        : "74 MB · Uses about 27 MB of memory in the keyboard. Removes hesitations and formats numbers in English."
                )
                LabeledContent(
                    "Status",
                    value: model.kirinkiInstalled
                        ? (l.resolvedIsPortuguese ? "Instalado" : "Installed")
                        : (l.resolvedIsPortuguese ? "Não instalado" : "Not Installed")
                )
                LabeledContent(
                    l.resolvedIsPortuguese ? "Compatível com o teclado (4 GB+)" : "Keyboard support (4 GB+)",
                    value: KirinkiCoreMLModelStore.isKeyboardEligible()
                        ? (l.resolvedIsPortuguese ? "Sim" : "Yes")
                        : (l.resolvedIsPortuguese ? "Não" : "No")
                )
                LabeledContent(
                    l.resolvedIsPortuguese ? "Proteção do teclado" : "Keyboard protection",
                    value: L10n.loadProtection(failures: kirinkiKillCount, l)
                )
                .monospacedDigit()
                if kirinkiKillCount > 0 {
                    Button(l.resolvedIsPortuguese ? "Redefinir proteção" : "Reset protection") {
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
                Button(l.resolvedIsPortuguese ? "Instalar de um arquivo ZIP…" : "Install from a ZIP file…") {
                    showKirinkiZipImporter = true
                }
                .disabled(model.isInstallingCoreML || KirinkiCoreMLModelStore.isUsingOverrideDirectory)
                if showProgress && model.modelOperation == .kirinki {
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
                Text(l.resolvedIsPortuguese ? "Kirinki no teclado" : "Kirinki for keyboard")
            } footer: {
                Text(
                    l.resolvedIsPortuguese
                        ? "O modelo é verificado com SHA-256 e roda no Neural Engine. Nenhum áudio ou texto é enviado."
                        : "The model is verified with SHA-256 and runs on the Neural Engine. No audio or text is uploaded."
                )
            }

            Section("Apple SpeechAnalyzer (iOS 26+)") {
                LabeledContent(
                    l.resolvedIsPortuguese ? "Alternativa do sistema" : "System fallback",
                    value: l.resolvedIsPortuguese
                        ? "O iOS pode baixar um pacote de idioma da Apple."
                        : "iOS may download an Apple language pack."
                )
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(L10n.speechModelTitle(l))
        .onAppear(perform: refreshStatuses)
        .delayedProgress(while: model.isInstallingCoreML, visible: $showProgress)
        .onChange(of: model.modelOperation) { previous, current in
            guard current == nil else { return }
            let message = previous == .kirinki ? model.kirinkiInstallMessage : model.coreMLInstallMessage
            if !message.isEmpty { AccessibilityNotification.Announcement(message).post() }
        }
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
