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
            return l.resolvedIsPortuguese ? "Neste aparelho por padrão" : "On-device by default"
        }
        return L10n.companionPreferenceName(model.companionPreference, l)
    }

    private var summaryDetail: String {
        if model.needsCompanionConsentConfirmation {
            return l.resolvedIsPortuguese
                ? "O envio de áudio ao Mac está pausado. Confira os detalhes abaixo para confirmar o pareamento."
                : "Audio sharing is paused. Review the details below to confirm pairing."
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
                        ? "Por padrão, o Cohere Transcribe 2.0 Nano transcreve o áudio neste aparelho. Se necessário, o iOS pode baixar um pacote de idioma da Apple para reconhecer a fala. A revisão e as sugestões opcionais usam a Apple Intelligence no aparelho."
                        : "By default, Cohere Transcribe 2.0 Nano transcribes audio on this device. If needed, iOS can download an Apple language pack for speech recognition. Optional editing and suggestions use on-device Apple Intelligence."
                )
                .font(.caption)
                .foregroundStyle(.secondary)

                Link(destination: L10n.privacyPolicyURL) {
                    Label(L10n.privacyPolicyTitle(l), systemImage: "hand.raised.fill")
                }
            } header: {
                Text(l.resolvedIsPortuguese ? "Como seus dados são usados" : "How your data is used")
            }

            Section(l.resolvedIsPortuguese ? "Onde transcrever" : "Where to transcribe") {
                Picker(l.resolvedIsPortuguese ? "Preferência" : "Preference", selection: Binding(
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

                        Button(l.resolvedIsPortuguese ? "Revisar e confirmar pareamento" : "Review & Confirm Pairing") {
                            guard !isPairing else { return }
                            pendingConsent = .existingPairing(paired)
                            showPairConfirmation = true
                        }
                        .disabled(isPairing)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            companionActionButtons
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            companionActionButtons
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

                let payload = CompanionPairingPayload.decode(from: pairingJSONInput)
                if !pairingJSONInput.isEmpty && payload == nil {
                    Text(L10n.invalidPairingCode(l))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Button(l.resolvedIsPortuguese ? "Parear com Mac" : "Pair with Mac") {
                    if let payload {
                        pendingConsent = .newPairing(json: pairingJSONInput, payload: payload)
                        showPairConfirmation = true
                    }
                }
                .disabled(payload == nil || isPairing)

                Button(
                    isScanning
                        ? (l.resolvedIsPortuguese ? "Buscando Macs…" : "Searching for Macs…")
                        : (l.resolvedIsPortuguese ? "Buscar Macs na rede local" : "Find Macs on the local network")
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
                Text(l.resolvedIsPortuguese ? "Mac na rede local ou no Tailscale" : "Mac on your local network or Tailscale")
            } footer: {
                Text(
                    l.resolvedIsPortuguese
                        ? "Só após sua confirmação, o Sussurro pode enviar ditados, gravações recuperadas e arquivos importados ou compartilhados ao Mac pareado. Para interromper o envio, escolha “Só neste aparelho” ou toque em Desparear."
                        : "Only after you confirm pairing can Sussurro send dictations, recovered recordings, and imported or shared files to your Mac. To stop sharing, select Local On-Device Only or tap Unpair."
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
        .modifier(SettingsPickerLayout())
        .scrollDismissesKeyboard(.interactively)
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(L10n.privacySyncTitle(l))
    }

    @ViewBuilder
    private var companionActionButtons: some View {
        Button(l.resolvedIsPortuguese ? "Testar Mac" : "Test Mac") {
            pingRequestID &+= 1
            let reqPingID = pingRequestID
            let reqMutationID = pairingMutationID
            Task {
                let status = await model.pingCompanion()
                guard reqPingID == pingRequestID, reqMutationID == pairingMutationID, !isPairing else { return }
                companionStatusText = status
            }
        }
        .frame(minHeight: 44)
        .disabled(isPairing)
        Spacer(minLength: 8)
        Button(l.resolvedIsPortuguese ? "Desparear" : "Unpair", role: .destructive) {
            pairingMutationID &+= 1
            pingRequestID &+= 1
            isPairing = false
            if model.unpairCompanion() {
                companionStatusText = l.resolvedIsPortuguese ? "Despareado" : "Unpaired"
            } else {
                companionStatusText = l.resolvedIsPortuguese
                    ? "Não foi possível apagar a credencial. O envio ao Mac está desativado."
                    : "Could not remove the credential. Sending to the Mac is disabled."
            }
        }
        .frame(minHeight: 44)
    }
}
