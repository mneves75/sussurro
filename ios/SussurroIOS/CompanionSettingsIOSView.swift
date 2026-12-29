import SussurroCore
import SwiftUI

private enum PendingCompanionConsent {
    case newPairing(json: String, payload: CompanionPairingPayload)
    case existingPairing(CompanionPairingRecord)

    var host: String {
        switch self {
        case let .newPairing(_, payload): payload.host
        case let .existingPairing(record): record.host
        }
    }

    var tailscaleHost: String? {
        switch self {
        case let .newPairing(_, payload): payload.tailscaleHost
        case let .existingPairing(record): record.tailscaleHost
        }
    }
}

/// Hex-inspired Privacy & Sync page: on-device privacy posture + Mac Companion offload.
struct CompanionSettingsIOSView: View {
    @Bindable var model: AppModel
    @State private var pairingJSONInput = ""
    @State private var discoveredHosts: [DiscoveredCompanionHost] = []
    @State private var companionStatusText = ""
    @State private var pairingMutationID = 0
    @State private var pingRequestID = 0
    @State private var showProgress = false
    @State private var isPairing = false
    @State private var isScanning = false
    @State private var pendingConsent: PendingCompanionConsent?
    @State private var showPairConfirmation = false

    private var l: AppUILanguage { model.uiLanguage }

    private var summaryTitle: String {
        if model.needsCompanionConsentConfirmation {
            return l.resolvedIsPortuguese ? "Confirmação necessária" : "Confirmation required"
        }
        if model.pairedCompanion == nil || model.companionPreference == .localOnly {
            return l.resolvedIsPortuguese ? "Local no aparelho por padrão" : "On-device by default"
        }
        return L10n.companionPreferenceName(model.companionPreference, l)
    }

    private var summaryDetail: String {
        if model.needsCompanionConsentConfirmation {
            return l.resolvedIsPortuguese
                ? "O envio ao Mac pareado está pausado até que você revise e confirme a divulgação abaixo."
                : "Sending audio to your paired Mac is paused until you review and confirm the disclosure below."
        }
        if model.canUsePairedCompanion, let paired = model.pairedCompanion {
            return l.resolvedIsPortuguese
                ? "O áudio pode ser enviado somente ao seu Mac pareado (\(paired.serverName)), nunca a serviços de IA de terceiros."
                : "Audio can be sent only to your paired Mac (\(paired.serverName)), never to third-party AI services."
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
                        ? "Por padrão, o reconhecimento de fala roda localmente no aparelho (modelo de pesos abertos Cohere Transcribe 2.0 Nano e fallback Apple SpeechAnalyzer, que pode baixar pacote de idioma da Apple se necessário) e o polimento ou sugestões opcionais usam a Apple Intelligence no aparelho (FoundationModels), sem serviços de IA de terceiros."
                        : "By default, speech recognition runs locally on-device (open-weight Cohere Transcribe 2.0 Nano and Apple SpeechAnalyzer fallback, which may download Apple language assets if needed) and optional cleanup or suggestions use on-device Apple Intelligence (FoundationModels), with zero third-party AI services."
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
                        if $0 == .localOnly {
                            pingRequestID &+= 1
                        }
                        model.setCompanionPreference($0)
                    }
                )) {
                    ForEach(CompanionEnginePreference.allCases) { pref in
                        Text(L10n.companionPreferenceName(pref, l)).tag(pref)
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
                    if model.needsCompanionConsentConfirmation {
                        Text(
                            l.resolvedIsPortuguese
                                ? "Este pareamento veio de uma versão anterior. Confirme para permitir envio de ditados, gravações recuperadas e áudios importados/compartilhados."
                                : "This pairing was restored from an earlier build. Confirm to allow sending dictations, recovered recordings, and imported or shared audio."
                        )
                        .font(.caption)
                        .foregroundStyle(.orange)

                        Button(l.resolvedIsPortuguese ? "Revisar e Confirmar Pareamento" : "Review & Confirm Pairing") {
                            guard !isPairing else { return }
                            pendingConsent = .existingPairing(paired)
                            showPairConfirmation = true
                        }
                        .disabled(isPairing)
                    }
                    HStack {
                        Button(l.resolvedIsPortuguese ? "Testar Mac" : "Ping Mac") {
                            pingRequestID &+= 1
                            let reqPingID = pingRequestID
                            let reqMutationID = pairingMutationID
                            Task {
                                let status = await model.pingCompanion()
                                guard reqPingID == pingRequestID, reqMutationID == pairingMutationID, !isPairing else { return }
                                companionStatusText = status
                            }
                        }
                        .disabled(isPairing)
                        Spacer()
                        Button(l.resolvedIsPortuguese ? "Desparear" : "Unpair", role: .destructive) {
                            pairingMutationID &+= 1
                            pingRequestID &+= 1
                            isPairing = false
                            if model.unpairCompanion() {
                                companionStatusText = l.resolvedIsPortuguese ? "Despareado" : "Unpaired"
                            } else {
                                companionStatusText = l.resolvedIsPortuguese
                                    ? "Erro ao remover do Keychain; envio remoto desativado."
                                    : "Could not remove Keychain credential; remote sending disabled."
                            }
                        }
                    }
                    .buttonStyle(.borderless)
                } else {
                    Text(
                        l.resolvedIsPortuguese
                            ? "Atualize o Sussurro no Mac, abra os ajustes e copie os dados de pareamento do Companion."
                            : "Update Sussurro on your Mac, open its settings and copy the Companion pairing details."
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
                        pendingConsent = .newPairing(json: pairingJSONInput, payload: payload)
                        showPairConfirmation = true
                    }
                }
                .disabled(isPairing || CompanionPairingPayload.decode(from: pairingJSONInput) == nil)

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

                if isPairing && showProgress {
                    ProgressView(l.resolvedIsPortuguese ? "Pareando…" : "Pairing…")
                } else if !companionStatusText.isEmpty {
                    LabeledContent("Status", value: companionStatusText)
                }
            } header: {
                Text("Mac Companion (LAN / Tailscale)")
            } footer: {
                Text(
                    l.resolvedIsPortuguese
                        ? "Vem despareado por padrão. Quando pareado e confirmado, ditados, gravações recuperadas e arquivos importados ou compartilhados podem ir apenas ao seu próprio Mac; escolha Somente local no aparelho ou toque em Desparear a qualquer momento."
                        : "Unpaired by default. Once paired and confirmed, dictations, recovered recordings, and imported or shared files can go only to your own Mac; switch to Local On-Device Only or tap Unpair at any time."
                )
            }
        }
        .delayedProgress(while: isPairing, visible: $showProgress)
        .onChange(of: companionStatusText) {
            if !companionStatusText.isEmpty { AccessibilityNotification.Announcement(companionStatusText).post() }
        }
        .alert(
            L10n.companionPairConfirmTitle(l),
            isPresented: $showPairConfirmation
        ) {
            Button(L10n.companionPairConfirmAction(l)) {
                guard !isPairing, let action = pendingConsent else { return }
                companionStatusText = ""
                pendingConsent = nil
                pairingMutationID &+= 1
                let reqMutationID = pairingMutationID
                isPairing = true
                Task {
                    defer {
                        if reqMutationID == pairingMutationID {
                            isPairing = false
                        }
                    }
                    switch action {
                    case let .newPairing(json, _):
                        if let status = await model.pairCompanion(jsonPayload: json),
                           reqMutationID == pairingMutationID {
                            pingRequestID &+= 1
                            companionStatusText = status
                        }
                    case .existingPairing:
                        let confirmed = await model.confirmExistingCompanionPairing()
                        guard reqMutationID == pairingMutationID else { return }
                        pingRequestID &+= 1
                        if confirmed, let paired = model.pairedCompanion {
                            companionStatusText = paired.serverName
                        } else {
                            companionStatusText = l.resolvedIsPortuguese
                                ? "Não foi possível confirmar o pareamento."
                                : "Couldn’t confirm pairing."
                        }
                    }
                }
            }
            Button(L10n.cancel(l), role: .cancel) {
                pendingConsent = nil
            }
        } message: {
            Text(
                L10n.companionPairConfirmMessage(
                    l,
                    host: pendingConsent?.host ?? "",
                    tailscaleHost: pendingConsent?.tailscaleHost
                )
            )
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(L10n.privacySyncTitle(l))
    }
}
