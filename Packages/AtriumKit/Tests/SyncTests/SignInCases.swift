import CryptoKit
import Foundation
import Synchronization
import Testing

@testable import Persistence
@testable import Sync

/// Devices that sign in for themselves at the real service, as it is online. Nothing here signs for them.
@Suite("Getting in, and staying in", .needsService, .usesService)
struct SignInCases {
    let world = World()

    /// The Mac, which set sync up with a code. A second passes after each device, because the list is in the order they came.
    func mac() async throws -> Device {
        let mac = try world.device(signingInAs: .mac)
        try await mac.access.setUp(with: world.service.addCode(until: world.time + hour))
        world.wait(1)
        return mac
    }

    /// Another device, which signed in with the passkey.
    func device(_ kind: DeviceKind) async throws -> Device {
        let device = try world.device(signingInAs: kind)
        try await device.access.signIn()
        world.wait(1)
        return device
    }

    // MARK: - Getting in

    @Test("A Mac sets sync up with a code, an iPhone and an iPad sign in with its passkey, and all three match")
    func threeDevices() async throws {
        let mac = try world.device(signingInAs: .mac)
        #expect(await mac.sync() == .stopped(.signedOut))
        try await mac.add("notes", ["title": "typed on the Mac before it signed in"])
        try await mac.access.setUp(with: world.service.addCode(until: world.time + hour))
        let setUpAt = world.time
        world.wait(minute)
        let (phone, pad) = (try await device(.iphone), try await device(.ipad))
        try await phone.add("notes", ["title": "from the iPhone"])
        try await pad.add("notes", ["title": "from the iPad"])
        try await settle(mac, phone, pad)
        #expect(try await mac.count("notes") == 3)
        #expect(try await mac.contents() == phone.contents())
        #expect(try await mac.contents() == pad.contents())

        let list = try await phone.access.devices()
        #expect(list.map(\.kind) == [.mac, .iphone, .ipad])
        #expect(list.map(\.isThis) == [false, true, false])
        #expect(list.map(\.signedInAt) == [setUpAt, setUpAt + minute, setUpAt + minute + 1])
        #expect(Set(list.map(\.id)).count == 3)
    }

    /// What happens to the first requests of one kind on their way.
    enum Loss: CaseIterable {
        case request, answer, bothRequests, bothAnswers, answersAndRestart
    }

    @Test(
        "A request or an answer that gets lost costs the owner nothing but another try",
        arguments: ["v1/challenge", "v1/set-up", "v1/sign-in"], Loss.allCases)
    func lost(path: String, loss: Loss) async throws {
        let mac = path == "v1/sign-in" ? try await mac() : nil
        let device = try world.device(signingInAs: .iphone)
        let code = mac == nil ? try await world.service.addCode(until: world.time + hour) : nil
        let getIn = { () async throws(SignInProblem) in
            if let code { try await device.access.setUp(with: code) } else { try await device.access.signIn() }
        }
        let sheetsBefore = world.passkeys.count

        let tries = Counter()
        let bodies = Mutex<[Data]>([])
        device.onLine { asked, body, send in
            guard asked == path else { return try await send() }
            bodies.withLock { $0.append(body) }
            let isLost = tries.next() <= (loss == .request || loss == .answer ? 1 : 2)
            if isLost, loss == .request || loss == .bothRequests { throw Device.Unreachable() }
            let reply = try await send()
            if isLost { throw Device.Unreachable() }
            return reply
        }
        if loss == .request || loss == .answer {
            // The same request goes again by itself.
            try await getIn()
            #expect(tries.value == 2)
        } else {
            await #expect(throws: SignInProblem.cantConnect) { try await getIn() }
            #expect(device.login.signedOut == .neverSignedIn)
            world.wait(1)
            if loss == .answersAndRestart { device.forgetLogin() }
            try await getIn()
        }
        #expect(Set(bodies.withLock { $0.prefix(2) }).count == 1)
        #expect(device.login.signedOut == nil)
        // If the service took the device in, the owner doesn't have to answer another sheet to hear of it.
        let isInUnheard = path != "v1/challenge" && (loss == .bothAnswers || loss == .answersAndRestart)
        let isAskedTwice = path != "v1/challenge" && loss == .bothRequests
        if isInUnheard { #expect(tries.value == 2) }
        #expect(world.passkeys.count - sheetsBefore == (isAskedTwice ? 2 : 1))

        device.onLine(nil)
        #expect(try await device.access.devices().map(\.kind) == (mac == nil ? [.iphone] : [.mac, .iphone]))
        #expect(await device.sync() == .done)
        // The service knows the passkey that iCloud Keychain holds.
        _ = try await self.device(.ipad)
    }

    @Test(
        "A setup code replaces the passkey though the answer to a sign-in with it was lost before",
        arguments: [true, false])
    func codeAfterLostSignIn(isIn: Bool) async throws {
        _ = try await mac()
        let phone = try world.device(signingInAs: .iphone)
        phone.onLine { path, _, send in
            guard path == "v1/sign-in" else { return try await send() }
            if isIn { _ = try await send() }
            throw Device.Unreachable()
        }
        await #expect(throws: SignInProblem.cantConnect) { try await phone.access.signIn() }
        phone.onLine(nil)

        let old = try await phone.passkeyThatCounts()
        try await phone.access.setUp(with: world.service.addCode(until: world.time + hour))
        #expect(phone.login.signedOut == nil)
        #expect(try await phone.access.devices().map(\.kind) == [.mac, .iphone])
        try await expectReplaced(old)
    }

    /// An iPhone that's in with the Mac's passkey, though it never heard so.
    func phoneThatNeverHeard() async throws -> Device {
        _ = try await mac()
        let phone = try world.device(signingInAs: .iphone)
        phone.onLine { path, _, send in
            let reply = try await send()
            if path == "v1/sign-in" { throw Device.Unreachable() }
            return reply
        }
        await #expect(throws: SignInProblem.cantConnect) { try await phone.access.signIn() }
        phone.onLine(nil)
        return phone
    }

    /// Checks that the passkeys in iCloud Keychain get a device in, and that the service no longer takes `old`.
    func expectReplaced(_ old: MadeUpPasskey) async throws {
        _ = try await device(.ipad)
        let thief = try world.device(signingInAs: .mac)
        await #expect(throws: SignInProblem.wrongPasskey) {
            try await thief.access(with: Thief(passkey: old)).signIn()
        }
    }

    @Test("A setup code whose challenge ended while the sheet was up isn't done, though the device was in already")
    func codeTooLate() async throws {
        let phone = try await phoneThatNeverHeard()
        let old = try await phone.passkeyThatCounts()
        let sheets = Counter()
        await MainActor.run {
            world.passkeys.whileOpen = { [world] in if sheets.next() == 1 { world.wait(6 * minute) } }
        }
        try await phone.access.setUp(with: world.service.addCode(until: world.time + hour))
        #expect(sheets.value == 2)
        try await expectReplaced(old)
    }

    @Test("Nor is one whose requests got lost, so the owner can use the same code again")
    func codeLost() async throws {
        let phone = try await phoneThatNeverHeard()
        let old = try await phone.passkeyThatCounts()
        let code = try await world.service.addCode(until: world.time + hour)
        phone.onLine { path, _, send in
            if path == "v1/set-up" { throw Device.Unreachable() }
            return try await send()
        }
        await #expect(throws: SignInProblem.cantConnect) { try await phone.access.setUp(with: code) }
        phone.onLine(nil)
        try await phone.access.setUp(with: code)
        try await expectReplaced(old)
    }

    @Test("Nor is one that ended before any of its requests arrived")
    func codeEndedUnused() async throws {
        let phone = try await phoneThatNeverHeard()
        let old = try await phone.passkeyThatCounts()
        let code = try await world.service.addCode(until: world.time + hour)
        phone.onLine { path, _, send in
            if path == "v1/set-up" { throw Device.Unreachable() }
            return try await send()
        }
        await #expect(throws: SignInProblem.cantConnect) { try await phone.access.setUp(with: code) }
        phone.onLine(nil)
        world.wait(2 * hour)
        for _ in 1...2 { await #expect(throws: SignInProblem.wrongCode) { try await phone.access.setUp(with: code) } }
        try await phone.access.setUp(with: world.service.addCode(until: world.time + hour))
        try await expectReplaced(old)
    }

    @Test(
        "One that worked is done, though it ended before the owner tried again, and also on a device that was in",
        arguments: [0, 2 * hour, 400 * day], [true, false])
    func codeEndedUsed(after seconds: TimeInterval, wasIn: Bool) async throws {
        let phone = try await phoneThatNeverHeard()
        if wasIn { try await phone.access.signIn() }
        let old = try await phone.passkeyThatCounts()
        let code = try await world.service.addCode(until: world.time + hour)
        phone.onLine { path, _, send in
            let reply = try await send()
            if path == "v1/set-up" { throw Device.Unreachable() }
            return reply
        }
        await #expect(throws: SignInProblem.cantConnect) { try await phone.access.setUp(with: code) }
        phone.onLine(nil)
        world.wait(seconds)
        try await world.service.runDailyJob(at: world.time)
        let sheets = world.passkeys.count
        try await phone.access.setUp(with: code)
        #expect(world.passkeys.count == sheets)
        #expect(phone.login.signedOut == nil)
        try await expectReplaced(old)
    }

    @Test("Another code replaces the passkey on a device that never heard that the first one worked")
    func anotherCode() async throws {
        let mac = try world.device(signingInAs: .mac)
        mac.onLine { path, _, send in
            let reply = try await send()
            if path == "v1/set-up" { throw Device.Unreachable() }
            return reply
        }
        let first = try await world.service.addCode(until: world.time + hour)
        await #expect(throws: SignInProblem.cantConnect) { try await mac.access.setUp(with: first) }
        mac.onLine(nil)
        let old = try await mac.passkeyThatCounts()
        let mistyped = try #require(SetupCode(typed: "0000-0000-0000-0000"))
        await #expect(throws: SignInProblem.wrongCode) { try await mac.access.setUp(with: mistyped) }
        try await mac.access.setUp(with: world.service.addCode(until: world.time + hour))
        #expect(try await mac.access.devices().count == 1)
        try await expectReplaced(old)
    }

    /// A set-up or sign-in that arrives long after its device gave up on it. Nobody hears the answer.
    typealias LateRequest = (path: String, body: Data)

    @Test(
        "A set-up can arrive after its device gave up, and the same code still works, without listing the device twice",
        arguments: [true, false])
    func lateSetUp(isLast: Bool) async throws {
        let old = try await mac().passkeyThatCounts()
        let phone = try world.device(signingInAs: .iphone)
        let code = try await world.service.addCode(until: world.time + hour)
        let late = Mutex<LateRequest?>(nil)
        phone.onLine { path, body, send in
            guard path == "v1/set-up" else { return try await send() }
            late.withLock { $0 = (path, body) }
            throw Device.Unreachable()
        }
        await #expect(throws: SignInProblem.cantConnect) { try await phone.access.setUp(with: code) }
        world.wait(minute)
        // It arrives while Apple's sheet is up for the second try, or after that try worked.
        let connection = phone.access.connection
        phone.onLine { path, _, send in
            guard path == "v1/set-up", let request = late.withLock({ $0.take() }) else { return try await send() }
            let reply = isLast ? try await send() : nil
            _ = try await connection.post(request.path, request.body)
            if let reply { return reply }
            return try await send()
        }
        try await phone.access.setUp(with: code)
        phone.onLine(nil)
        #expect(try await phone.access.devices().map(\.kind) == [.mac, .iphone])
        try await expectReplaced(old)
    }

    /// How two devices set up sync at the same time.
    enum Overlap: CaseIterable {
        case sameCode, twoCodes, firstAnswerLost, firstRequestLost
    }

    @Test(
        "While one device's sheet is up, another sets up sync. A set-up that worked never locks the owner out",
        arguments: Overlap.allCases)
    func overlappingSheets(how: Overlap) async throws {
        let (mac, phone) = (try world.device(signingInAs: .mac), try world.device(signingInAs: .iphone))
        let code = try await world.service.addCode(until: world.time + hour)
        let phoneCode = how == .sameCode ? code : try await world.service.addCode(until: world.time + hour)
        if how == .firstAnswerLost || how == .firstRequestLost {
            mac.onLine { path, _, send in
                guard path == "v1/set-up" else { return try await send() }
                if how == .firstAnswerLost { _ = try await send() }
                throw Device.Unreachable()
            }
        }
        let phoneIsIn = Mutex(false)
        let access = mac.access(
            with: SlowSheet(passkeys: world.passkeys) {
                let isIn = (try? await phone.access.setUp(with: phoneCode)) != nil
                phoneIsIn.withLock { $0 = isIn }
            })
        let macIsIn = (try? await access.setUp(with: code)) != nil
        mac.onLine(nil)
        #expect(phoneIsIn.withLock { $0 })
        #expect(macIsIn == (how == .twoCodes))
        _ = try await device(.ipad)
        // Another device's code can have replaced a passkey, so nobody hears that a code did what it no longer does.
        if (try? await phone.access.setUp(with: phoneCode)) != nil { _ = try await device(.ipad) }
        if (try? await mac.access.setUp(with: code)) != nil { _ = try await device(.ipad) }
    }

    @Test(
        "The answer to a sign-in comes once the device was removed and is in again. It stays in, and it's listed once",
        arguments: [true, false], [true, false])
    func lateAnswer(hasCode: Bool, signsOutItself: Bool) async throws {
        let (mac, phone) = (try await mac(), try world.device(signingInAs: .iphone))
        let answers = Counter()
        phone.onLine { [world] path, _, send in
            let reply = try await send()
            guard path == (hasCode ? "v1/set-up" : "v1/sign-in"), answers.next() == 1 else { return reply }
            if signsOutItself {
                // The owner tries again, hears that the iPhone is in, and signs it out.
                try await phone.access.signIn()
                try await phone.access.signOut()
            } else {
                for device in try await mac.access.devices() where !device.isThis {
                    _ = try await mac.access.remove(device)
                }
            }
            world.wait(1)
            try await phone.access.signIn()
            return reply
        }
        if hasCode {
            try await phone.access.setUp(with: world.service.addCode(until: world.time + hour))
        } else {
            try await phone.access.signIn()
        }
        #expect(await phone.sync() == .done)
        #expect(try await mac.access.devices().map(\.kind) == [.mac, .iphone])
        _ = try await device(.ipad)
    }

    @Test("Signing in twice at once lists the device once, with one key")
    func twice() async throws {
        let (mac, phone) = (try await mac(), try world.device(signingInAs: .iphone))
        let access = phone.access(with: SlowSheet(passkeys: world.passkeys) { try? await phone.access.signIn() })
        try await access.signIn()
        #expect(try await mac.access.devices().map(\.kind) == [.mac, .iphone])
        #expect(await phone.sync() == .done)
    }

    @Test(
        "Whatever gets lost, comes late or happens at once, a code that worked replaced the passkey, and a new device gets in",
        arguments: 0..<40)
    func random(seed: Int) async throws {
        let numbers = Mutex(SeededNumbers(state: UInt64(seed)))
        let roll = { @Sendable (sides: Int) in numbers.withLock { Int.random(in: 0..<sides, using: &$0) } }
        let isFailing = Mutex(true)
        let (mac, phone) = (try await mac(), try world.device(signingInAs: .iphone))
        let late = Mutex<[LateRequest]>([])
        let deliverOne = { @Sendable () async in
            let request = late.withLock { $0.isEmpty ? nil : $0.remove(at: roll($0.count)) }
            if let request { _ = try? await mac.access.connection.post(request.path, request.body) }
        }
        phone.onLine { [world] path, body, send in
            world.wait(1)
            let fate = isFailing.withLock(\.self) ? roll(10) : 9
            if fate == 8 { await deliverOne() }
            if fate < 3 {
                if path == "v1/set-up" || path == "v1/sign-in" { late.withLock { $0.append((path, body)) } }
                throw Device.Unreachable()
            }
            let reply = try await send()
            if fate < 6 { throw Device.Unreachable() }
            return reply
        }
        await MainActor.run {
            world.passkeys.whileOpen = { [world] in
                if isFailing.withLock(\.self), roll(8) == 0 { world.wait(6 * minute) }
            }
        }
        /// The code that the owner has, and the passkey that counted when they made it.
        var made: (code: SetupCode, old: MadeUpPasskey)?
        for _ in 0..<12 {
            if roll(6) == 0 { world.wait(2 * hour) }
            if roll(4) == 0 { await deliverOne() }
            switch roll(8) {
            case 0: phone.forgetLogin()
            case 1:
                for device in try await mac.access.devices() where !device.isThis {
                    _ = try await mac.access.remove(device)
                }
            case 2, 3, 4: try? await phone.access.signIn()
            default:
                if made == nil || roll(4) == 0 {
                    let code = try await world.service.addCode(until: world.time + hour)
                    made = (code, try await mac.passkeyThatCounts())
                }
                // Now and then the Mac sets up sync with a code of its own, while the sheet is up on the iPhone.
                let slow = SlowSheet(passkeys: world.passkeys) { [world] in
                    try? await mac.access.setUp(with: world.service.addCode(until: world.time + hour))
                }
                let access = roll(3) == 0 ? phone.access(with: slow) : phone.access
                guard let (code, old) = made, (try? await access.setUp(with: code)) != nil else { break }
                isFailing.withLock { $0 = false }
                try await expectReplaced(old)
                isFailing.withLock { $0 = true }
                made = nil
            }
            _ = try await mac.passkeyThatCounts()
        }
        isFailing.withLock { $0 = false }
        let old = try await mac.passkeyThatCounts()
        try await phone.access.setUp(with: world.service.addCode(until: world.time + hour))
        while late.withLock({ !$0.isEmpty }) { await deliverOne() }
        try await expectReplaced(old)
        #expect(try await mac.access.devices().count { $0.kind == .iphone } == 1)
    }

    @Test("A code that's wrong, used or too old gets nobody in, and the right one still does")
    func wrongCodes() async throws {
        let used = try await world.service.addCode(until: world.time + hour)
        let mac = try world.device(signingInAs: .mac)
        try await mac.access.setUp(with: used)
        let old = try await world.service.addCode(until: world.time + hour)
        world.wait(2 * hour)

        let phone = try world.device(signingInAs: .iphone)
        for code in [try #require(SetupCode(typed: "0000-0000-0000-0000")), used, old] {
            await #expect(throws: SignInProblem.wrongCode) { try await phone.access.setUp(with: code) }
            #expect(phone.login.signedOut == .neverSignedIn)
            // The code that made the passkey did its work on the Mac, which hears that again.
            guard code != used else { continue }
            await #expect(throws: SignInProblem.wrongCode) { try await mac.access.setUp(with: code) }
        }
        try await mac.access.setUp(with: used)
        // The owner made no passkey that counts for nothing.
        #expect(world.passkeys.count == 1)
        #expect(mac.login.signedOut == nil)
        #expect(await phone.sync() == .stopped(.signedOut))
        #expect(try await mac.access.devices().map(\.kind) == [.mac])

        // Another code replaces a passkey that's gone. The Mac stays in.
        try await phone.access.setUp(with: world.service.addCode(until: world.time + hour))
        try await settle(mac, phone)
        _ = try await device(.ipad)
    }

    @Test("Without the owner's passkey nobody gets in")
    func wrongPasskey() async throws {
        let phone = try world.device(signingInAs: .iphone)
        await #expect(throws: SignInProblem.notSetUp) { try await phone.access.signIn() }
        #expect(world.passkeys.count == 0)
        _ = try await mac()
        let thief = phone.access(with: Thief(passkey: MadeUpPasskey()))
        await #expect(throws: SignInProblem.wrongPasskey) { try await thief.signIn() }
        world.passkeys.fail(with: .cancelled)
        await #expect(throws: SignInProblem.cancelled) { try await phone.access.signIn() }
        world.passkeys.fail(with: .failed)
        await #expect(throws: SignInProblem.failed) { try await phone.access.signIn() }
        #expect(phone.login.signedOut == .neverSignedIn)

        world.passkeys.fail(with: nil)
        try await phone.access.signIn()
        #expect(phone.login.signedOut == nil)

        world.passkeys.empty()
        let pad = try world.device(signingInAs: .ipad)
        await #expect(throws: SignInProblem.failed) { try await pad.access.signIn() }
        try await pad.access.setUp(with: world.service.addCode(until: world.time + hour))
        _ = try await device(.mac)
    }

    @Test("An owner who takes over five minutes gets another sheet, once", arguments: [1, 2])
    func tooLate(times: Int) async throws {
        _ = try await mac()
        let phone = try world.device(signingInAs: .iphone)
        let sheets = Counter()
        await MainActor.run {
            world.passkeys.whileOpen = { [world] in
                if sheets.next() <= times { world.wait(6 * minute) }
            }
        }
        if times == 1 {
            try await phone.access.signIn()
        } else {
            await #expect(throws: SignInProblem.tookTooLong) { try await phone.access.signIn() }
        }
        #expect(sheets.value == 2)
        #expect((phone.login.signedOut == nil) == (times == 1))
    }

    @Test("The service takes a key from this Mac's Secure Enclave", .enabled(if: SecureEnclave.isAvailable))
    func enclave() async throws {
        let mac = try await mac()
        let store = OneKeyStore(key: try .newInEnclave())
        let access = DeviceAccess(
            connection: mac.access.connection, login: DeviceLogin(store: store), passkeys: world.passkeys, kind: .mac)
        try await access.signIn()
        #expect(try await access.devices().last?.id == store.key.id)
    }

    /// Gives out a key that a test made, and keeps nothing.
    private struct OneKeyStore: LoginStore {
        let key: DeviceKey

        func login() -> Login { .signedOut(.neverSignedIn, tried: nil) }
        func save(_ login: Login) {}
        func newKey() -> DeviceKey { key }
    }

    // MARK: - Removed, and in again

    @Test("A removed device hears it once, keeps everything typed on it, and goes on where it was once it's in again")
    func removed() async throws {
        let (mac, phone) = (try await mac(), try await device(.iphone))
        let note = try await mac.add("notes", ["title": "start"])
        try await settle(mac, phone)
        try await phone.type("typed before it was removed", in: "title", of: note)
        let unsent = try await phone.waiting()

        let list = try await mac.access.devices()
        let left = try await mac.access.remove(try #require(list.last))
        #expect(left.map(\.kind) == [.mac])
        #expect(phone.login.signedOut == nil)
        #expect(await phone.sync() == .stopped(.signedOut))
        #expect(phone.login.signedOut == .removed)

        // It asks nothing more, also after a restart, and what's typed waits.
        phone.forgetLogin()
        let requests = Counter()
        phone.onLine { _, _, send in
            _ = requests.next()
            return try await send()
        }
        let state = try await phone.database.read(SyncState.read)
        try await phone.add("notes", ["title": "typed while it was out"])
        #expect(await phone.sync() == .stopped(.signedOut))
        await #expect(throws: SyncProblem.signedOut) { try await phone.keptTexts() }
        await #expect(throws: SyncProblem.signedOut) { try await phone.access.devices() }
        #expect(phone.login.signedOut == .removed)
        #expect(requests.value == 0)
        #expect(try await phone.waiting() == unsent + 1)
        #expect(try await phone.texts("SELECT title FROM notes ORDER BY title").count == 2)

        try await mac.add("notes", ["title": "from the Mac meanwhile"])
        #expect(await mac.sync() == .done)
        try await phone.access.signIn()
        // Signing in changes nothing about the database, so it doesn't start over.
        #expect(try await phone.database.read(SyncState.read) == state)
        let cursors = Mutex<[Int]>([])
        phone.onRequest { request, send in
            if let since = try (JSONSerialization.jsonObject(with: request.body) as? [String: Any])?["since"] as? Int {
                cursors.withLock { $0.append(since) }
            }
            return try await send()
        }
        #expect(await phone.sync() == .done)
        #expect(cursors.withLock { $0.first } == state.cursor)
        phone.onRequest(nil)
        #expect(try await phone.waiting() == 0)
        try await settle(mac, phone)
        #expect(
            try await mac.texts("SELECT title FROM notes ORDER BY title")
                == ["from the Mac meanwhile", "typed before it was removed", "typed while it was out"])
        #expect(try await mac.contents() == phone.contents())

        // It has another key now, because the old one never works again.
        let now = try await mac.access.devices()
        #expect(now.map(\.kind) == [.mac, .iphone])
        #expect(now.last?.id != list.last?.id)
    }

    @Test("A device removed in the middle of a sync keeps what it didn't send")
    func removedDuringSync() async throws {
        let (mac, phone) = (try await mac(), try await device(.iphone))
        try await settle(mac, phone)
        try await phone.add("notes", ["title": "typed"])
        phone.beforeNext(.edits) {
            let list = try await mac.access.devices()
            _ = try await mac.access.remove(try #require(list.last))
        }
        #expect(await phone.sync() == .stopped(.signedOut))
        #expect(try await phone.waiting() == 1)
        try await phone.access.signIn()
        try await settle(phone, mac)
        #expect(try await mac.texts("SELECT title FROM notes") == ["typed"])
    }

    // MARK: - Signing out

    @Test("A device signs itself out, and knows that after a restart")
    func signOut() async throws {
        let (mac, phone) = (try await mac(), try await device(.iphone))
        try await phone.add("notes", ["title": "typed"])
        // Without a connection it stays in, or it would still be in the owner's list.
        phone.onLine { _, _, _ in throw Device.Unreachable() }
        await #expect(throws: SyncProblem.cantConnect) { try await phone.access.signOut() }
        #expect(phone.login.signedOut == nil)
        phone.onLine(nil)

        try await phone.access.signOut()
        #expect(phone.login.signedOut == .byOwner)
        phone.forgetLogin()
        #expect(await phone.sync() == .stopped(.signedOut))
        #expect(phone.login.signedOut == .byOwner)
        #expect(try await mac.access.devices().map(\.kind) == [.mac])

        try await phone.access.signIn()
        try await settle(phone, mac)
        #expect(try await mac.texts("SELECT title FROM notes") == ["typed"])
    }

    @Test(
        "If the answer to a sign-out is lost, the next request finds it done, by the owner, though a restart or a removal comes between",
        arguments: [true, false], [true, false])
    func signOutLost(asksAgain: Bool, isBusy: Bool) async throws {
        let (mac, phone) = (try await mac(), try await device(.iphone))
        let listed = try #require(await mac.access.devices().last)
        phone.onLine { _, _, send in
            _ = try await send()
            throw Device.Unreachable()
        }
        await #expect(throws: SyncProblem.cantConnect) { try await phone.access.signOut() }
        phone.onLine(nil)
        if isBusy {
            // The list on the Mac still shows the iPhone.
            _ = try await mac.access.remove(listed)
            phone.forgetLogin()
        }
        if asksAgain { try await phone.access.signOut() } else { #expect(await phone.sync() == .stopped(.signedOut)) }
        #expect(phone.login.signedOut == .byOwner)
    }

    @Test("After a sign-out that failed, being removed isn't the owner's own sign-out", arguments: [true, false])
    func signOutFailed(byClock: Bool) async throws {
        let (mac, phone) = (try await mac(), try await device(.iphone))
        if byClock { phone.skew = 11 * minute } else { phone.onLine { _, _, _ in throw Device.Unreachable() } }
        await #expect(throws: byClock ? SyncProblem.clockWrong(by: 11 * minute) : .cantConnect) {
            try await phone.access.signOut()
        }
        phone.onLine(nil)
        for device in try await mac.access.devices() where !device.isThis { _ = try await mac.access.remove(device) }
        #expect(await phone.sync() == .stopped(.signedOut))
        #expect(phone.login.signedOut == .removed)
    }

    // MARK: - The clock

    @Test(
        "A clock over ten minutes off stops sync and says by how much, and the device stays in", arguments: [11, -11])
    func wrongClock(minutes: Double) async throws {
        let (mac, phone) = (try await mac(), try await device(.iphone))
        try await settle(mac, phone)
        phone.skew = minutes * minute
        try await phone.add("notes", ["title": "typed"])
        guard case .stopped(.clockWrong(let difference)) = await phone.sync() else {
            Issue.record("It synced with a wrong clock")
            return
        }
        #expect(abs(difference - minutes * minute) < 1)
        await #expect(throws: SyncProblem.clockWrong(by: difference)) { try await phone.access.devices() }
        #expect(phone.login.signedOut == nil)

        phone.skew = minutes > 0 ? 9 * minute : -9 * minute
        try await settle(phone, mac)
        #expect(try await mac.texts("SELECT title FROM notes") == ["typed"])
    }

    @Test("A device gets in with a wrong clock, also when it was in and never heard so")
    func signInWithWrongClock() async throws {
        _ = try await mac()
        let pad = try world.device(skew: hour, signingInAs: .ipad)
        pad.onLine { path, _, send in
            let reply = try await send()
            guard path != "v1/sign-in" else { throw Device.Unreachable() }
            return reply
        }
        await #expect(throws: SignInProblem.cantConnect) { try await pad.access.signIn() }
        let sheets = world.passkeys.count
        try await pad.access.signIn()
        #expect(pad.login.signedOut == nil)
        #expect(world.passkeys.count == sheets)
        #expect(await pad.sync() == .stopped(.clockWrong(by: hour)))
    }
}
