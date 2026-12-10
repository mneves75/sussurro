import SussurroCore
import SwiftUI

struct CompanionSettingsIOSView: View {
    @Bindable var model: AppModel
    @State private var pairingJSONInput = ""
    @State private var discoveredHosts: [DiscoveredCompanionHost] = []
    @State private var companionStatusText = "Not checked"
    @State private var isScanning = false
    @State private var newFind = ""
    @State private var newReplace = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Inference Routing") {
                    Picker("Engine Preference", selection: $model.companionPreference) {
                        ForEach(CompanionEnginePreference.allCases) { pref in
                            Text(pref.displayName).tag(pref)
                        }
                    }

                    Picker("Keyboard Warm Mic", selection: $model.warmDuration) {
                        ForEach(WarmSessionDuration.allCases, id: \.self) { dur in
                            Text(dur.shortLabel).tag(dur)
                        }
                    }
                }

                Section("Mac Companion (LAN / Tailscale)") {
                    if let paired = model.pairedCompanion {
                        LabeledContent("Paired Mac", value: paired.serverName)
                        LabeledContent("Endpoint", value: "\(paired.host):\(paired.port)")
                        if let ts = paired.tailscaleHost {
                            LabeledContent("Tailscale", value: ts)
                        }
                        HStack {
                            Button("Ping Mac") {
                                Task { companionStatusText = await model.pingCompanion() }
                            }
                            Spacer()
                            Button("Unpair", role: .destructive) {
                                model.unpairCompanion()
                                companionStatusText = "Unpaired"
                            }
                        }
                    } else {
                        Text("Pair with Sussurro on macOS (Settings -> Companion & Sync) for ~15–30 ms Metal 4 GPU inference from iPhone.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    TextField("Paste Pairing JSON Payload", text: $pairingJSONInput, axis: .vertical)
                        .lineLimit(2...4)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button("Pair with Mac") {
                        Task {
                            companionStatusText = await model.pairCompanion(jsonPayload: pairingJSONInput)
                        }
                    }
                    .disabled(CompanionPairingPayload.decode(from: pairingJSONInput) == nil)

                    Button(isScanning ? "Scanning Bonjour…" : "Scan Local Network (_sussurro._tcp)") {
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

                    LabeledContent("Companion Status", value: companionStatusText)
                }

                Section("iCloud Sync") {
                    Toggle("Sync History & Dictionary", isOn: $model.iCloudSyncEnabled)
                    LabeledContent("Status", value: model.cloudSyncStatus.label)
                    Button("Sync Now") {
                        Task { await model.syncWithICloud() }
                    }
                    .disabled(!model.iCloudSyncEnabled)
                }

                Section("Replacement Dictionary") {
                    HStack {
                        TextField("Heard as", text: $newFind)
                        TextField("Replace with", text: $newReplace)
                        Button("Add") {
                            let f = newFind.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !f.isEmpty else { return }
                            model.addReplacementRule(find: f, replace: newReplace)
                            newFind = ""
                            newReplace = ""
                        }
                        .disabled(newFind.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    ForEach(model.replacementRules) { rule in
                        HStack {
                            Text(rule.find)
                            Image(systemName: "arrow.right")
                                .foregroundStyle(.secondary)
                            Text(rule.replace)
                            Spacer()
                            Button(role: .destructive) {
                                model.removeReplacementRule(id: rule.id)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
            .navigationTitle("Companion & Sync")
        }
    }
}
