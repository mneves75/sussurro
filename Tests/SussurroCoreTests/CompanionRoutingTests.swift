import Foundation
import Testing
@testable import SussurroCore

/// Drives the real `CompanionSessionController` and checks every step it takes against `Specs/CompanionRouting.tla`.
struct CompanionRoutingTests {
    private struct Observation: Encodable {
        struct State: Encodable {
            var paired: String, consent: Bool, preference: String, synced: String
            /// Known only when nothing is waiting to reach the client.
            var client: String?
        }
        var action: String?
        var state: State
    }

    private struct KeychainRefused: Error {}

    /// A controller with a scripted Mac and Keychain that logs each step as it happens.
    @MainActor private final class Session {
        let client: CompanionClient
        private(set) var controller: CompanionSessionController!
        private(set) var trace: [Observation] = []
        private var operations: [Task<Void, Never>] = []
        /// The user's action under way. A step without one is a finished configuration.
        private var action = "FinishSync"
        private var keychainRefuses = false

        init(paired mac: String?, consent: Bool = true, preference: CompanionEnginePreference = .auto) {
            let record = mac.map(Self.record)
            client = CompanionClient(record: consent && preference != .localOnly ? record : nil)
            controller = CompanionSessionController(
                client: client, initialRecord: record, hasConfirmedConsent: consent, initialPreference: preference,
                saveRecord: { [unowned self] _ in
                    guard keychainRefuses else { return }
                    log("PairFails")
                    throw KeychainRefused()
                },
                deleteRecord: { [unowned self] in
                    if keychainRefuses { throw KeychainRefused() }
                },
                pairAction: { payload, _ in
                    for _ in 0..<payload.port { await Task.yield() }
                    return Self.record(payload.host)
                }
            )
            log(nil)
            controller.onStateChange = { [unowned self] in
                log(action)
                action = "FinishSync"
            }
        }

        nonisolated static func record(_ mac: String) -> CompanionPairingRecord {
            CompanionPairingRecord(host: mac, port: 7443, certSHA256: String(repeating: "a", count: 64), bearerToken: "token", serverName: mac)
        }

        private func log(_ action: String?, client: String? = nil) {
            trace.append(Observation(action: action, state: .init(
                paired: controller.pairedRecord?.host ?? "none", consent: controller.hasConfirmedConsent,
                preference: controller.preference.rawValue, synced: controller.syncedRecord?.host ?? "none", client: client
            )))
        }

        func pair(with mac: String, replyAfter yields: UInt16 = 0) async {
            action = "StartPair"
            _ = await controller.pair(
                payload: CompanionPairingPayload(host: mac, port: yields, certSHA256: String(repeating: "a", count: 64), pairingToken: "", deviceName: mac),
                clientDeviceName: "iPhone", onBeforeConfigure: { [unowned self] in log("PairSucceeds") }
            )
        }

        func run(steps: Int, seed: UInt64) async {
            var rng = SplitMix64(seed: seed)
            for _ in 0..<steps {
                keychainRefuses = rng.nextInt(4) == 0
                switch rng.nextInt(8) {
                case 0, 1:
                    let mac = ["A", "B"][rng.nextInt(2)], yields = UInt16(rng.nextInt(20))
                    operations.append(Task { await pair(with: mac, replyAfter: yields) })
                case 2:
                    operations.append(Task { _ = await controller.confirmExisting { self.log("Confirm") } })
                case 3:
                    action = "Unpair"
                    controller.unpair()
                case 4, 5:
                    let choice = CompanionEnginePreference.allCases[rng.nextInt(3)]
                    guard choice != controller.preference else { continue }
                    action = "SetPreference"
                    controller.setPreference(choice)
                default:
                    for _ in 0..<rng.nextInt(40) { await Task.yield() }
                }
            }
            for operation in operations { await operation.value }
            await controller.waitForSync()
            log(nil, client: await client.configuredRecord?.host ?? "none")
        }
    }

    @MainActor @Test func pairingAgainAfterAnUnpairUsesTheMac() async {
        let session = Session(paired: "A")
        #expect(session.controller.unpair())
        #expect(!session.controller.canRoute())
        await session.pair(with: "B")
        #expect(session.controller.canRoute())
        #expect(await session.client.configuredRecord?.host == "B")
    }

    @Test(arguments: 1...12 as ClosedRange<UInt64>)
    func everyStepOfTheRealControllerIsInTheModel(seed: UInt64) async throws {
        let session = await Session(
            paired: [nil, "A", "B"][Int(seed % 3)], consent: seed % 2 == 0,
            preference: CompanionEnginePreference.allCases[Int(seed / 3 % 3)]
        )
        await session.run(steps: 100, seed: seed)
        // Only the controller needs the main actor. Waiting for Everystate there delays paste receipts.
        let trace = await session.trace
        #expect(Set(trace.compactMap(\.action)).count > 4, "the run took too few kinds of steps")
        try checkTraceConformance(trace, specName: "CompanionRouting", options: ["-stutter", "-noconstraints"])
    }

    /// Negative control: up to 0.9.2 an unpair also switched the preference to local only.
    @Test func theModelRejectsAnUnpairThatChangesThePreference() throws {
        func unpaired(preference: String) -> [Observation] {
            [Observation(state: .init(paired: "A", consent: true, preference: "auto", synced: "A", client: "A")),
             Observation(action: "Unpair", state: .init(paired: "none", consent: false, preference: preference, synced: "none"))]
        }
        try checkTraceConformance(unpaired(preference: "auto"), specName: "CompanionRouting")
        try checkTraceRejected(unpaired(preference: "localOnly"), specName: "CompanionRouting")
    }
}
