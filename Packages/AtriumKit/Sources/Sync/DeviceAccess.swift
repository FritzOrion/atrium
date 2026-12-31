import Core
import CryptoKit
import Foundation
import Persistence
import Sealing

#if canImport(UIKit)
import UIKit
#endif

/// How this device gets in to the owner's sync service and out again, and which devices are in (`server/sync/README.md`,
/// "Getting in"). `SyncModel` hears of every change, so a sync starts as soon as the device is in.
public struct DeviceAccess: Sendable {
    let connection: ServiceConnection
    let login: DeviceLogin
    let passkeys: any Passkeys
    let kind: DeviceKind

    // MARK: - Getting in

    /// Makes the owner's passkey with a setup code, in place of any other, and signs this device in.
    public func setUp(with code: SetupCode) async throws(SignInProblem) {
        try await getIn("v1/set-up", with: code) { challenge, _ async throws(PasskeyProblem) in
            let user = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            return try await passkeys.make(for: connection.host, user: user, signing: challenge)
        }
    }

    /// Signs this device in with the owner's passkey.
    public func signIn() async throws(SignInProblem) {
        try await getIn("v1/sign-in") { challenge, passkey async throws(PasskeyProblem) in
            guard let passkey else { throw .failed }
            return try await passkeys.use(passkey, for: connection.host, signing: challenge)
        }
    }

    private func getIn(
        _ path: String, with code: SetupCode? = nil,
        passkey: (_ challenge: Data, _ passkey: Data?) async throws(PasskeyProblem) -> some Encodable
    ) async throws(SignInProblem) {
        do {
            // The second time is for a challenge that ended before the owner was done, or a key that was removed.
            for _ in 1...2 where try await tryToGetIn(path, code, passkey) { return }
            throw SignInProblem.tookTooLong
        } catch {
            throw SignInProblem(error)
        }
    }

    /// - Returns: Whether the device is in. If it isn't, it's worth another try.
    private func tryToGetIn(
        _ path: String, _ code: SetupCode?, _ passkey: (Data, Data?) async throws(PasskeyProblem) -> some Encodable
    ) async throws -> Bool {
        let key = try login.keyToTry()
        do {
            // The service checks a code here, before the owner makes a passkey for it. It also says if the device is in already,
            // because the answer to its last try can have been lost.
            let answer = try await ask(
                "v1/challenge", ["device": key.id, "code": code?.text].compactMapValues(\.self), for: Challenge.self)
            guard case .toSign(let challenge, let passkeyID) = answer else { return try login.signIn(with: key) }
            let request = Request(
                challenge: challenge, code: code?.text, device: .init(key: key.publicKey, kind: kind),
                passkey: try await passkey(Self.toSign(challenge, key, kind), passkeyID))
            // An answer that names another device isn't about this one.
            guard try await ask(path, request, for: Entry.self).device == key.id else { throw Refusal.failed }
            return try login.signIn(with: key)
        } catch Refusal.tooLate {
            return false
        } catch Refusal.signedOut(let reason) {
            login.signOut(key, reason ?? .removed)
            return false
        }
    }

    /// Asks as nobody. If no answer comes, it sends the same request once more, which changes nothing if the first arrived.
    private func ask<Answer: Decodable>(
        _ path: String, _ request: some Encodable, for answer: Answer.Type
    ) async throws -> Answer {
        let body = try JSONEncoder.forService.encode(request)
        let reply: Data
        do {
            reply = try await connection.post(path, body)
        } catch Refusal.cantConnect {
            reply = try await connection.post(path, body)
        }
        return try read(answer, from: reply)
    }

    private func read<Answer: Decodable>(_ answer: Answer.Type, from reply: Data) throws(Refusal) -> Answer {
        do {
            return try JSONDecoder().decode(answer, from: reply)
        } catch {
            Log.sync.error("The sync service broke the contract for signing in")
            throw .failed
        }
    }

    /// What the passkey signs. It holds this device's key, so what it signed is good for no other.
    private static func toSign(_ challenge: String, _ key: DeviceKey, _ kind: DeviceKind) -> Data {
        let lines = ["atrium-sign-in-v1", challenge, key.publicKey, kind.rawValue]
        return Data(SHA256.hash(data: Data(lines.joined(separator: "\n").utf8)))
    }

    // MARK: - The devices that are in

    /// The devices that are signed in, in the order they signed in.
    public func devices() async throws(SyncProblem) -> [SignedInDevice] {
        try await devices(removing: nil)
    }

    /// Removes another device. The service refuses it from then on, and what's on it stays there.
    ///
    /// - Returns: The devices that are left.
    public func remove(_ device: SignedInDevice) async throws(SyncProblem) -> [SignedInDevice] {
        try await devices(removing: device.id)
    }

    /// Signs this device out. What's on it stays, and what it hasn't sent waits until it signs in again.
    public func signOut() async throws(SyncProblem) {
        let current: Login
        do throws(KeyStoreError) {
            current = try login.read()
        } catch {
            Log.sync.error("Atrium can't read whether it's signed in: \(error, privacy: .public)")
            throw .failed
        }
        guard case .signedIn(let key) = current else { return }
        do throws(SyncProblem) {
            _ = try await devices(removing: key.id)
        } catch {
            // It was out already, such as when the answer to an earlier try was lost. The service said who did that.
            guard error == .signedOut else { throw error }
            return
        }
        login.signOut(key, .byOwner)
    }

    private func devices(removing id: String?) async throws(SyncProblem) -> [SignedInDevice] {
        let request = ["remove": id].compactMapValues(\.self)
        guard let body = try? JSONEncoder.forService.encode(request) else { throw .failed }
        let reply = try await SyncService(connection, login: login).post("v1/devices", body)
        do throws(Refusal) {
            return try read(DeviceList.self, from: reply).devices
        } catch {
            throw SyncProblem(error)
        }
    }
}

/// Why a device couldn't sign in. Nothing on it changed, and the owner can try again.
public enum SignInProblem: Error, Equatable, Sendable {
    /// The owner closed Apple's sheet.
    case cancelled
    case cantConnect
    /// The setup code is unknown, used or over an hour old.
    case wrongCode
    /// The passkey isn't the one that the service takes, such as when a setup code replaced it while the sheet was up.
    case wrongPasskey
    /// The service has no passkey yet, so this device needs a setup code.
    case notSetUp
    /// The owner took over five minutes with Apple's sheet, twice.
    case tookTooLong
    /// Something in Atrium or the service needs fixing. The log says what.
    case failed

    init(_ error: any Error) {
        self =
            switch error {
            case let problem as SignInProblem: problem
            case PasskeyProblem.cancelled: .cancelled
            case Refusal.cantConnect: .cantConnect
            case Refusal.wrongCode: .wrongCode
            case Refusal.wrongPasskey: .wrongPasskey
            case Refusal.notSetUp: .notSetUp
            default: .failed
            }
        if let error = error as? KeyStoreError {
            Log.sync.error("This device's key can't be made or kept: \(error, privacy: .public)")
        }
    }
}

/// A code from the owner's Mac, which makes the first passkey or replaces it. It works on one device, for an hour.
public struct SetupCode: Equatable, Sendable {
    /// As the service takes it: 16 letters and digits, in capitals.
    let text: String

    /// Reads a code as the owner typed it, with the forgiving rules of a recovery code.
    ///
    /// - Returns: `nil` if it can't be one.
    public init?(typed text: String) {
        guard let characters = try? RecoveryCode.characters(typed: text), characters.count == 16 else { return nil }
        self.text = characters
    }
}

/// What the service knows about a device besides its key. A device's name isn't sent, because it often holds its owner's.
public enum DeviceKind: String, Codable, Sendable {
    case mac, iphone, ipad

    @MainActor public static var current: DeviceKind {
        #if os(macOS)
        .mac
        #else
        UIDevice.current.userInterfaceIdiom == .pad ? .ipad : .iphone
        #endif
    }
}

/// A device that's signed in to the owner's sync service.
public struct SignedInDevice: Identifiable, Equatable, Sendable {
    public let id: String
    public let kind: DeviceKind
    public let signedInAt: Date
    /// When it last asked for something, or up to ten minutes before that.
    public let seenAt: Date
    /// Whether it's the one that asked for the list.
    public let isThis: Bool
}

// MARK: - Messages

/// A request to `/v1/set-up`, which has a code, or to `/v1/sign-in`.
private struct Request<Passkey: Encodable>: Encodable {
    let challenge: String
    let code: String?
    let device: Device
    let passkey: Passkey

    struct Device: Encodable {
        let key: String
        let kind: DeviceKind
    }
}

private enum Challenge: Decodable {
    /// What the passkey signs, and the ID of the one that counts, unless the device said a code.
    case toSign(String, passkey: Data?)
    /// The device that asked is in. If it said a code, that code did its work there.
    case done

    private enum CodingKeys: CodingKey {
        case challenge, passkey, done
    }

    init(from decoder: any Decoder) throws {
        let answer = try decoder.container(keyedBy: CodingKeys.self)
        if try answer.decodeIfPresent(Bool.self, forKey: .done) == true {
            self = .done
            return
        }
        let text = try answer.decode(String.self, forKey: .challenge)
        guard text.wholeMatch(of: /[0-9]{13}\.[0-9a-f]{32}\.[0-9a-f]{64}/) != nil else {
            throw DecodingError.brokenRule(in: decoder)
        }
        let passkey = try answer.decodeIfPresent(String.self, forKey: .passkey)
        let id = passkey.flatMap { Data(base64URL: $0) }
        guard (id == nil) == (passkey == nil), id?.isEmpty != true else { throw DecodingError.brokenRule(in: decoder) }
        self = .toSign(text, passkey: id)
    }
}

private struct Entry: Decodable {
    let device: String
}

private struct DeviceList: Decodable {
    let devices: [SignedInDevice]
}

extension SignedInDevice: Decodable {
    private enum CodingKeys: CodingKey {
        case id, kind, signedInAt, seenAt, isThis
    }

    public init(from decoder: any Decoder) throws {
        let device = try decoder.container(keyedBy: CodingKeys.self)
        func date(_ key: CodingKeys) throws -> Date {
            Date(timeIntervalSince1970: Double(try device.decode(Int.self, forKey: key)) / 1000)
        }
        id = try device.decode(String.self, forKey: .id)
        guard id.wholeMatch(of: /[0-9a-f]{64}/) != nil else { throw DecodingError.brokenRule(in: decoder) }
        kind = try device.decode(DeviceKind.self, forKey: .kind)
        (signedInAt, seenAt) = (try date(.signedInAt), try date(.seenAt))
        isThis = try device.decode(Bool.self, forKey: .isThis)
    }
}
