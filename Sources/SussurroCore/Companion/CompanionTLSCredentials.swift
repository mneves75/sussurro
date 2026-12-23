#if os(macOS)
import CryptoKit
import Foundation
import Network
import Security

/// The key and self-signed certificate this Mac uses for the Companion. The pairing code carries the certificate's
/// SHA-256 fingerprint and the iPhone accepts nothing else, so its name, dates and serial number are never checked.
/// Both stay in memory, like the tokens of the paired devices.
struct CompanionTLSCredentials: Sendable {
    let certSHA256: String
    private let certificate: Data
    private let signer: P256.Signing.PrivateKey

    init() throws {
        signer = P256.Signing.PrivateKey()
        let ecdsaWithSHA256 = Self.der(0x30, Data([0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02]))
        let commonName = Self.der(0x30, Data([0x06, 0x03, 0x55, 0x04, 0x03]), Self.der(0x0C, Data("Sussurro".utf8)))
        let name = Self.der(0x30, Self.der(0x31, commonName))
        let validity = Self.der(
            0x30, Self.der(0x17, Data("260101000000Z".utf8)), Self.der(0x17, Data("491231235959Z".utf8))
        )
        let serialNumber = Self.der(0x02, Data([0x01]))
        let body = Self.der(
            0x30, serialNumber, ecdsaWithSHA256, name, validity, name, signer.publicKey.derRepresentation
        )
        let signature = try signer.signature(for: body).derRepresentation
        certificate = Self.der(0x30, body, ecdsaWithSHA256, Self.der(0x03, Data([0x00]), signature))
        certSHA256 = CompanionAuth.sha256Hex(of: certificate)
    }

    func makeIdentity() throws -> sec_identity_t {
        let attributes = [
            kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass: kSecAttrKeyClassPrivate,
        ] as CFDictionary
        guard let key = SecKeyCreateWithData(signer.x963Representation as CFData, attributes, nil),
              let leaf = SecCertificateCreateWithData(nil, certificate as CFData),
              let pair = SecIdentityCreate(nil, leaf, key),
              let identity = sec_identity_create(pair) else {
            throw CompanionServerError.tlsIdentityRequired
        }
        return identity
    }

    /// One DER element: tag, length, content.
    private static func der(_ tag: UInt8, _ parts: Data...) -> Data {
        let content = parts.reduce(Data(), +)
        let length: [UInt8] = switch content.count {
        case ..<0x80: [UInt8(content.count)]
        case ..<0x100: [0x81, UInt8(content.count)]
        default: [0x82, UInt8(content.count >> 8), UInt8(content.count & 0xFF)]
        }
        return Data([tag] + length) + content
    }
}
#endif
