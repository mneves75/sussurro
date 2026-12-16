import SussurroCore
import SwiftUI

/// Hex-inspired Privacy & Sync page: on-device privacy posture + Mac Companion offload.
struct CompanionSettingsIOSView: View {
    @Bindable var model: AppModel
    @State private var pairingJSONInput = ""
    @State private var discoveredHosts: [DiscoveredCompanionHost] = []
    @State private var companionStatusText = ""
    @State private var isScanning = false
    @State private var pendingPairingPayload: CompanionPairingPayload?
    @State private var pendingPairingJSON = ""
    @State private var showPairConfirmation = false

    private var l: AppUILanguage { model.uiLanguage }

    private var summaryTitle: String {
        if model.pairedCompanion == nil || model.companionPreference == .localOnly {
            return l.resolvedIsPortuguese ? "100% no aparelho" : "100% On-Device"
        }
        return model.companionPreference.displayName
    }

    private var summaryDetail: String {
        if let paired = model.pairedCompanion, model.companionPreference != .localOnly {
            return l.resolvedIsPortuguese
                ? "O áudio vai somente para o seu Mac pareado (\(paired.serverName)), nunca para serviços de IA de terceiros."
                : "Audio goes only to your paired Mac (\(paired.serverName)), never to third-party AI services."
        }
        return L10n.onDeviceNoThirdPartyAISummary(l)
    }

    var body: some View {
        Form {
            Section {
                SettingsSummary(
                    symbol: "lock.shield.fill",
                    title: summaryTitle,
                    detail: summaryDetail
                )
            }

            Section {
                Text(
                    l.resolvedIsPortuguese
                        ? "O reconhecimento de fala roda localmente no aparelho (modelo de pesos abertos Cohere Transcribe 2.0 Nano e Apple SpeechAnalyzer) e o polimento ou sugestões opcionais usam a Apple Intelligence no aparelho (FoundationModels), sem serviços de IA de terceiros."
                        : "Speech recognition runs locally on-device (open-weight Cohere Transcribe 2.0 Nano and Apple SpeechAnalyzer) and optional cleanup or suggestions use on-device Apple Intelligence (FoundationModels), with zero third-party AI services."
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                Link(destination: L10n.privacyPolicyURL) {
                    Label(L10n.privacyPolicyTitle(l), systemImage: "hand.raised.fill")
                }
            } header: {
                Text(l.resolvedIsPortuguese ? "Privacidade e Tratamento de Dados" : "Privacy & Data Handling")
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

            Section {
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
                    if let payload = CompanionPairingPayload.decode(from: pairingJSONInput) {
                        pendingPairingJSON = pairingJSONInput
                        pendingPairingPayload = payload
                        showPairConfirmation = true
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
            } header: {
                Text("Mac Companion (LAN / Tailscale)")
            } footer: {
                Text(
                    l.resolvedIsPortuguese
                        ? "Vem despareado por padrão. Quando pareado, o áudio do ditado é enviado apenas ao seu próprio Mac na rede local ou Tailscale; escolha Local On-Device Only ou toque em Desparear a qualquer momento."
                        : "Unpaired by default. When paired, dictation audio is sent only to your own Mac over your local network or Tailscale; switch to Local On-Device Only or tap Unpair at any time."
                )
            }
        }
        .confirmationDialog(
            L10n.companionPairConfirmTitle(l),
            isPresented: $showPairConfirmation,
            titleVisibility: .visible
        ) {
            Button(L10n.companionPairConfirmAction(l)) {
                let json = pendingPairingJSON
                pendingPairingPayload = nil
                pendingPairingJSON = ""
                Task {
                    companionStatusText = await model.pairCompanion(jsonPayload: json)
                }
            }
            Button(L10n.cancel(l), role: .cancel) {
                pendingPairingPayload = nil
                pendingPairingJSON = ""
            }
        } message: {
            Text(L10n.companionPairConfirmMessage(l, host: pendingPairingPayload?.host ?? ""))
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(L10n.privacySyncTitle(l))
    }
}
