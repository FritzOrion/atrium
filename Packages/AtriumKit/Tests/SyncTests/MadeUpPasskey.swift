import CryptoKit
import Foundation
import Persistence
import Synchronization

@testable import Sync

/// Stands in for the owner's passkey and Apple's sheet: it makes the same bytes (`server/sync/test/passkey.ts` does too).
struct MadeUpPasskey: Sendable {
    /// The host that the service on this Mac gives itself.
    static let host = "sync.example.com"
    let id = Data((0..<20).map { _ in UInt8.random(in: .min ... .max) })
    private let key = P256.Signing.PrivateKey()

    /// The owner is there, and was recognized. iCloud Keychain syncs the passkey.
    private static let usual: UInt8 = 0x01 | 0x04 | 0x18
    private static let holdsKey: UInt8 = 0x40

    func made(signing challenge: Data) -> MadePasskey {
        // The public key in CBOR: a P-256 key for ES256, then both halves of its point.
        let point = key.publicKey.rawRepresentation
        let publicKey: [Data] = [
            Data([0xa5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21, 0x58, 0x20]), point.prefix(32),
            Data([0x22, 0x58, 0x20]), point.suffix(32),
        ]
        let credential: [Data] = [Data(count: 16), Data([0, UInt8(id.count)]), id] + publicKey
        let data = Data(([Self.data(Self.usual | Self.holdsKey)] + credential).joined())
        // { "fmt": "none", "attStmt": {}, "authData": data }, also in CBOR.
        let parts: [Data] = [
            Data([0xa3, 0x63]), Data("fmt".utf8), Data([0x64]), Data("none".utf8), Data([0x67]), Data("attStmt".utf8),
            Data([0xa0, 0x68]), Data("authData".utf8), Data([0x58, UInt8(data.count)]), data,
        ]
        let attestation = Data(parts.joined())
        return MadePasskey(id: id, clientData: Self.clientData("create", challenge), attestation: attestation)
    }

    func used(signing challenge: Data) throws -> UsedPasskey {
        let clientData = Self.clientData("get", challenge)
        let data = Self.data(Self.usual)
        let signature = try key.signature(for: data + Data(SHA256.hash(data: clientData)))
        return UsedPasskey(
            id: id, clientData: clientData, authenticatorData: data, signature: signature.derRepresentation)
    }

    /// The host, how the owner was recognized, and a count of uses that stays 0.
    private static func data(_ flags: UInt8) -> Data {
        Data(SHA256.hash(data: Data(host.utf8))) + Data([flags]) + Data(count: 4)
    }

    private static func clientData(_ type: String, _ challenge: Data) -> Data {
        Data(#"{"type":"webauthn.\#(type)","challenge":"\#(challenge.base64URL)","origin":"https://\#(host)"}"#.utf8)
    }
}

/// The owner's iCloud Keychain, with the sheet that asks for a passkey in it.
final class MadeUpPasskeys: Passkeys {
    private struct State {
        /// One for each account. A new one takes the place of the last.
        var held: [Data: MadeUpPasskey] = [:]
        var problem: PasskeyProblem?
        var count = 0
    }

    private nonisolated let state: Mutex<State>
    /// What happens while the sheet is open.
    var whileOpen: (@MainActor () -> Void)?

    nonisolated init(holding passkeys: [MadeUpPasskey] = []) {
        state = Mutex(State(held: Dictionary(uniqueKeysWithValues: passkeys.map { ($0.id, $0) })))
    }

    /// How often the owner had a sheet to answer.
    nonisolated var count: Int { state.withLock { $0.count } }

    /// The passkey with this ID, unless iCloud Keychain doesn't hold it.
    nonisolated subscript(id: Data) -> MadeUpPasskey? {
        state.withLock { $0.held.values.first { $0.id == id } }
    }

    /// The owner deletes them all in the Passwords app.
    nonisolated func empty() {
        state.withLock { $0.held = [:] }
    }

    /// Makes every sheet end this way, or work again with `nil`.
    nonisolated func fail(with problem: PasskeyProblem?) {
        state.withLock { $0.problem = problem }
    }

    func make(for host: String, user: Data, signing challenge: Data) async throws(PasskeyProblem) -> MadePasskey {
        try show()
        let passkey = MadeUpPasskey()
        state.withLock { $0.held[user] = passkey }
        return passkey.made(signing: challenge)
    }

    func use(_ passkey: Data, for host: String, signing challenge: Data) async throws(PasskeyProblem) -> UsedPasskey {
        try show()
        guard let used = try? self[passkey]?.used(signing: challenge) else { throw .failed }
        return used
    }

    private func show() throws(PasskeyProblem) {
        state.withLock { $0.count += 1 }
        whileOpen?()
        if let problem = state.withLock({ $0.problem }) { throw problem }
    }
}

/// The first time that the owner has a sheet to answer, something else happens before they do.
struct SlowSheet: Passkeys {
    let passkeys: MadeUpPasskeys
    let meanwhile: @MainActor @Sendable () async -> Void
    private let sheets = Counter()

    nonisolated init(passkeys: MadeUpPasskeys, meanwhile: @escaping @MainActor @Sendable () async -> Void) {
        (self.passkeys, self.meanwhile) = (passkeys, meanwhile)
    }

    func make(for host: String, user: Data, signing challenge: Data) async throws(PasskeyProblem) -> MadePasskey {
        if sheets.next() == 1 { await meanwhile() }
        return try await passkeys.make(for: host, user: user, signing: challenge)
    }

    func use(_ passkey: Data, for host: String, signing challenge: Data) async throws(PasskeyProblem) -> UsedPasskey {
        if sheets.next() == 1 { await meanwhile() }
        return try await passkeys.use(passkey, for: host, signing: challenge)
    }
}

/// A device with one passkey, which it uses whichever the service asks for.
struct Thief: Passkeys {
    let passkey: MadeUpPasskey

    func make(for host: String, user: Data, signing challenge: Data) async throws(PasskeyProblem) -> MadePasskey {
        throw .failed
    }

    func use(_ passkey: Data, for host: String, signing challenge: Data) async throws(PasskeyProblem) -> UsedPasskey {
        guard let used = try? self.passkey.used(signing: challenge) else { throw .failed }
        return used
    }
}
