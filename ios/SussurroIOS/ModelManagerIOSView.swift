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
    @State private var metalStatus = CohereMetalActor.inspectModelFolder()
    @State private var killCount = LoadGuard(modelKey: "cohereCoreML").consecutiveKills

    var body: some View {
        NavigationStack {
            List {
                Section("Cohere Transcribe 2.0 Nano (Core ML ANE)") {
                    LabeledContent("Status", value: coreMLInstalled ? "Installed & Compiled (.mlmodelc)" : "Not Installed")
                    LabeledContent("Keyboard Eligible (8 GB+)", value: CohereCoreMLModelStore.isKeyboardEligible() ? "Yes" : "No (App-Hop / Companion)")
                    LabeledContent("Jetsam Kill Guard", value: killCount >= 2 ? "Tripped (\(killCount) kills)" : "OK (\(killCount)/2)")

                    if killCount > 0 {
                        Button("Reset Keyboard Kill Guard") {
                            LoadGuard(modelKey: "cohereCoreML").reset()
                            killCount = 0
                        }
                    }

                    Button("Install from Local .zip Archive…") {
                        showZipImporter = true
                    }
                    .disabled(isInstalling)

                    HStack {
                        TextField("Optional HTTPS .zip URL", text: $customZipURLString)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button("Download") {
                            Task { await installFromURL() }
                        }
                        .disabled(isInstalling || URL(string: customZipURLString) == nil)
                    }

                    if coreMLInstalled {
                        Button("Remove Core ML Bundle", role: .destructive) {
                            try? FileManager.default.removeItem(at: CohereCoreMLModelStore.defaultDirectory())
                            refreshStatuses()
                        }
                    }
                }

                Section("Cohere Metal 4 (Foreground GPU)") {
                    LabeledContent("Weights Ready", value: metalStatus.hasRequiredWeights ? "Yes" : "Not Present")
                    if !metalStatus.missingFiles.isEmpty {
                        Text("Missing: \(metalStatus.missingFiles.joined(separator: ", "))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Apple SpeechAnalyzer (iOS 26+)") {
                    LabeledContent("Fallback Engine", value: "Ready (Zero extra extension RAM)")
                }

                if !installMessage.isEmpty {
                    Section("Installer Log") {
                        Text(installMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Models")
            .onAppear(perform: refreshStatuses)
            .fileImporter(isPresented: $showZipImporter, allowedContentTypes: [.zip]) { result in
                if case let .success(url) = result {
                    Task { await installFromLocalZip(url) }
                }
            }
        }
    }

    private func refreshStatuses() {
        coreMLInstalled = CohereCoreMLModelStore.installed() != nil
        metalStatus = CohereMetalActor.inspectModelFolder()
        killCount = LoadGuard(modelKey: "cohereCoreML").consecutiveKills
    }

    private func installFromLocalZip(_ url: URL) async {
        isInstalling = true
        defer { isInstalling = false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            installMessage = "Verifying & compiling Core ML packages…"
            let sha = try CohereCoreMLInstaller.sha256(file: url)
            let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            let rel = CohereCoreMLModelStore.Release(id: "local", asset: url.lastPathComponent, bytes: size, sha256: sha)
            _ = try await CohereCoreMLInstaller.install(release: rel, fetch: { partial in
                try? FileManager.default.removeItem(at: partial)
                try FileManager.default.copyItem(at: url, to: partial)
            })
            installMessage = "Installed and compiled successfully."
            refreshStatuses()
        } catch {
            installMessage = "Install failed: \(error.localizedDescription)"
        }
    }

    private func installFromURL() async {
        guard let remoteURL = URL(string: customZipURLString) else { return }
        isInstalling = true
        defer { isInstalling = false }
        do {
            installMessage = "Downloading \(remoteURL.lastPathComponent)…"
            _ = try await CohereCoreMLInstaller.install(fetch: { partial in
                let (tempURL, response) = try await URLSession.shared.download(from: remoteURL)
                if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                    throw CohereCoreMLInstaller.InstallError.badStatus(http.statusCode)
                }
                try? FileManager.default.removeItem(at: partial)
                try FileManager.default.moveItem(at: tempURL, to: partial)
            })
            installMessage = "Installed and compiled successfully."
            refreshStatuses()
        } catch {
            installMessage = "Download/install failed: \(error.localizedDescription)"
        }
    }
}
