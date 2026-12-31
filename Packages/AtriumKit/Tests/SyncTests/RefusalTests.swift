import Foundation
import Synchronization
import Testing

@testable import Persistence
@testable import Sync

/// What a device makes of an answer other than 200. These run in plain `make test`, without the service.
@Suite("What the service says instead of an answer")
struct RefusalTests {
    static let now = Date(timeIntervalSince1970: 1_798_000_000)

    /// A status, a body, what it means to a device that's getting in, and to one that syncs.
    struct Case: CustomTestStringConvertible {
        let status: Int
        let body: String
        let refusal: Refusal
        let problem: SyncProblem

        init(_ status: Int, _ body: String, _ refusal: Refusal = .failed, _ problem: SyncProblem = .failed) {
            (self.status, self.body, self.refusal, self.problem) = (status, body, refusal, problem)
        }

        var testDescription: String { "\(status) \(body)" }
    }

    /// Every error in the contract (`server/sync/README.md`, "Errors").
    static let contract: [Case] =
        [
            Case(401, #"{"error":"signedOut"}"#, .signedOut, .signedOut),
            Case(401, #"{"error":"wrongSignature"}"#),
            Case(401, badClock(ahead: 660), .clockWrong(by: 660), .clockWrong(by: 660)),
            Case(401, badClock(ahead: -90_000), .clockWrong(by: -90_000), .clockWrong(by: -90_000)),
            Case(403, #"{"error":"wrongCode"}"#, .wrongCode),
            Case(403, #"{"error":"wrongPasskey"}"#, .wrongPasskey),
            Case(409, #"{"error":"notSetUp"}"#, .notSetUp),
            Case(410, #"{"error":"tooLate"}"#, .tooLate),
            Case(413, #"{"error":"tooLarge"}"#),
            Case(500, #"{"error":"failed"}"#, .cantConnect, .cantConnect),
            Case(503, #"{"error":"notReady"}"#, .cantConnect, .cantConnect),
        ]
        + [(404, "notFound"), (405, "postOnly"), (405, "getOnly"), (415, "jsonOnly")]
        .map { Case($0.0, #"{"error":"\#($0.1)"}"#) }
        + [
            "badJSON", "badRequest", "repeatedItem", "repeatedField", "badEpoch", "badMark", "badSince", "badLimit",
            "badEdits", "badErases", "badFields", "badRemove", "badTable", "badID", "badColumn", "badTime", "badValue",
            "badBase", "badSeen", "badSignature", "badChallenge", "badCode", "badDevice", "badKey", "badKind",
            "badPasskey", "badCopy",
        ].map { Case(400, #"{"error":"\#($0)"}"#) }

    /// Someone else answered, such as a hotel's network, or the service said something that the contract doesn't have.
    static let strangers: [Case] =
        [
            "", "null", "[]", "signedOut", #""signedOut""#, "<!doctype html><title>Sign in</title>", #"{"error":null}"#,
            #"{"error":"SignedOut"}"#, #"{"error":"unauthorized","message":"signedOut"}"#, #"{"error":["signedOut"]}"#,
            #"{"code":"signedOut"}"#, #"{"error":"badClock"}"#, #"{"error":"badClock","now":"soon"}"#,
            #"{"error":"wrongCode"}"#,
        ].map { Case(401, $0) }
        + [204, 302, 403, 404, 407].map { Case($0, #"{"error":"signedOut"}"#) }
        + [Case(511, #"{"error":"signedOut"}"#, .cantConnect, .cantConnect)]
        // The request was on its way for so long that the clocks agree again.
        + [0, -600].map { Case(401, badClock(ahead: $0), .cantConnect, .cantConnect) }

    static func badClock(ahead: TimeInterval) -> String {
        #"{"error":"badClock","now":\#((now - ahead).milliseconds)}"#
    }

    @Test(
        "Each one means what the contract says, and only the service can sign a device out",
        arguments: contract + strangers)
    func meaning(of answer: Case) async throws {
        let login = DeviceLogin(store: InMemoryLoginStore())
        let key = try login.keyToSignIn()
        try login.signIn(with: key)
        let connection = ServiceConnection(host: MadeUpPasskey.host, now: { Self.now }) { _, _, _ in
            .init(status: answer.status, body: Data(answer.body.utf8))
        }
        await #expect(throws: answer.refusal) { try await connection.post("v1/sync", Data()) }
        await #expect(throws: answer.problem) {
            try await SyncService(connection, login: login).post("v1/sync", Data())
        }
        #expect(login.signedOut == (answer.problem == .signedOut ? .removed : nil))
        #expect(try login.read() == (answer.problem == .signedOut ? .signedOut(.removed, tried: nil) : .signedIn(key)))
    }

    @Test("An answer that comes late, about a key from before, doesn't sign out the new one")
    func lateAnswer() async throws {
        let login = DeviceLogin(store: InMemoryLoginStore())
        try login.signIn(with: login.keyToSignIn())
        let newKey = DeviceKey.newInMemory()
        let connection = ServiceConnection(host: MadeUpPasskey.host, now: { Self.now }) { _, _, _ in
            // Meanwhile the owner signed out, and in again.
            try? login.signIn(with: newKey)
            return .init(status: 401, body: Data(#"{"error":"signedOut"}"#.utf8))
        }
        await #expect(throws: SyncProblem.signedOut) {
            try await SyncService(connection, login: login).post("v1/sync", Data())
        }
        #expect(try login.read() == .signedIn(newKey))
    }

    @Test("A login that can't be read is a problem to fix, not a sign-out, and is read again the next time")
    func unreadable() async throws {
        let store = InMemoryLoginStore()
        try store.save(.signedIn(.newInMemory()))
        store.fail(with: .locked)
        let login = DeviceLogin(store: store)
        let requests = Counter()
        let connection = ServiceConnection(host: MadeUpPasskey.host, now: { Self.now }) { _, _, authorization in
            #expect(authorization != nil)
            return .init(status: requests.next() == 1 ? 200 : 500, body: Data())
        }
        let service = SyncService(connection, login: login)
        await #expect(throws: SyncProblem.failed) { try await service.post("v1/sync", Data()) }
        // Nor does signing out seem to work when it can't.
        let access = DeviceAccess(connection: connection, login: login, passkeys: MadeUpPasskeys(), kind: .iphone)
        await #expect(throws: SyncProblem.failed) { try await access.signOut() }
        #expect(requests.value == 0)
        #expect(login.signedOut == nil)
        store.fail(with: nil)
        _ = try await service.post("v1/sync", Data())
        #expect(requests.value == 1)
    }
}

/// Getting in, with made-up answers. What the service really answers is in `SignInCases`.
@Suite("Getting in when something is wrong")
struct SignInTests {
    typealias Reply = ServiceConnection.Reply
    static let challenge =
        #"{"challenge":"1798000000000.\#(String(repeating: "a", count: 32)).\#(String(repeating: "b", count: 64))"}"#
    let store = InMemoryLoginStore()
    let passkeys = MadeUpPasskeys()

    init() {
        passkeys.passkey = MadeUpPasskey()
    }

    /// A device that gets `answer` for each request, or no answer if that's `nil`.
    func access(_ answer: @escaping @Sendable (_ path: String, _ body: Data) -> Reply?) -> DeviceAccess {
        let connection = ServiceConnection(host: MadeUpPasskey.host, now: { RefusalTests.now }) {
            path, body, _ async throws(ServiceConnection.Unreachable) in
            guard let reply = answer(path, body) else { throw ServiceConnection.Unreachable() }
            return reply
        }
        return DeviceAccess(connection: connection, login: DeviceLogin(store: store), passkeys: passkeys, kind: .iphone)
    }

    static func ok(_ body: String) -> Reply { Reply(status: 200, body: Data(body.utf8)) }

    /// The ID of the device that asks.
    static func device(in body: Data) -> String {
        struct Request: Decodable {
            let device: Device
            struct Device: Decodable { let key: String }
        }
        let key = (try? JSONDecoder().decode(Request.self, from: body))?.device.key ?? ""
        let base64 = key.replacing("-", with: "+").replacing("_", with: "/") + "="
        return DeviceKey.id(of: Data(base64Encoded: base64) ?? Data())
    }

    @Test(
        "The owner sees no sheet for a challenge that isn't one",
        arguments: [
            "", "<!doctype html>", "{}", #"{"challenge":""}"#, #"{"challenge":"sign this"}"#, #"{"challenge":5}"#,
        ])
    func badChallenge(body: String) async throws {
        let access = access { _, _ in Self.ok(body) }
        await #expect(throws: SignInProblem.failed) { try await access.signIn() }
        #expect(passkeys.count == 0)
        #expect(access.login.signedOut == .neverSignedIn)
    }

    @Test(
        "An answer that isn't about this device doesn't let it in",
        arguments: [
            "", "{}", #"{"device":""}"#, #"{"device":"\#(String(repeating: "0", count: 64))"}"#,
        ])
    func otherDevice(body: String) async throws {
        let access = access { path, _ in Self.ok(path == "v1/challenge" ? Self.challenge : body) }
        await #expect(throws: SignInProblem.failed) { try await access.signIn() }
        #expect(access.login.signedOut == .neverSignedIn)
    }

    @Test("A sign-in that can't be saved isn't one, and the next try finds that the device is in")
    func cantSave() async throws {
        let signedIn = Mutex<[String]>([])
        let access = access { [store] path, body in
            if path == "v1/challenge" { return Self.ok(Self.challenge) }
            if path == "v1/devices" { return Self.ok(Self.list(signedIn.withLock { $0[0] })) }
            store.fail(with: .failed(-1))
            let device = Self.device(in: body)
            signedIn.withLock { $0.append(device) }
            return Self.ok(#"{"device":"\#(device)"}"#)
        }
        await #expect(throws: SignInProblem.failed) { try await access.signIn() }
        #expect(access.login.signedOut == .neverSignedIn)
        store.fail(with: nil)
        try await access.signIn()
        #expect(access.login.signedOut == nil)
        #expect((passkeys.count, signedIn.withLock { $0.count }) == (1, 1))
    }

    @Test(
        "Only a list with this device in it says that an earlier try got it in",
        arguments: ["", "<!doctype html>", #"{"devices":[]}"#, list(String(repeating: "0", count: 64))])
    func notInTheList(list: String) async throws {
        let tried = DeviceKey.newInMemory()
        try store.save(.signedOut(.removed, tried: tried))
        let access = access { path, body in
            switch path {
            case "v1/devices": Self.ok(list)
            case "v1/challenge": Self.ok(Self.challenge)
            default: Self.ok(#"{"device":"\#(Self.device(in: body))"}"#)
            }
        }
        try await access.signIn()
        #expect(passkeys.count == 1)
        guard case .signedIn(let key) = try access.login.read() else {
            Issue.record("It isn't in")
            return
        }
        #expect(key != tried)
    }

    /// The service's answer to a device that's the only one in.
    static func list(_ id: String) -> String {
        #"{"devices":[{"id":"\#(id)","kind":"iphone","signedInAt":1,"seenAt":1,"isThis":true}]}"#
    }

    @Test("A key that can't be saved never reaches the service, or a lost answer would leave a stranger in the list")
    func cantSaveTry() async throws {
        let access = access { [store] path, _ in
            store.fail(with: .failed(-1))
            #expect(path == "v1/challenge")
            return Self.ok(Self.challenge)
        }
        await #expect(throws: SignInProblem.failed) { try await access.signIn() }
    }

    @Test("The device was removed just as it signed in, so it gets in with another key")
    func removedMeanwhile() async throws {
        let keys = Mutex<[String]>([])
        let removed = Reply(status: 401, body: Data(#"{"error":"signedOut"}"#.utf8))
        let access = access { path, body in
            if path == "v1/challenge" { return Self.ok(Self.challenge) }
            if path == "v1/devices" { return removed }
            let device = Self.device(in: body)
            let isFirst = keys.withLock { keys in
                keys.append(device)
                return keys.count == 1
            }
            return isFirst ? removed : Self.ok(#"{"device":"\#(device)"}"#)
        }
        try await access.signIn()
        #expect(access.login.signedOut == nil)
        #expect(Set(keys.withLock { $0 }).count == 2)
    }

    @Test(
        "A list of devices that breaks the contract isn't shown",
        arguments: [
            "", "{}", #"{"devices":[{}]}"#,
            #"{"devices":[{"id":"me","kind":"mac","signedInAt":1,"seenAt":1,"isThis":true}]}"#,
            #"{"devices":[{"id":"\#(String(repeating: "0", count: 64))","kind":"toaster","signedInAt":1,"seenAt":1,"isThis":true}]}"#,
        ])
    func badList(body: String) async throws {
        try store.save(.signedIn(.newInMemory()))
        let access = access { _, _ in Self.ok(body) }
        await #expect(throws: SyncProblem.failed) { try await access.devices() }
        #expect(access.login.signedOut == nil)
    }

    @Test("A setup code reads as the owner types it, and nothing else is one")
    func codes() throws {
        #expect(SetupCode(typed: " o123-4567 89ab\ncdef ")?.text == "0123456789ABCDEF")
        #expect(try #require(SetupCode(typed: "ilIL-0000-0000-0000")).text == "1111000000000000")
        for text in ["", "0123-4567-89AB-CDE", "0123-4567-89AB-CDEF-0", "U123-4567-89AB-CDEF"] {
            #expect(SetupCode(typed: text) == nil)
        }
    }
}
