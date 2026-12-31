import CryptoKit
import Foundation

/// The key that this device signs its requests to the sync service with (`server/sync/README.md`, "Signing a request"). In
/// the app its private half never leaves the Secure Enclave. Tests and demos use one in memory.
package struct DeviceKey: Equatable, Sendable {
    private enum Secret: Sendable {
        case inEnclave(SecureEnclave.P256.Signing.PrivateKey)
        case inMemory(P256.Signing.PrivateKey)
    }

    private let secret: Secret
    /// The public half as the service gets it: 65 bytes in base64url.
    package let publicKey: String
    /// What the service calls this device: the SHA-256 of those bytes, in hex. It never reaches a log.
    package let id: String

    private init(_ secret: Secret) {
        self.secret = secret
        let bytes =
            switch secret {
            case .inEnclave(let key): key.publicKey.x963Representation
            case .inMemory(let key): key.publicKey.x963Representation
            }
        publicKey = bytes.base64URL
        id = Self.id(of: bytes)
    }

    static func id(of publicKey: Data) -> String {
        SHA256.hash(data: publicKey).hex
    }

    /// A new key in the Secure Enclave. It signs from the device's first unlock on, so a sync in the background can too.
    static func newInEnclave() throws -> DeviceKey {
        guard
            let access = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly, .privateKeyUsage, nil)
        else { throw KeyStoreError.failed(errSecParam) }
        return DeviceKey(.inEnclave(try SecureEnclave.P256.Signing.PrivateKey(accessControl: access)))
    }

    static func newInMemory() -> DeviceKey {
        DeviceKey(.inMemory(P256.Signing.PrivateKey()))
    }

    /// The key that `handle` stands for, in this device's Secure Enclave.
    ///
    /// - Throws: If that key can't sign here, such as after the device was erased and restored from a backup. CryptoKit reads
    ///   such a handle without complaint.
    init(inEnclave handle: Data) throws {
        self.init(.inEnclave(try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: handle)))
        _ = try sign("")
    }

    init(inMemory handle: Data) throws {
        self.init(.inMemory(try P256.Signing.PrivateKey(rawRepresentation: handle)))
    }

    /// What to store to get the key back. Of a key in the Secure Enclave, only that Secure Enclave can read it.
    var handle: Data {
        switch secret {
        case .inEnclave(let key): key.dataRepresentation
        case .inMemory(let key): key.rawRepresentation
        }
    }

    /// The signature of `text`: ECDSA with SHA-256, as 64 bytes in base64url.
    package func sign(_ text: String) throws -> String {
        let data = Data(text.utf8)
        let signature =
            switch secret {
            case .inEnclave(let key): try key.signature(for: data)
            case .inMemory(let key): try key.signature(for: data)
            }
        return signature.rawRepresentation.base64URL
    }

    /// The same public half means the same key.
    package static func == (one: DeviceKey, other: DeviceKey) -> Bool {
        one.id == other.id
    }
}

extension Data {
    /// Base64 with `-` and `_`, and no padding, as the login writes its bytes.
    package var base64URL: String {
        base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
    }

    /// - Returns: `nil` if `text` isn't base64 of that kind.
    package init?(base64URL text: String) {
        guard text.wholeMatch(of: /[A-Za-z0-9_-]*/) != nil else { return nil }
        let padding = String(repeating: "=", count: (4 - text.count % 4) % 4)
        self.init(base64Encoded: text.replacing("-", with: "+").replacing("_", with: "/") + padding)
    }
}

extension Sequence<UInt8> {
    /// Two lowercase digits for each byte.
    package var hex: String {
        map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined()
    }
}
