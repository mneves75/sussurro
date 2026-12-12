import SussurroCore
import SwiftUI
import UniformTypeIdentifiers

struct ModelManagerIOSView: View {
    @Bindable var model: AppModel
    @State private var customZipURLString = ""
    @State private var showZipImporter = false
    @State private var isInstalling = false
    @State private var installMessage = ""
    @State private var coreMLInstalled = CohereCoreMLModelStore.installed() != nil
    @State private var metalStatus = CohereMetalActor.bestAvailableModelFolder()
    @State private var killCount = LoadGuard(modelKey: "cohereCoreML").consecutiveKills

    private var l: AppUILanguage { model.uiLanguage }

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
                    value: CohereMetalActor.bundledModelFolder() != nil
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
                    value: metalStatus.bundleKind.displayLabel
                )
                LabeledContent(
                    l.resolvedIsPortuguese ? "Carimbo por palavra" : "Word Timestamps",
                    value: metalStatus.hasWordTimestamps
                        ? (l.resolvedIsPortuguese ? "Sim" : "Yes")
                        : (l.resolvedIsPortuguese ? "Não" : "No")
                )
            }

            Section(l.resolvedIsPortuguese ? "Cohere Core ML (Teclado no Neural Engine)" : "Cohere Core ML (Keyboard on ANE)") {
                LabeledContent(
                    "Status",
                    value: coreMLInstalled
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

                if killCount > 0 {
                    Button(l.resolvedIsPortuguese ? "Reiniciar Kill Guard" : "Reset Keyboard Kill Guard") {
                        LoadGuard(modelKey: "cohereCoreML").reset()
                        killCount = 0
                    }
                }

                Button(l.resolvedIsPortuguese ? "Instalar de arquivo .zip local…" : "Install from Local .zip Archive…") {
                    showZipImporter = true
                }
                .disabled(isInstalling)

                HStack {
                    TextField(l.resolvedIsPortuguese ? "URL HTTPS opcional (.zip)" : "Optional HTTPS .zip URL", text: $customZipURLString)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button(l.resolvedIsPortuguese ? "Baixar" : "Download") {
                        Task { await installFromURL() }
                    }
                    .disabled(isInstalling || URL(string: customZipURLString) == nil)
                }

                if isInstalling {
                    ProgressView(installMessage)
                }
                if coreMLInstalled {
                    Button(l.resolvedIsPortuguese ? "Remover pacote Core ML" : "Remove Core ML Bundle", role: .destructive) {
                        try? FileManager.default.removeItem(at: CohereCoreMLModelStore.defaultDirectory())
                        refreshStatuses()
                    }
                }
            }

            Section("Apple SpeechAnalyzer (iOS 26+)") {
                LabeledContent(
                    "Fallback",
                    value: l.resolvedIsPortuguese ? "Pronto (RAM mínima na extensão)" : "Ready (Zero extra extension RAM)"
                )
            }

            if !isInstalling && !installMessage.isEmpty {
                Section(l.resolvedIsPortuguese ? "Registro" : "Installer Log") {
                    Text(installMessage)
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
                Task { await installFromLocalZip(url) }
            }
        }
    }

    private func refreshStatuses() {
        coreMLInstalled = CohereCoreMLModelStore.installed() != nil
        metalStatus = CohereMetalActor.bestAvailableModelFolder()
        killCount = LoadGuard(modelKey: "cohereCoreML").consecutiveKills
        model.refreshSetupStatus()
    }

    private func installFromLocalZip(_ url: URL) async {
        isInstalling = true
        defer { isInstalling = false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            installMessage = l.resolvedIsPortuguese ? "Verificando e compilando pacotes Core ML…" : "Verifying & compiling Core ML packages…"
            let sha = try CohereCoreMLInstaller.sha256(file: url)
            let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            let rel = CohereCoreMLModelStore.Release(id: "local", asset: url.lastPathComponent, bytes: size, sha256: sha)
            _ = try await CohereCoreMLInstaller.install(release: rel, fetch: { partial in
                try? FileManager.default.removeItem(at: partial)
                try FileManager.default.copyItem(at: url, to: partial)
            })
            installMessage = l.resolvedIsPortuguese ? "Instalado e compilado com sucesso." : "Installed and compiled successfully."
            refreshStatuses()
        } catch {
            installMessage = error.localizedDescription
        }
    }

    private func installFromURL() async {
        guard let remoteURL = URL(string: customZipURLString) else { return }
        isInstalling = true
        defer { isInstalling = false }
        do {
            installMessage = l.resolvedIsPortuguese ? "Baixando \(remoteURL.lastPathComponent)…" : "Downloading \(remoteURL.lastPathComponent)…"
            _ = try await CohereCoreMLInstaller.install(fetch: { partial in
                let (tempURL, response) = try await URLSession.shared.download(from: remoteURL)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw CohereCoreMLInstaller.InstallError.badStatus(http.statusCode)
                }
                try? FileManager.default.removeItem(at: partial)
                try FileManager.default.moveItem(at: tempURL, to: partial)
            })
            installMessage = l.resolvedIsPortuguese ? "Instalado e compilado com sucesso." : "Installed and compiled successfully."
            refreshStatuses()
        } catch {
            installMessage = error.localizedDescription
        }
    }
}
