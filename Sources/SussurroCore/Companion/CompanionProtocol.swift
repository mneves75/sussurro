import CryptoKit
import Foundation
import Security

public enum CompanionEnginePreference: String, Codable, CaseIterable, Sendable, Identifiable {
    case auto
    case companionOnly
    case localOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: "Auto (Mac Companion -> ANE -> Apple Speech)"
        case .companionOnly: "Mac Companion Only"
        case .localOnly: "Local On-Device Only"
        }
    }
}

public struct CompanionPairingPayload: Codable, Equatable, Sendable {
    public let host: String
    public let port: UInt16
    public let tailscaleHost: String?
    public let certSHA256: String?
    public let pairingToken: String
    public let deviceName: String

    public init(
        host: String,
        port: UInt16,
        tailscaleHost: String? = nil,
        certSHA256: String? = nil,
        pairingToken: String,
        deviceName: String
    ) {
        self.host = host
        self.port = port
        self.tailscaleHost = tailscaleHost
        self.certSHA256 = certSHA256
        self.pairingToken = pairingToken
        self.deviceName = deviceName
    }

    public func encodedJSONString() -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    public static func decode(from jsonString: String) -> CompanionPairingPayload? {
        guard let data = jsonString.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8) else {
            return nil
        }
        return try? JSONDecoder().decode(CompanionPairingPayload.self, from: data)
    }
}

public struct CompanionPairingRecord: Codable, Equatable, Sendable {
    public let host: String
    public let port: UInt16
    public let tailscaleHost: String?
    public let certSHA256: String?
    public let bearerToken: String
    public let serverName: String
    public let useTLS: Bool
    public let pairedAt: Date

    public init(
        host: String,
        port: UInt16,
        tailscaleHost: String? = nil,
        certSHA256: String? = nil,
        bearerToken: String,
        serverName: String,
        useTLS: Bool,
        pairedAt: Date = Date()
    ) {
        self.host = host
        self.port = port
        self.tailscaleHost = tailscaleHost
        self.certSHA256 = certSHA256
        self.bearerToken = bearerToken
        self.serverName = serverName
        self.useTLS = useTLS
        self.pairedAt = pairedAt
    }
}

public struct CompanionPairRequest: Codable, Equatable, Sendable {
    public let pairingToken: String
    public let clientDeviceName: String

    public init(pairingToken: String, clientDeviceName: String) {
        self.pairingToken = pairingToken
        self.clientDeviceName = clientDeviceName
    }
}

public struct CompanionPairResponse: Codable, Equatable, Sendable {
    public let bearerToken: String
    public let serverName: String

    public init(bearerToken: String, serverName: String) {
        self.bearerToken = bearerToken
        self.serverName = serverName
    }
}

public struct CompanionHealthResponse: Codable, Equatable, Sendable {
    public let status: String
    public let serverName: String
    public let engineReady: Bool

    public init(status: String, serverName: String, engineReady: Bool) {
        self.status = status
        self.serverName = serverName
        self.engineReady = engineReady
    }
}

public struct CompanionTranscribeRequest: Codable, Sendable {
    public let pcmFloat32Base64: String
    public let language: SupportedLanguage
    public let mode: TranscriptMode
    public let timestamps: Bool
    public let quantization: QuantizationMode
    public let encoder: EncoderPreference

    public init(
        samples: [Float],
        language: SupportedLanguage,
        mode: TranscriptMode,
        timestamps: Bool,
        quantization: QuantizationMode,
        encoder: EncoderPreference
    ) {
        let data = samples.withUnsafeBytes { Data($0) }
        self.pcmFloat32Base64 = data.base64EncodedString()
        self.language = language
        self.mode = mode
        self.timestamps = timestamps
        self.quantization = quantization
        self.encoder = encoder
    }

    public func decodedSamples() -> [Float]? {
        guard let data = Data(base64Encoded: pcmFloat32Base64),
              data.count % MemoryLayout<Float>.size == 0 else {
            return nil
        }
        let count = data.count / MemoryLayout<Float>.size
        var samples = [Float](repeating: 0, count: count)
        _ = samples.withUnsafeMutableBytes { data.copyBytes(to: $0, count: data.count) }
        return samples
    }
}

public struct CompanionTranscribeResponse: Codable, Sendable {
    public let result: TranscriptionResult
    public let serverName: String

    public init(result: TranscriptionResult, serverName: String) {
        self.result = result
        self.serverName = serverName
    }
}

public struct DiscoveredCompanionHost: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let host: String
    public let port: UInt16

    public init(name: String, host: String, port: UInt16) {
        self.id = "\(name)@\(host):\(port)"
        self.name = name
        self.host = host
        self.port = port
    }
}

public enum CompanionAuth {
    public static let bonjourServiceType = "_sussurro._tcp"

    public static func generateSecretToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// Constant-time token comparison via SHA-256 digests so comparison length/timing never leaks.
    public static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let d1 = Array(SHA256.hash(data: Data(lhs.utf8)))
        let d2 = Array(SHA256.hash(data: Data(rhs.utf8)))
        var diff: UInt8 = 0
        for i in 0..<d1.count {
            diff |= d1[i] ^ d2[i]
        }
        return diff == 0 && !lhs.isEmpty && !rhs.isEmpty
    }

    public static func sha256Hex(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// Keychain-backed storage for paired Mac Companion credentials (shared across host app & keyboard via access group or local keychain).
public struct CompanionKeychainStore: Sendable {
    public let service: String
    public let account: String

    public init(
        service: String = "dev.mneves.Sussurro.companion",
        account: String = "pairedMac"
    ) {
        self.service = service
        self.account = account
    }

    public func save(_ record: CompanionPairingRecord) throws {
        let data = try JSONEncoder().encode(record)
        try delete()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
            kSecValueData as String: data,
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }

    public func load() -> CompanionPairingRecord? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(CompanionPairingRecord.self, from: data)
    }

    public func delete() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
        }
    }
}
