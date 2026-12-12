import SussurroCore
import SwiftUI

/// Hex-inspired Privacy & Sync page: on-device privacy posture + Mac Companion offload + iCloud Sync.
struct CompanionSettingsIOSView: View {
    @Bindable var model: AppModel
    @State private var pairingJSONInput = ""
    @State private var discoveredHosts: [DiscoveredCompanionHost] = []
    @State private var companionStatusText = ""
    @State private var isScanning = false

    private var l: AppUILanguage { model.uiLanguage }

    var body: some View {
        Form {
            Section {
                SettingsSummary(
                    symbol: "lock.shield.fill",
                    title: model.companionPreference == .localOnly
                        ? (l.resolvedIsPortuguese ? "Ditado neste dispositivo" : "On-device dictation")
                        : model.companionPreference.displayName,
                    detail: l.resolvedIsPortuguese
                        ? "O Mac pareado pode processar o áudio quando selecionado. O iCloud sincroniza o histórico e o dicionário se você ativar essa opção."
                        : "A paired Mac can process audio when selected. Turn on iCloud to sync your history and dictionary."
                )
            }

            Section(l.resolvedIsPortuguese ? "Roteamento de Inferência" : "Inference Routing") {
                Picker(l.resolvedIsPortuguese ? "Preferência" : "Engine Preference", selection: Binding(
                    get: { model.companionPreference },
                    set: {
                        model.companionPreference = $0
                        model.persistSettings()
                    }
                )) {
                    ForEach(CompanionEnginePreference.allCases) { pref in
                        Text(pref.displayName).tag(pref)
                    }
                }
            }

            Section("Mac Companion (LAN / Tailscale)") {
                if let paired = model.pairedCompanion {
                    LabeledContent(l.resolvedIsPortuguese ? "Mac pareado" : "Paired Mac", value: paired.serverName)
                    LabeledContent(l.resolvedIsPortuguese ? "Endereço" : "Endpoint", value: "\(paired.host):\(paired.port)")
                    if let ts = paired.tailscaleHost {
                        LabeledContent("Tailscale", value: ts)
                    }
                    HStack {
                        Button(l.resolvedIsPortuguese ? "Testar Mac" : "Ping Mac") {
                            Task { companionStatusText = await model.pingCompanion() }
                        }
                        Spacer()
                        Button(l.resolvedIsPortuguese ? "Desparear" : "Unpair", role: .destructive) {
                            model.unpairCompanion()
                            companionStatusText = l.resolvedIsPortuguese ? "Despareado" : "Unpaired"
                        }
                    }
                    .buttonStyle(.borderless)
                } else {
                    Text(
                        l.resolvedIsPortuguese
                            ? "Abra os ajustes do Sussurro no Mac e copie os dados de pareamento do Companion."
                            : "Open Sussurro settings on your Mac and copy the Companion pairing details."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                TextField(
                    l.resolvedIsPortuguese ? "Cole o JSON de pareamento" : "Paste Pairing JSON Payload",
                    text: $pairingJSONInput,
                    axis: .vertical
                )
                .lineLimit(2...4)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

                Button(l.resolvedIsPortuguese ? "Parear com Mac" : "Pair with Mac") {
                    Task {
                        companionStatusText = await model.pairCompanion(jsonPayload: pairingJSONInput)
                    }
                }
                .disabled(CompanionPairingPayload.decode(from: pairingJSONInput) == nil)

                Button(
                    isScanning
                        ? (l.resolvedIsPortuguese ? "Buscando na rede Bonjour…" : "Scanning Bonjour…")
                        : (l.resolvedIsPortuguese ? "Buscar na rede local (_sussurro._tcp)" : "Scan Local Network (_sussurro._tcp)")
                ) {
                    Task {
                        isScanning = true
                        discoveredHosts = await CompanionClient.discoverBonjourHosts()
                        isScanning = false
                    }
                }
                .disabled(isScanning)

                ForEach(discoveredHosts) { host in
                    LabeledContent(host.name, value: host.host)
                        .font(.caption)
                }

                if !companionStatusText.isEmpty {
                    LabeledContent("Status", value: companionStatusText)
                }
            }

            Section(l.resolvedIsPortuguese ? "Sincronização iCloud" : "iCloud Sync") {
                Toggle(l.resolvedIsPortuguese ? "Sincronizar Histórico e Dicionário" : "Sync History & Dictionary", isOn: Binding(
                    get: { model.iCloudSyncEnabled },
                    set: {
                        model.iCloudSyncEnabled = $0
                        model.persistSettings()
                    }
                ))
                LabeledContent("Status", value: model.cloudSyncStatus.label)
                Button(l.resolvedIsPortuguese ? "Sincronizar Agora" : "Sync Now") {
                    Task { await model.syncWithICloud() }
                }
                .disabled(!model.iCloudSyncEnabled)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(L10n.privacySyncTitle(l))
    }
}
