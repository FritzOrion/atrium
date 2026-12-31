import Foundation
import Sealing
import Testing

@testable import Encryption
@testable import Persistence

@MainActor
@Suite("Whether Atrium was set up before, as the sync service says")
struct SetUpBeforeTests {
    @Test("If no other device came first, the owner is asked, because Atrium may have been used before it could sync")
    func first() async throws {
        let service = try MadeUpKeyCopies { $0.isFirst = true }
        let device = try TestDevice(service: service)
        let model = await device.started()
        #expect(await eventually { service.now.looks == 1 && !model.isAskingService })
        #expect(model.screen == .ask)
        #expect(try device.store.keys().isEmpty)
        await model.refresh()
        #expect(model.screen == .ask)
        #expect(service.now.looks == 1)
        try await model.setUpFirstDevice()
        #expect(model.newCode?.reason == .setup)
    }

    @Test("Another device waits for the key and remembers that, and the owner can still go back to the question")
    func another() async throws {
        let service = try MadeUpKeyCopies()
        let device = try TestDevice(service: service)
        let model = await device.started()
        #expect(await eventually { model.screen == .waiting })
        #expect(try device.store.keys().isEmpty)

        model.backToQuestion()
        #expect(model.screen == .ask)
        // Atrium comes to the front again. The service would give the same answer, and take the question away.
        await model.refresh()
        #expect(model.screen == .ask)
        #expect(service.now.looks == 1)
        try await model.setUpFirstDevice()
        #expect(model.newCode?.reason == .setup)
    }

    @Test("A device that waits already asks nothing, and going back from there shows the question")
    func waitsAlready() async throws {
        let service = try MadeUpKeyCopies()
        let device = try TestDevice(expectsExistingKey: true, service: service)
        let model = await device.started()
        #expect(model.screen == .waiting)
        model.backToQuestion()
        await model.refresh()
        #expect(model.screen == .ask)
        #expect(service.now.looks == 0)
    }

    @Test("Until the service has answered, the question doesn't show, and Atrium opens all the same")
    func untilAnswered() async throws {
        let service = try MadeUpKeyCopies { $0.holds = true }
        let model = await (try TestDevice(service: service)).started()
        #expect(model.status == .noKey)
        #expect(model.screen == nil)
        #expect(model.notice == nil)
        #expect(await eventually { service.now.looks == 1 })
        #expect(model.screen == nil)
        service.set { $0.holds = false }
        #expect(await eventually { model.screen == .waiting })
    }

    @Test(
        "If the service can't be asked, the question shows",
        arguments: [KeyCopyProblem.cantConnect, .clockWrong, .failed, .signedOut])
    func cantAsk(problem: KeyCopyProblem) async throws {
        let device = try TestDevice(service: MadeUpKeyCopies { $0.problem = problem })
        let model = await device.started()
        #expect(await eventually { model.screen == .ask })
        #expect(try device.store.keys().isEmpty)
        // A second try starts with the next launch or sign-in, not under the owner's finger.
        await model.refresh()
        #expect(model.screen == .ask)
    }

    @Test(
        "“No, this is my first” makes no key if another device came first after all",
        arguments: [KeyCopyProblem.cantConnect, nil])
    func cameLater(problem: KeyCopyProblem?) async throws {
        // The service couldn't say so when the question came up, or that device made its key since.
        let service = try MadeUpKeyCopies {
            $0.problem = problem
            $0.isFirst = true
        }
        let device = try TestDevice(service: service)
        let model = await device.started()
        #expect(await eventually { model.screen == .ask })
        service.set {
            $0.problem = nil
            $0.isFirst = false
        }
        try await model.setUpFirstDevice()
        #expect(model.screen == .waiting)
        #expect(model.newCode == nil)
        #expect(try device.store.keys().isEmpty)
        // The owner still has the last word.
        model.backToQuestion()
        try await model.setUpFirstDevice()
        #expect(model.newCode?.reason == .setup)
        #expect(try device.store.keys().count == 1)
    }

    @Test(
        "While the service can't say whether another device came first, no key is made, and the owner hears why",
        arguments: [
            (KeyCopyProblem.cantConnect, "internet"), (.clockWrong, "clock"), (.failed, "sync service"),
        ])
    func stillCantAsk(problem: KeyCopyProblem, word: String) async throws {
        let device = try TestDevice(service: MadeUpKeyCopies { $0.problem = problem })
        let model = await device.started()
        #expect(await eventually { model.screen == .ask })
        let error = await #expect(throws: EncryptionError.self) { try await model.setUpFirstDevice() }
        #expect(error == .cantAskIfFirst(problem))
        #expect(error?.message.contains(word) == true)
        #expect(model.screen == .ask)
        #expect(!model.isWorking)
        #expect(try device.store.keys().isEmpty)
        // A service that never answers can't keep the owner out.
        model.waitForKey()
        model.backToQuestion()
        try await model.setUpFirstDevice()
        #expect(model.newCode?.reason == .setup)
    }

    @Test(
        "A signed-out device asks the owner, and signing in answers the question unless this is the first device",
        arguments: [true, false])
    func signsIn(isFirst: Bool) async throws {
        let service = try MadeUpKeyCopies(isSignedIn: false) { $0.isFirst = isFirst }
        let model = await (try TestDevice(service: service)).started()
        #expect(model.screen == .ask)
        await model.refresh()
        #expect(service.now.looks == 0)

        try service.login.signIn(with: service.login.keyToTry())
        #expect(await eventually { service.now.looks == 1 && !model.isAskingService })
        #expect(model.screen == (isFirst ? .ask : .waiting))
    }

    @Test("If the key arrives before the answer, it counts, whatever the service says", arguments: [true, false])
    func keyArrives(isFirst: Bool) async throws {
        let service = try MadeUpKeyCopies {
            $0.holds = true
            $0.isFirst = isFirst
        }
        let device = try TestDevice(service: service)
        let model = await device.started()
        let key = ContentKey.generate()
        device.store.arrive(key, madeAt: TestDevice.monday)
        await model.refresh()
        service.set { $0.holds = false }
        #expect(await eventually { !model.isAskingService })
        #expect(model.status == .ready(keys: [key.id], code: .none))
        #expect(model.newCode == nil)
        #expect(try device.store.keys().count == 1)
    }

    @Test(
        "A device that has a locked copy had the key once, so it waits, whatever the service says",
        arguments: [true, false])
    func hasCopy(isSignedIn: Bool) async throws {
        let service = try MadeUpKeyCopies(isSignedIn: isSignedIn) { $0.isFirst = true }
        let device = try TestDevice(service: service)
        try device.save([
            KeyBackup(
                LockedKeys.lock([.generate()], with: TestDevice.codes[1]), madeAt: TestDevice.monday, replacing: [])
        ])
        let model = await device.started()
        #expect(model.screen == .waiting)
        #expect(service.now.looks == 0)
        try await model.recover(typed: TestDevice.codes[1].formatted)
        #expect(model.screen == nil)
    }

    @Test("The owner can still say that they lost both the key and the code")
    func hasCopyButGoesBack() async throws {
        let device = try TestDevice()
        try device.save([
            KeyBackup(LockedKeys.lock([.generate()], with: .generate()), madeAt: TestDevice.monday, replacing: [])
        ])
        let model = await device.started()
        model.backToQuestion()
        await model.refresh()
        #expect(model.screen == .ask)
        try await model.setUpFirstDevice()
        #expect(model.newCode?.reason == .setup)
    }

    @Test("While the keychain is locked nobody is asked, and the service answers once it opens")
    func lockedKeychain() async throws {
        let service = try MadeUpKeyCopies()
        let device = try TestDevice(failure: .locked, service: service)
        let model = await device.started()
        #expect(service.now.looks == 0)
        device.store.fail(with: nil)
        await model.refresh()
        #expect(await eventually { model.screen == .waiting })
    }
}

@MainActor
@Suite("The recovery code with a sync service")
struct RecoveryWithServiceTests {
    let code = TestDevice.codes[0]
    let key = ContentKey.generate()

    /// The owner's copy as the service holds it.
    func copy(madeAt date: Date = TestDevice.monday, with code: RecoveryCode? = nil) async throws -> SignedKeyCopy {
        let other = try TestDevice([StoredKey(key: key, madeAt: TestDevice.monday)], service: MadeUpKeyCopies())
        let manager = KeyManager(
            store: other.store, database: other.database, keys: other.keys, mirror: SealedMirror([]), now: { date })
        try await manager.saveRecoveryCode(code ?? self.code)
        return try #require(try await manager.settle(with: [])?.put.first)
    }

    /// A device without a key, whose owner is typing the code.
    func recovering(_ service: MadeUpKeyCopies, with backup: KeyBackup? = nil) async throws -> (
        TestDevice, EncryptionModel
    ) {
        let device = try TestDevice(expectsExistingKey: true, service: service)
        if let backup { try device.save([backup]) }
        let model = await device.started()
        model.showRecovery()
        return (device, model)
    }

    @Test("The code opens the service's copy, which is saved, and the key is there for sync to start")
    func opens() async throws {
        let there = try await copy()
        let (device, model) = try await recovering(MadeUpKeyCopies { $0.copies = [there] })
        await #expect(throws: EncryptionError.keys(.lockedKeys(.wrongCode))) {
            try await model.recover(typed: TestDevice.codes[1].formatted)
        }
        #expect(try device.savedCopies() == [])
        #expect(device.keys.keyring == nil)
        #expect(model.screen == .recover)

        try await model.recover(typed: code.formatted)
        #expect(model.status == .ready(keys: [key.id], code: .complete(madeAt: TestDevice.monday)))
        #expect(model.screen == nil)
        #expect(device.keys.keyring?.current == key)
        #expect(try device.savedCopies().map(\.text) == [there.text])
    }

    @Test(
        "Without a copy here, it says why the service couldn't be asked",
        arguments: [KeyCopyProblem.cantConnect, .clockWrong, .failed])
    func cantAsk(problem: KeyCopyProblem) async throws {
        let (_, model) = try await recovering(MadeUpKeyCopies { $0.problem = problem })
        let error = await #expect(throws: EncryptionError.self) { try await model.recover(typed: code.formatted) }
        #expect(error == .service(problem))
        let word = [.cantConnect: "connection", .clockWrong: "clock", .failed: "sync service"][problem] ?? ""
        #expect(error?.message.contains(word) == true)
        #expect(!model.isWorking)
    }

    @Test("Without a connection, the copy on this device has to do")
    func offline() async throws {
        let here = try await copy()
        let backup = KeyBackup(text: here.text, madeAt: TestDevice.monday)
        let (_, model) = try await recovering(MadeUpKeyCopies { $0.problem = .cantConnect }, with: backup)
        // Another device may have made that code, so Atrium doesn't call it wrong.
        await #expect(throws: EncryptionError.notOpenedHere(.cantConnect)) {
            try await model.recover(typed: TestDevice.codes[1].formatted)
        }
        try await model.recover(typed: code.formatted)
        #expect(model.status == .ready(keys: [key.id], code: .complete(madeAt: TestDevice.monday)))
        await #expect(throws: EncryptionError.notOpenedHere(.cantConnect)) {
            try await model.check(typed: TestDevice.codes[1].formatted)
        }
        try await model.check(typed: code.formatted)
    }

    @Test("If there's no copy anywhere, it says so, and signed out it says what helps", arguments: [true, false])
    func noCopy(isSignedIn: Bool) async throws {
        let (_, model) = try await recovering(MadeUpKeyCopies(isSignedIn: isSignedIn))
        await #expect(throws: isSignedIn ? EncryptionError.keys(.noBackup) : .service(.signedOut)) {
            try await model.recover(typed: code.formatted)
        }
    }

    @Test(
        "What stopped Atrium from asking about a code, in words that say what to do",
        arguments: [
            (KeyCopyProblem.cantConnect, "connect to the internet"), (.clockWrong, "set the right time"),
            (.signedOut, "sign in to sync"), (.failed, "try again later"),
        ])
    func whatHelps(problem: KeyCopyProblem, words: String) {
        let error = EncryptionError(.lockedKeys(.wrongCode), notAsked: problem)
        #expect(error == .notOpenedHere(problem))
        #expect(error.message.contains(words))
        // Nobody's answer would change these.
        let newer = KeyManagerError.lockedKeys(.unsupportedVersion("hqr2"))
        #expect(EncryptionError(newer, notAsked: problem) == .keys(newer))
        #expect(EncryptionError(.keyStore(.locked), notAsked: problem) == .keys(.keyStore(.locked)))
        #expect(EncryptionError(.lockedKeys(.wrongCode), notAsked: nil) == .keys(.lockedKeys(.wrongCode)))
    }

    @Test("The service's code works, though this device has another copy")
    func anotherThere() async throws {
        let there = try await copy(madeAt: TestDevice.tuesday, with: TestDevice.codes[1])
        let here = try await copy()
        let (device, model) = try await recovering(
            MadeUpKeyCopies { $0.copies = [there] }, with: KeyBackup(text: here.text, madeAt: TestDevice.monday))
        try await model.recover(typed: TestDevice.codes[1].formatted)
        #expect(model.status == .ready(keys: [key.id], code: .complete(madeAt: TestDevice.tuesday)))
        #expect(try device.savedCopies().map(\.text) == [there.text, here.text])
    }
}

@MainActor
@Suite("When a device looks at the service's locked copy")
struct LookingTests {
    let service: MadeUpKeyCopies
    let device: TestDevice
    let model: EncryptionModel

    /// A device with a key, whose Today asks to finish the recovery code.
    init() async throws {
        service = try MadeUpKeyCopies()
        device = try TestDevice([StoredKey(key: .generate(), madeAt: TestDevice.monday)], service: service)
        model = await device.started()
        #expect(model.notice == .finishRecoveryCode)
        #expect(service.now.looks == 0)
    }

    /// Syncs end well for this long, every 5 seconds, as in front of the owner.
    /// - Returns: How often the device looked.
    func syncs(for seconds: Double) async -> Int {
        let before = service.now.looks
        for _ in 0..<Int(seconds / 5) {
            await model.syncEnded()
            service.set { $0.time += 5 }
        }
        return service.now.looks - before
    }

    /// Another device with the same key made this code, in place of those that the service had.
    func makeCodeElsewhere(_ code: RecoveryCode, at date: Date) async throws {
        let other = try TestDevice(device.store.keys())
        try other.save(service.now.copies.map(\.unproven))
        let manager = KeyManager(
            store: other.store, database: other.database, keys: other.keys, mirror: SealedMirror([]), now: { date })
        try await manager.saveRecoveryCode(code)
        let copies = try #require(try await manager.settle(with: [])?.put)
        service.set { $0.copies = copies }
    }

    @Test("After the first good sync, then once an hour")
    func hourly() async throws {
        #expect(await syncs(for: 60) == 1)
        #expect(await syncs(for: 3 * 3600) == 3)
    }

    @Test("What another device made shows at once: Today's notice goes, and the date in Settings changes")
    func shows() async throws {
        try await makeCodeElsewhere(TestDevice.codes[0], at: TestDevice.monday)
        await model.syncEnded()
        #expect(model.notice == nil)
        let keys = try device.store.keys().map(\.key.id)
        #expect(model.status == .ready(keys: keys, code: .complete(madeAt: TestDevice.monday)))
        try await makeCodeElsewhere(TestDevice.codes[1], at: TestDevice.tuesday)
        service.set { $0.time += 3600 }
        await model.syncEnded()
        #expect(model.status == .ready(keys: keys, code: .complete(madeAt: TestDevice.tuesday)))
    }

    @Test("A new code reaches the service with the next good sync")
    func newCode() async throws {
        #expect(await syncs(for: 60) == 1)
        await model.act(on: .finishRecoveryCode)
        try await model.finishNewCode(typedGroups: typedGroups(of: TestDevice.codes[0]))
        #expect(service.now.copies == [])
        #expect(await syncs(for: 60) == 1)
        #expect(try service.now.copies.map(\.text) == device.savedCopies().map(\.text))
    }

    @Test("A code made while the device looks isn't forgotten")
    func newCodeMeanwhile() async throws {
        service.set { $0.heldLook = 1 }
        async let looking: Void = model.syncEnded()
        #expect(await eventually { service.now.looks == 1 })
        // The new code's own looks are quick, so it's saved while the first is still under way.
        await model.act(on: .finishRecoveryCode)
        try await model.finishNewCode(typedGroups: typedGroups(of: TestDevice.codes[0]))
        #expect(model.newCode == nil)
        service.set { $0.heldLook = nil }
        await looking
        #expect(await syncs(for: 60) == 1)
        #expect(try service.now.copies.map(\.text) == device.savedCopies().map(\.text))
    }

    @Test(
        "Before a new code is saved, the device looks, so the code replaces one that another device has just made")
    func looksBeforeNewCode() async throws {
        try await makeCodeElsewhere(TestDevice.codes[1], at: TestDevice.tuesday)
        await model.act(on: .finishRecoveryCode)
        try await model.finishNewCode(typedGroups: typedGroups(of: TestDevice.codes[0]))
        await model.syncEnded()
        try await model.check(typed: TestDevice.codes[0].formatted)
        #expect(try service.now.copies.map(\.text) == device.savedCopies().map(\.text))
        #expect(model.notice == nil)
    }

    /// The words that the new code's screen shows.
    var message: String {
        model.newCode.map { RecoveryCodeScreen(model: model, newCode: $0).message } ?? ""
    }

    @Test("The new code's screen says what becomes of the old one once the service has answered, and not before")
    func saysWhatBecomesOfOldCode() async throws {
        try await makeCodeElsewhere(TestDevice.codes[0], at: TestDevice.monday)
        await model.syncEnded()
        #expect(model.hasRecoveryCode)
        service.set { $0.holds = true }
        #expect(await model.makeNewCode(fromSettings: true))
        #expect(!message.contains("old code"))
        service.set { $0.holds = false }
        #expect(await eventually { message.hasSuffix("Your old code stops working when you finish.") })
        model.cancelNewCode()

        // Without a connection, another device's code may be the only one for some key.
        service.set { $0.problem = .cantConnect }
        #expect(await model.makeNewCode(fromSettings: true))
        #expect(!message.contains("old code"))
        #expect(await eventually { message.hasSuffix("Keep your old code until this device has synced.") })
    }

    static let keepOlder = "Keep your older codes too. One of them may open a key that's missing here."

    @Test(
        "A code that only the service knows of may open a key that's missing here, though this device's own opens all of its own",
        arguments: [true, false])
    func keepsOlderCodes(isNewer: Bool) async throws {
        await model.act(on: .finishRecoveryCode)
        try await model.finishNewCode(typedGroups: typedGroups(of: TestDevice.codes[0]))
        await model.syncEnded()
        #expect(model.notice == nil)

        // Another device has only a key of its own, or a newer Atrium.
        let key = ContentKey.generate()
        let text = isNewer ? "hqr2.anything" : try LockedKeys.lock([key], with: .generate()).text
        let copy = try SignedKeyCopy(KeyBackup(text: text, milliseconds: 5), signedWith: key)
        service.set { $0.copies.append(copy) }
        #expect(await model.makeNewCode(fromSettings: true))
        #expect(await eventually { message.hasSuffix(Self.keepOlder) })
        try await model.finishNewCode(typedGroups: typedGroups(of: #require(model.newCode).code))
        await model.syncEnded()
        #expect(service.now.copies.contains(copy))

        // One that's damaged opens nothing.
        let damaged = SignedKeyCopy(text: "hqr1.x", madeAt: 5, signature: copy.signature)
        service.set { $0.copies.replace([copy], with: [damaged]) }
        #expect(await model.makeNewCode(fromSettings: true))
        #expect(await eventually { message.hasSuffix("Your old code stops working when you finish.") })
    }

    @Test("Another device's code opens a key that's missing here, and the new code's screen says to keep it")
    func keepsOldCodeForMissingKey() async throws {
        let here = try device.store.keys()
        let other = try TestDevice(here + [StoredKey(key: .generate(), madeAt: TestDevice.tuesday)])
        let manager = KeyManager(
            store: other.store, database: other.database, keys: other.keys, mirror: SealedMirror([]))
        try await manager.saveRecoveryCode(TestDevice.codes[1])
        let copies = try #require(try await manager.settle(with: [])?.put)
        service.set { $0.copies = copies }
        // Before the look, this device knows of no code at all.
        #expect(await model.makeNewCode())
        #expect(await eventually { message.hasSuffix(Self.keepOlder) })
        try await model.finishNewCode(typedGroups: typedGroups(of: TestDevice.codes[0]))
        #expect(model.notice == .keyMissing)
        try await model.recover(typed: TestDevice.codes[1].formatted)
        #expect(model.notice == .newRecoveryCodeNeeded)
    }

    @Test("If the owner says that a later device is the first, its first code's screen says to keep the older ones")
    func keepsOlderCodesAtSetup() async throws {
        let other = try TestDevice([StoredKey(key: .generate(), madeAt: TestDevice.monday)])
        let manager = KeyManager(
            store: other.store, database: other.database, keys: other.keys, mirror: SealedMirror([]))
        try await manager.saveRecoveryCode(TestDevice.codes[1])
        let copies = try #require(try await manager.settle(with: [])?.put)
        let device = try TestDevice(service: MadeUpKeyCopies { $0.copies = copies })
        let model = await device.started()
        #expect(await eventually { model.screen == .waiting })
        model.backToQuestion()
        try await model.setUpFirstDevice()
        let code = try #require(model.newCode)
        #expect(
            await eventually { RecoveryCodeScreen(model: model, newCode: code).message.hasSuffix(Self.keepOlder) })
    }

    @Test("A code that was made without a connection and one from another device both work, and Today asks for nothing")
    func madeOffline() async throws {
        service.set { $0.problem = .cantConnect }
        await model.act(on: .finishRecoveryCode)
        try await model.finishNewCode(typedGroups: typedGroups(of: TestDevice.codes[0]))
        #expect(model.notice == nil)
        try await makeCodeElsewhere(TestDevice.codes[1], at: TestDevice.tuesday)
        service.set { $0.problem = nil }
        #expect(await syncs(for: 60) == 1)
        #expect(model.notice == nil)
        for code in TestDevice.codes.prefix(2) { try await model.check(typed: code.formatted) }
        #expect(service.now.copies.count == 2)

        #expect(await model.makeNewCode(fromSettings: true))
        let new = try #require(model.newCode)
        try await model.finishNewCode(typedGroups: new.checkedGroups.map { new.code.groups[$0] })
        #expect(await syncs(for: 60) == 1)
        #expect(service.now.copies.count == 1)
        #expect(try service.now.copies.map(\.text) == device.savedCopies().map(\.text))
    }

    @Test("A look that fails is tried again a minute later, not with every check")
    func fails() async throws {
        service.set { $0.problem = .failed }
        #expect(await syncs(for: 60) == 1)
        #expect(await syncs(for: 120) == 2)
        #expect(model.notice == .finishRecoveryCode)
        service.set { $0.problem = nil }
        #expect(await syncs(for: 600) == 1)
    }

    @Test("Another key makes it look again, because it can check more now")
    func anotherKey() async throws {
        #expect(await syncs(for: 60) == 1)
        device.store.arrive(.generate(), madeAt: TestDevice.tuesday)
        await model.refresh()
        #expect(await syncs(for: 60) == 1)
    }

    @Test("Signed out it asks nothing, and signed in again it looks after the first sync")
    func signedOut() async throws {
        #expect(await syncs(for: 60) == 1)
        service.login.signOut(try service.login.keyToTry(), .removed)
        #expect(await eventually { !model.isSignedIn })
        #expect(await syncs(for: 7200) == 0)
        try service.login.signIn(with: service.login.keyToTry())
        #expect(await eventually { model.isSignedIn })
        #expect(await syncs(for: 60) == 1)
    }

    @Test(
        "Settings looks before it checks a code, so the newest one counts, and without a connection this device's does")
    func check() async throws {
        try await makeCodeElsewhere(TestDevice.codes[0], at: TestDevice.monday)
        try await model.check(typed: TestDevice.codes[0].formatted)
        #expect(model.notice == nil)
        try await makeCodeElsewhere(TestDevice.codes[1], at: TestDevice.tuesday)
        service.set { $0.problem = .cantConnect }
        try await model.check(typed: TestDevice.codes[0].formatted)
        service.set { $0.problem = nil }
        await #expect(throws: EncryptionError.keys(.lockedKeys(.wrongCode))) {
            try await model.check(typed: TestDevice.codes[0].formatted)
        }
        // The newer date shows though the check failed.
        let keys = try device.store.keys().map(\.key.id)
        #expect(model.status == .ready(keys: keys, code: .complete(madeAt: TestDevice.tuesday)))
        try await model.check(typed: TestDevice.codes[1].formatted)
    }
}
