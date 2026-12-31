import Encryption
import Foundation
import GRDB
import Sealing
import Testing

@testable import Persistence
@testable import Sync

/// The locked copies of the keys on the real service, as it is online: only for devices that signed in.
@Suite("The recovery code on another device", .needsService, .usesService)
@MainActor
struct KeyCopyCases {
    let world = World()

    /// A device with what looks after its keys, as the app has it.
    @MainActor
    final class Holder {
        let device: Device
        let store = InMemoryKeyStore()
        let manager: KeyManager
        let model: EncryptionModel

        init(_ kind: DeviceKind, in world: World, with keys: [StoredKey] = []) throws {
            device = try world.device(hasKey: false, signingInAs: kind)
            for key in keys { store.arrive(key.key, madeAt: key.madeAt) }
            manager = device.keyManager(for: store)
            let start = (uptime: ContinuousClock.now, time: world.time)
            model = EncryptionModel(
                open: { [manager] in manager }, memory: .inMemory(), ownerCheck: PassedCheck(),
                pickGroups: { [2, 5] }, keyCopies: device.access.keyCopies,
                uptime: { start.uptime + .seconds(world.time.timeIntervalSince(start.time)) })
        }

        /// Asks the service, as after a sync.
        @discardableResult
        func look() async throws -> KeyCopyReply {
            try await device.access.keyCopies.look(manager)
        }

        /// This device's locked copies.
        var saved: [KeyBackup] {
            get async throws { try await device.database.read(KeyCopies.read).all }
        }

        /// The owner writes down the code on the screen, and types what Atrium asks for.
        func finishCode() async throws -> RecoveryCode {
            let new = try #require(model.newCode)
            model.codeWrittenDown()
            try await model.finishNewCode(typedGroups: new.checkedGroups.map { new.code.groups[$0] })
            return new.code
        }

        /// Syncs well, and does what the app does then.
        func sync(sourceLocation: SourceLocation = #_sourceLocation) async {
            #expect(await device.sync() == .done, sourceLocation: sourceLocation)
            await model.syncEnded()
        }
    }

    private struct PassedCheck: OwnerCheck {
        var method: String { "Face ID" }
        func confirm(reason: String) async -> Bool { true }
    }

    /// The Mac, which set sync up with a code.
    func mac(with keys: [StoredKey] = []) async throws -> Holder {
        let mac = try Holder(.mac, in: world, with: keys)
        try await mac.device.access.setUp(with: world.service.addCode(until: world.time + hour))
        try await mac.manager.refresh()
        return mac
    }

    /// Another device, which signed in with the passkey.
    func device(_ kind: DeviceKind, with keys: [StoredKey] = []) async throws -> Holder {
        let device = try Holder(kind, in: world, with: keys)
        try await device.device.access.signIn()
        try await device.manager.refresh()
        return device
    }

    var key: StoredKey { StoredKey(key: world.key, madeAt: world.time - day) }

    // MARK: - The whole way

    @Test(
        "A code made on the Mac opens the key on a new iPhone, and its data arrives. A second code replaces the first.")
    func newDevice() async throws {
        let mac = try await mac()
        await mac.model.start()
        // No device came first, and only the owner knows whether Atrium was used before it could sync.
        try await until("the Mac asks the owner") { mac.model.screen == .ask }
        try await mac.model.setUpFirstDevice()
        try await mac.device.add("notes", ["title": "typed on the Mac"])
        let first = try await mac.finishCode()
        await mac.sync()

        let phone = try await device(.iphone)
        await phone.model.start()
        try await until("the iPhone waits for its key") { phone.model.screen == .waiting }
        await #expect(throws: EncryptionError.keys(.lockedKeys(.wrongCode))) {
            try await phone.model.recover(typed: RecoveryCode.generate().formatted)
        }
        #expect(try await phone.saved == [])
        try await phone.model.recover(typed: first.formatted.lowercased())
        #expect(phone.model.screen == nil)
        #expect(phone.model.status == mac.model.status)
        #expect(try await phone.saved == mac.saved)
        await phone.sync()
        #expect(try await phone.device.texts("SELECT title FROM notes") == ["typed on the Mac"])

        world.wait(minute)
        #expect(await phone.model.makeNewCode(fromSettings: true))
        let second = try await phone.finishCode()
        await phone.sync()
        // The Mac looked a moment ago. An hour later it looks again, or sooner if the owner checks a code there.
        await mac.sync()
        #expect(try await mac.saved != phone.saved)
        world.wait(hour)
        await mac.sync()
        #expect(try await mac.saved == phone.saved)
        #expect(mac.model.status == phone.model.status)
        try await mac.model.check(typed: second.formatted)
        await #expect(throws: EncryptionError.keys(.lockedKeys(.wrongCode))) {
            try await mac.model.check(typed: first.formatted)
        }
        #expect(try await mac.device.refused() == 0)
    }

    @Test("Settings checks a code that another device has just made")
    func checksNewestCode() async throws {
        let (mac, phone) = (try await mac(with: [key]), try await device(.iphone, with: [key]))
        await mac.model.start()
        await phone.model.start()
        #expect(await mac.model.makeNewCode())
        let code = try await mac.finishCode()
        try await mac.look()
        #expect(phone.model.notice == .finishRecoveryCode)
        try await phone.model.check(typed: code.formatted)
        #expect(phone.model.notice == nil)
    }

    // MARK: - Devices with different keys

    /// Another key, made a minute after the first one, such as on a device where iCloud Keychain is off.
    func laterKey() -> StoredKey { StoredKey(key: .generate(), madeAt: world.time - day + minute) }

    @Test(
        "A code that covers two keys counts on a device that has only one of them, and both devices settle",
        arguments: [0, 1])
    func onlyOneKey(index: Int) async throws {
        let keys = [key, laterKey()]
        let (mac, phone) = (try await mac(with: keys), try await device(.iphone, with: [keys[index]]))
        for holder in [mac, phone] { await holder.model.start() }
        #expect(await phone.model.makeNewCode())
        let replaced = try await phone.finishCode()
        await phone.sync()
        await mac.sync()
        #expect(mac.model.notice == .newRecoveryCodeNeeded)
        #expect(await mac.model.makeNewCode())
        let last = try await mac.finishCode()
        for _ in 1...2 {
            await mac.sync()
            world.wait(hour)
            await phone.sync()
        }
        let saved = try await phone.saved
        #expect(saved.count == 1)
        #expect(try await mac.saved == saved)
        #expect(phone.model.notice == .keyMissing)

        // Nothing goes back and forth from here on.
        for holder in [mac, phone] {
            holder.device.onLine { path, body, send in
                if path == "v1/key-copy" { #expect(body == Data("{}".utf8)) }
                return try await send()
            }
        }
        for _ in 1...3 {
            world.wait(hour)
            await phone.sync()
            await mac.sync()
        }
        await #expect(throws: EncryptionError.keys(.lockedKeys(.wrongCode))) {
            try await phone.model.check(typed: replaced.formatted)
        }
        try await phone.model.check(typed: last.formatted)
        try await phone.model.recover(typed: last.formatted)
        #expect(phone.model.notice == nil)
        #expect(try Set(phone.store.keys().map(\.key.id)) == Set(keys.map(\.key.id)))
    }

    @Test("Settings takes another device's code for a key that isn't here, and brings the key")
    func otherKeysCode() async throws {
        let (mac, phone) = (try await mac(with: [key]), try await device(.iphone, with: [laterKey()]))
        var codes: [RecoveryCode] = []
        for holder in [mac, phone] {
            await holder.model.start()
            #expect(await holder.model.makeNewCode())
            codes.append(try await holder.finishCode())
            await holder.sync()
        }
        #expect(try await phone.look().copies.count == 2)
        #expect(try await phone.saved.count == 1)
        try await phone.model.check(typed: codes[0].formatted)
        #expect(try phone.store.keys().count == 2)
        for code in codes { try await phone.model.check(typed: code.formatted) }
        #expect(phone.model.notice == .newRecoveryCodeNeeded)
    }

    // MARK: - Two devices

    /// Checks that each code opens the key on a device that has only the code.
    func expectAll(_ codes: [RecoveryCode], work: Bool = true) async throws {
        for code in codes {
            let pad = try await device(.ipad)
            await pad.model.start()
            if work {
                try await pad.model.recover(typed: code.formatted)
                #expect(try pad.store.keys().map(\.key) == [world.key])
            } else {
                await #expect(throws: EncryptionError.keys(.lockedKeys(.wrongCode))) {
                    try await pad.model.recover(typed: code.formatted)
                }
            }
        }
    }

    @Test("Two codes made at the same moment both work everywhere, and Atrium asks for nothing")
    func atOnce() async throws {
        let (mac, phone) = (try await mac(with: [key]), try await device(.iphone, with: [key]))
        let codes = [RecoveryCode.generate(), .generate()]
        for (holder, code) in zip([mac, phone], codes) {
            await holder.model.start()
            try await holder.manager.saveRecoveryCode(code)
        }
        // Both see that the service has no copy. The Mac's gets there first, and then the iPhone's.
        let requests = Counter()
        phone.device.onLine { _, _, send in
            if requests.next() == 2 { try await mac.look() }
            return try await send()
        }
        await phone.sync()
        phone.device.onLine(nil)
        #expect(requests.value >= 2)
        await mac.sync()
        #expect(try await mac.saved.count == 2)
        #expect(try await mac.saved == phone.saved)
        for holder in [mac, phone] {
            #expect(holder.model.notice == nil)
            for code in codes { try await holder.model.check(typed: code.formatted) }
        }
        try await expectAll(codes)

        // The next one, on either device, replaces both.
        #expect(await phone.model.makeNewCode(fromSettings: true))
        let last = try await phone.finishCode()
        world.wait(hour)
        await phone.sync()
        await mac.sync()
        try await mac.model.check(typed: last.formatted)
        #expect(try await mac.look().copies.map(\.unproven) == phone.saved)
        try await expectAll(codes, work: false)
        try await expectAll([last])
    }

    @Test("If the answer to a put is lost, the next look finds it there")
    func lostAnswer() async throws {
        let mac = try await mac(with: [key])
        try await mac.manager.saveRecoveryCode(.generate())
        let requests = Counter()
        mac.device.onLine { _, _, send in
            let reply = try await send()
            if requests.next() == 2 { throw Device.Unreachable() }
            return reply
        }
        await #expect(throws: KeyCopyProblem.cantConnect) { try await mac.look() }
        #expect(try await mac.look().copies.map(\.unproven) == mac.saved)
        #expect(requests.value == 3)
    }

    // MARK: - Someone else's copy

    @Test(
        "A copy that someone wrote into the service is refused, counted and replaced, and opens nothing on a new device"
    )
    func fake() async throws {
        let mac = try await mac(with: [key])
        let code = RecoveryCode.generate()
        try await mac.manager.saveRecoveryCode(code)
        let real = try await mac.look().copies
        // They know nothing of the owner's keys. This one is spelled as the real one is, and opens with their own code.
        let theirs = ContentKey.generate()
        // It says that it replaced the real one, and lists its key.
        let locked = KeyBackup(
            try LockedKeys.lock([theirs], with: .generate()), madeAt: world.time + day, replacing: real.map(\.unproven))
        let fake = SignedKeyCopy(
            text: locked.text, madeAt: locked.milliseconds, replaces: locked.replacesText,
            signature: Keyring(current: theirs).sign(try locked.signedChange())
                .replacingOccurrences(of: theirs.id.rawValue, with: world.key.id.rawValue))
        try await world.service.writeKeyCopies(fake)

        let phone = try await device(.iphone)
        #expect(try await phone.look().copies == [fake])
        await phone.model.start()
        await #expect(throws: EncryptionError.keys(.lockedKeys(.wrongCode))) {
            try await phone.model.recover(typed: code.formatted)
        }
        #expect(try await phone.saved == [])

        let saved = try await mac.saved
        #expect(try await mac.look().copies == real)
        #expect(try await mac.saved == saved)
        #expect(try await mac.device.refused() == 1)
        try await phone.model.recover(typed: code.formatted)
        #expect(try phone.store.keys().map(\.key) == [world.key])
        #expect(try await phone.saved == saved)
    }

    @Test("Whatever someone wrote there can be removed", arguments: ["hqr1.x", "hqr1x.y", "hqr9.x"])
    func junk(text: String) async throws {
        let mac = try await mac(with: [key])
        try await world.service.writeKeyCopies(SignedKeyCopy(text: text, madeAt: 5, signature: "mine"))
        #expect(try await mac.look().copies == [])
        #expect(try await mac.saved == [])
        #expect(try await mac.device.refused() == 1)
    }

    @Test(
        "A copy that no device can check never keeps the owner's code from working, and stays, because it may be real",
        arguments: ["as2.x", "as1.deadbeef.\(Data(count: 32).base64EncodedString())"])
    func cannotCheck(signature: String) async throws {
        let mac = try await mac(with: [key])
        await mac.model.start()
        let planted = SignedKeyCopy(text: "hqr1.x", madeAt: 9_999_999_999_999, signature: signature)
        try await world.service.writeKeyCopies(planted)
        #expect(await mac.model.makeNewCode())
        let code = try await mac.finishCode()
        await mac.sync()
        #expect(mac.model.notice == nil)
        #expect(try await Set(mac.look().copies.map(\.text)) == Set(["hqr1.x"] + mac.saved.map(\.text)))

        let phone = try await device(.iphone)
        await phone.model.start()
        try await phone.model.recover(typed: code.formatted)
        #expect(try await phone.saved == mac.saved)
    }

    @Test(
        "A real copy with another date or list counts as fake, and comes back as it was", arguments: ["date", "list"])
    func changedBeside(changed: String) async throws {
        let mac = try await mac(with: [key])
        try await mac.manager.saveRecoveryCode(.generate())
        let real = try await mac.look().copies
        let copy = try #require(real.first)
        try await world.service.writeKeyCopies(
            SignedKeyCopy(
                text: copy.text, madeAt: copy.madeAt + (changed == "date" ? 9_000_000 : 0),
                replaces: changed == "date" ? "" : KeyBackup(text: "hqr1.x", milliseconds: 0).id,
                signature: copy.signature))
        #expect(try await mac.look().copies == real)
        #expect(try await mac.device.refused() == 1)
    }

    @Test("A copy that went missing on the service comes back from a device that has it")
    func missing() async throws {
        let mac = try await mac(with: [key])
        try await mac.manager.saveRecoveryCode(.generate())
        let real = try await mac.look().copies
        try await world.service.writeKeyCopies()
        #expect(try await mac.look().copies == real)
    }

    @Test("An older copy that someone puts back is removed again, and its code works on no device that has a key")
    func putBack() async throws {
        let mac = try await mac(with: [key])
        await mac.model.start()
        #expect(await mac.model.makeNewCode())
        let first = try await mac.finishCode()
        let old = try await mac.look().copies
        #expect(await mac.model.makeNewCode(fromSettings: true))
        let second = try await mac.finishCode()
        let new = try await mac.look().copies
        #expect(old.count == 1 && new.count == 1 && old != new)

        try await world.service.writeKeyCopies(old[0])
        #expect(try await mac.look().copies == new)
        await #expect(throws: EncryptionError.keys(.lockedKeys(.wrongCode))) {
            try await mac.model.check(typed: first.formatted)
        }
        try await expectAll([first], work: false)
        try await expectAll([second])
    }

    // MARK: - A new code

    @Test(
        "A new code replaces the one before it, though the clock was ahead where that one was made",
        arguments: [9 * minute, day])
    func newestCode(skew: TimeInterval) async throws {
        let (mac, phone) = (try await mac(with: [key]), try await device(.iphone, with: [key]))
        await mac.model.start()
        await phone.model.start()
        await mac.sync()
        await phone.sync()
        mac.device.skew = skew
        #expect(await mac.model.makeNewCode())
        let first = try await mac.finishCode()
        // Further off than ten minutes, it can't sync until the clock is right.
        if skew == day { mac.device.skew = 0 }
        await mac.sync()

        world.wait(2 * minute)
        #expect(await phone.model.makeNewCode())
        let second = try await phone.finishCode()
        await phone.sync()
        world.wait(2 * hour)
        await mac.sync()
        for holder in [mac, phone, try await device(.ipad)] {
            await holder.model.start()
            if holder.model.status == .noKey { try await holder.model.recover(typed: second.formatted) }
            try await holder.model.check(typed: second.formatted)
            await #expect(throws: EncryptionError.keys(.lockedKeys(.wrongCode))) {
                try await holder.model.check(typed: first.formatted)
            }
        }
        #expect(try await mac.look().copies.count == 1)
    }

    @Test(
        "Of a code made without a connection and one made elsewhere meanwhile, both work, whatever the clocks say",
        arguments: [-5 * minute, 0, 5 * minute])
    func madeOffline(skew: TimeInterval) async throws {
        let (mac, phone) = (try await mac(with: [key]), try await device(.iphone, with: [key]))
        for holder in [mac, phone] {
            await holder.model.start()
            await holder.sync()
        }
        phone.device.skew = skew
        phone.device.onLine { _, _, _ in throw Device.Unreachable() }
        #expect(await phone.model.makeNewCode())
        var codes = [try await phone.finishCode()]
        world.wait(2 * minute)
        #expect(await mac.model.makeNewCode())
        codes.append(try await mac.finishCode())
        await mac.sync()

        phone.device.onLine(nil)
        for _ in 1...2 {
            await phone.sync()
            await mac.sync()
            world.wait(hour)
        }
        #expect([mac.model.notice, phone.model.notice] == [nil, nil])
        for holder in [mac, phone] {
            for code in codes { try await holder.model.check(typed: code.formatted) }
        }
        try await expectAll(codes)
    }

    @Test(
        "A replaced code stays replaced when a device that was off comes back, though another key came between",
        arguments: [false, true])
    func replacedReturns(restarts: Bool) async throws {
        let second = laterKey()
        let (mac, pad) = (try await mac(with: [second]), try await device(.ipad, with: [second]))
        let phone = try await device(.iphone, with: [key])
        let old = RecoveryCode.generate()
        try await pad.manager.saveRecoveryCode(old)
        try await pad.look()
        // The iPad is off from here on. The Mac replaces its code. The iPhone lacks the second key, so it can't check
        // the Mac's copy, and its own code replaces nothing.
        for holder in [mac, phone] {
            try await holder.look()
            try await holder.manager.saveRecoveryCode(.generate())
            try await holder.look()
        }
        // The second key arrives on the iPhone, and the owner makes the code that Today asks for, without a connection. Atrium
        // still knows the Mac's copy, unless it started again.
        let manager = restarts ? phone.device.keyManager(for: phone.store) : phone.manager
        phone.store.arrive(second.key, madeAt: second.madeAt)
        try await manager.refresh()
        try await manager.saveRecoveryCode(.generate())
        _ = try await phone.device.access.keyCopies.look(manager)
        try await mac.look()

        try await pad.look()
        let there = try await Set(pad.look().copies.map(\.text))
        #expect(try await there == Set(mac.saved.map(\.text)) && there.count == (restarts ? 2 : 1))
        await #expect(throws: KeyManagerError.lockedKeys(.wrongCode)) { try await pad.manager.check(old) }
    }

    @Test("A device that was offline while two codes were made takes the last one, and its own old code stops working")
    func longOffline() async throws {
        let (mac, phone) = (try await mac(with: [key]), try await device(.iphone, with: [key]))
        for holder in [mac, phone] { await holder.model.start() }
        #expect(await mac.model.makeNewCode())
        var codes = [try await mac.finishCode()]
        await mac.sync()
        await phone.sync()
        // The iPhone knows only the first one.
        for _ in 1...2 {
            #expect(await mac.model.makeNewCode(fromSettings: true))
            codes.append(try await mac.finishCode())
            await mac.sync()
        }
        world.wait(hour)
        await phone.sync()
        #expect(try await phone.saved == mac.saved)
        #expect(try await phone.saved.count == 1)
        try await phone.model.check(typed: codes[2].formatted)
        try await expectAll(Array(codes.prefix(2)), work: false)
    }

    @Test("A new code works on a new device though it was made before the second key arrived, and the first copy stays")
    func beforeSecondKey() async throws {
        let second = StoredKey(key: .generate(), madeAt: world.time - day + 1)
        let (mac, phone) = (try await mac(with: [key, second]), try await device(.iphone, with: [key]))
        for holder in [mac, phone] { await holder.model.start() }
        #expect(await mac.model.makeNewCode())
        let first = try await mac.finishCode()
        await mac.sync()
        #expect(await phone.model.makeNewCode())
        let newest = try await phone.finishCode()
        await phone.sync()
        // The Mac has both keys, so Today asks there for a code that covers them.
        world.wait(hour)
        await mac.sync()
        #expect(mac.model.notice == .newRecoveryCodeNeeded)

        for (code, keys) in [(newest, [key.key]), (first, [key.key, second.key])] {
            let pad = try await device(.ipad)
            await pad.model.start()
            try await pad.model.recover(typed: code.formatted)
            #expect(try pad.store.keys().map(\.key) == keys)
        }
        #expect(await mac.model.makeNewCode())
        let last = try await mac.finishCode()
        await mac.sync()
        #expect(mac.model.notice == nil)
        #expect(try await Set(mac.look().copies.map(\.text)).count == 1)
        let pad = try await device(.ipad)
        await pad.model.start()
        try await pad.model.recover(typed: last.formatted)
        #expect(try pad.store.keys().count == 2)
    }

    @Test(
        "The code still works after it was used on a new device, though someone changed what stands beside the last copy",
        arguments: ["date", "list", "signature"])
    func lastCopy(changed: String) async throws {
        let mac = try await mac(with: [key])
        await mac.model.start()
        #expect(await mac.model.makeNewCode())
        let code = try await mac.finishCode()
        await mac.sync()
        let real = try #require(try await mac.look().copies.first)
        try await world.service.writeKeyCopies(
            SignedKeyCopy(
                text: real.text, madeAt: real.madeAt + (changed == "date" ? 9_000_000 : 0),
                replaces: changed == "list" ? KeyBackup(text: "hqr1.x", milliseconds: 0).id : "",
                signature: changed == "signature" ? "as2.x" : real.signature))
        // The Mac is gone.
        for kind in [DeviceKind.ipad, .iphone] {
            let holder = try await device(kind)
            await holder.model.start()
            try await holder.model.recover(typed: code.formatted)
            await holder.sync()
            try await holder.model.check(typed: code.formatted)
            let there = try await holder.look().copies
            let saved = try await holder.saved
            #expect(there.contains { $0.unproven == saved.first })
            #expect(Set(there.map(\.text)) == [real.text])
        }
    }

    @Test("A copy that goes there once an older key has arrived can still be checked by whoever its code lets in")
    func signedWithAnotherKey() async throws {
        let mac = try await mac(with: [key])
        await mac.model.start()
        mac.device.onLine { _, _, _ in throw Device.Unreachable() }
        #expect(await mac.model.makeNewCode())
        let code = try await mac.finishCode()
        // An older key arrives, and signs everything else from then on.
        mac.store.arrive(.generate(), madeAt: world.time - 2 * day)
        await mac.model.refresh()
        mac.device.onLine(nil)
        await mac.sync()
        #expect(mac.model.notice == .newRecoveryCodeNeeded)

        let pad = try await device(.ipad)
        await pad.model.start()
        try await pad.model.recover(typed: code.formatted)
        await pad.sync()
        try await pad.model.check(typed: code.formatted)
        #expect(try await pad.saved == mac.saved)
        #expect(try await pad.look().copies.map(\.unproven) == mac.saved)
    }

    // MARK: - Whether Atrium was set up before

    @Test("A device is the first until another one signs in, and for good only if there was none")
    func isFirst() async throws {
        let mac = try await mac()
        #expect(try await mac.look().isFirst)
        let phone = try await device(.iphone)
        #expect(try await !mac.look().isFirst)
        #expect(try await !phone.look().isFirst)
        try await phone.device.access.signOut()
        #expect(try await !mac.look().isFirst)
        await #expect(throws: KeyCopyProblem.signedOut) { try await phone.look() }
    }

    @Test("A locked copy or a synced item says that Atrium was set up, also to the device that sent it")
    func isFirstWithData() async throws {
        let mac = try await mac(with: [key])
        try await mac.manager.saveRecoveryCode(.generate())
        #expect(try await !mac.look().isFirst)

        try await world.service.writeKeyCopies()
        let keyless = try await self.mac()
        #expect(try await !keyless.look().isFirst, "Another device signed in before this one")
    }

    @Test("Once the data was put back in time, the service still knows of the other devices and the copy")
    func isFirstAfterRewind() async throws {
        let mac = try await mac(with: [key])
        try await world.service.copy()
        try await mac.device.add("notes", ["title": "typed"])
        #expect(await mac.device.sync() == .done)
        #expect(try await !mac.look().isFirst)
        try await world.service.rewind()
        // Nothing is left that says so. A device without the key would ask the owner.
        #expect(try await mac.look().isFirst)

        try await mac.manager.saveRecoveryCode(.generate())
        try await mac.look()
        try await world.service.rewind()
        #expect(try await !mac.look().isFirst)
        try await world.service.writeKeyCopies()
        let phone = try await device(.iphone)
        #expect(try await !phone.look().isFirst)
        await phone.model.start()
        try await until("the iPhone waits for its key") { phone.model.screen == .waiting }
        #expect(try phone.store.keys().isEmpty)
    }
}
