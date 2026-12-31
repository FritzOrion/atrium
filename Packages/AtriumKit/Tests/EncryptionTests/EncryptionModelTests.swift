import Foundation
import Sealing
import Testing

@testable import Encryption
@testable import Persistence

@MainActor
@Suite("Setting up encryption")
struct SetupTests {
    @Test("Until Atrium has read the keys, it shows nothing; then a device with no key asks")
    func asks() async throws {
        let device = try TestDevice()
        let model = device.launch()
        #expect(model.status == .loading)
        #expect(model.screen == nil)
        #expect(model.notice == nil)

        await model.start()
        #expect(model.status == .noKey)
        #expect(model.screen == .ask)
        #expect(model.notice == nil)
    }

    @Test("The first device makes a key, then shows a code, which isn't saved until the check passes")
    func firstDevice() async throws {
        let device = try TestDevice()
        let model = await device.started()
        try await model.setUpFirstDevice()

        let stored = try device.store.keys()
        #expect(stored.count == 1)
        #expect(stored.first?.madeAt == TestDevice.monday)
        let newCode = NewCode(code: TestDevice.codes[0], reason: .setup, checkedGroups: [2, 5])
        #expect(model.status == .ready(keys: stored.map(\.key.id), code: .none))
        #expect(model.screen == .code(newCode))
        #expect(model.notice == nil, "Today says nothing while the code shows")
        #expect(try device.savedCopies() == [])

        model.codeWrittenDown()
        #expect(model.screen == .check(newCode))
        model.showCodeAgain()
        #expect(model.screen == .code(newCode))
        model.codeWrittenDown()

        var typed = typedGroups(of: newCode.code)
        typed[1] = "ZZZZ"
        await #expect(throws: EncryptionError.groupsDontMatch([5])) {
            try await model.finishNewCode(typedGroups: typed)
        }
        #expect(try device.savedCopies() == [])
        #expect(model.screen == .check(newCode))

        try await model.finishNewCode(typedGroups: typedGroups(of: newCode.code))
        #expect(model.status == .ready(keys: stored.map(\.key.id), code: .complete(madeAt: TestDevice.monday)))
        #expect(model.screen == nil)
        #expect(model.notice == nil)
        let backup = try #require(try device.savedCopies().first)
        #expect(try backup.lockedKeys.get().unlock(with: newCode.code) == stored.map(\.key))
    }

    @Test("Both groups can be wrong, and a missing group is wrong")
    func bothGroupsWrong() async throws {
        let device = try TestDevice()
        let model = await device.started()
        try await model.setUpFirstDevice()
        model.codeWrittenDown()
        await #expect(throws: EncryptionError.groupsDontMatch([2, 5])) {
            try await model.finishNewCode(typedGroups: ["AAAA", "BBBB"])
        }
        await #expect(throws: EncryptionError.groupsDontMatch([5])) {
            try await model.finishNewCode(typedGroups: [TestDevice.codes[0].groups[2]])
        }
    }

    @Test("The first setup's code can't be put off")
    func setupCantCancel() async throws {
        let device = try TestDevice()
        let model = await device.started()
        try await model.setUpFirstDevice()
        model.cancelNewCode()
        #expect(model.newCode?.reason == .setup)
    }

    @Test("A key that arrived before the owner answered is kept, and still gets a code")
    func keyArrivedFirst() async throws {
        let device = try TestDevice()
        let model = await device.started()
        let arrived = ContentKey.generate()
        device.store.arrive(arrived, madeAt: TestDevice.monday)

        try await model.setUpFirstDevice()
        #expect(try device.store.keys().map(\.key) == [arrived])
        #expect(model.newCode?.reason == .setup)
    }

    @Test("A key whose code another device made needs no new code")
    func keyArrivedWithCode() async throws {
        let first = try TestDevice()
        let firstModel = await first.started()
        try await firstModel.setUpFirstDevice()
        try await firstModel.finishNewCode(typedGroups: typedGroups(of: TestDevice.codes[0]))

        let second = try first.newDevice()
        let model = await second.started()
        for stored in try first.store.keys() {
            second.store.arrive(stored.key, madeAt: stored.madeAt)
        }
        try await model.setUpFirstDevice()
        #expect(model.newCode == nil)
        #expect(model.screen == nil)
    }

    @Test("If setup stops before the check, Today asks to finish it, with a new code after the owner's check")
    func stoppedHalfway() async throws {
        let device = try TestDevice()
        let first = await device.started()
        try await first.setUpFirstDevice()
        let firstCode = try #require(first.newCode?.code)

        // Atrium quits and opens again.
        let model = await device.started()
        #expect(model.screen == nil)
        #expect(model.notice == .finishRecoveryCode)

        device.ownerCheck.passes = false
        await model.act(on: .finishRecoveryCode)
        #expect(model.newCode == nil)
        #expect(device.ownerCheck.asked == 1)

        device.ownerCheck.passes = true
        await model.act(on: .finishRecoveryCode)
        let newCode = try #require(model.newCode)
        #expect(newCode.reason == .finish)
        #expect(newCode.code != firstCode, "Nobody may have written the first code down")
        #expect(model.screen == .code(newCode))
        #expect(model.notice == nil)

        model.cancelNewCode()
        #expect(model.newCode == nil)
        #expect(model.notice == .finishRecoveryCode)
    }

    @Test("Nothing happens before Atrium has opened its database")
    func notReady() async throws {
        let device = try TestDevice()
        let model = device.launch()
        await #expect(throws: EncryptionError.notReady) { try await model.setUpFirstDevice() }
        await #expect(throws: EncryptionError.notReady) { try await model.recover(typed: "") }
        #expect(await model.makeNewCode() == false)
    }
}

@MainActor
@Suite("One step at a time")
struct BusyTests {
    @Test("While the owner's check is open, other steps wait their turn")
    func busy() async throws {
        let device = try TestDevice()
        let model = await device.started()
        try await model.setUpFirstDevice()
        try await model.finishNewCode(typedGroups: typedGroups(of: TestDevice.codes[0]))

        device.ownerCheck.holds = true
        async let shows = model.makeNewCode(fromSettings: true)
        #expect(await eventually { device.ownerCheck.asked == 1 })
        #expect(model.isWorking)
        await #expect(throws: EncryptionError.busy) {
            try await model.check(typed: TestDevice.codes[0].formatted)
        }
        #expect(await model.makeNewCode() == false)
        #expect(device.ownerCheck.asked == 1, "A second request doesn't ask again")

        device.ownerCheck.release()
        #expect(await shows)
        #expect(!model.isWorking)
        #expect(model.newCode?.reason == .replace)
    }
}

@MainActor
@Suite("Waiting for the key and recovering")
struct WaitingTests {
    @Test("“Yes, I have” waits, and Atrium remembers it on this device")
    func waits() async throws {
        let device = try TestDevice()
        let model = await device.started()
        model.waitForKey()
        #expect(model.screen == .waiting)
        #expect(model.notice == nil)

        let relaunched = await device.started()
        #expect(relaunched.expectsExistingKey)
        #expect(relaunched.screen == .waiting)

        relaunched.backToQuestion()
        #expect(relaunched.screen == .ask)
        #expect(await device.started().screen == .ask)
    }

    @Test("Looking around closes the screen, and Today shows a notice that opens it again")
    func looksAround() async throws {
        let device = try TestDevice(expectsExistingKey: true)
        let model = await device.started()
        model.hideWaitingScreen()
        #expect(model.screen == nil)
        #expect(model.notice == .waitingForKey)

        await model.act(on: .waitingForKey)
        #expect(model.screen == .waiting)
        #expect(model.notice == nil)
    }

    @Test("The key arrives while Atrium checks, and the screen and notice go")
    func keyArrives() async throws {
        let device = try TestDevice(expectsExistingKey: true)
        let model = await device.started()
        model.hideWaitingScreen()
        let key = ContentKey.generate()
        device.store.arrive(key, madeAt: TestDevice.monday)

        #expect(await eventually { model.status == .ready(keys: [key.id], code: .none) })
        #expect(model.screen == nil)
        #expect(model.notice == nil, "A device that waited for its key doesn't ask for a code")
        #expect(!model.isWaitingScreenHidden)
    }

    @Test("Atrium looks for the key only while it waits for one")
    func pollsOnlyWhileWaiting() async throws {
        let device = try TestDevice()
        let model = await device.started()
        let key = ContentKey.generate()
        device.store.arrive(key, madeAt: TestDevice.monday)
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.status == .noKey, "Without “Yes, I have”, the key shows only after a refresh")

        await model.refresh()
        #expect(model.status == .ready(keys: [key.id], code: .none))
    }

    @Test("The recovery code brings the key back")
    func recovers() async throws {
        let first = try TestDevice()
        let firstModel = await first.started()
        try await firstModel.setUpFirstDevice()
        try await firstModel.finishNewCode(typedGroups: typedGroups(of: TestDevice.codes[0]))
        let key = try #require(try first.store.keys().first?.key)

        let device = try first.newDevice()
        let model = await device.started()
        model.waitForKey()
        model.showRecovery()
        #expect(model.screen == .recover)
        #expect(model.notice == nil)

        await #expect(throws: EncryptionError.notACode(.typo)) {
            try await model.recover(typed: "0123-4567-89AB-CDEF-GHJK-MNPQ-RSXW")
        }
        await #expect(throws: EncryptionError.keys(.lockedKeys(.wrongCode))) {
            try await model.recover(typed: TestDevice.codes[1].formatted)
        }
        #expect(model.screen == .recover)

        try await model.recover(typed: " 0123 4567 89ab cdef ghjk mnpq rswx ")
        #expect(model.status == .ready(keys: [key.id], code: .complete(madeAt: TestDevice.monday)))
        #expect(model.screen == nil)
        #expect(try device.store.keys().map(\.key) == [key])
    }

    @Test("If only the first of two keys gets stored, the code's screen stays, and Today brings the owner back to it")
    func stopsHalfway() async throws {
        let first = try TestDevice([.init(key: .generate(), madeAt: TestDevice.monday)])
        first.store.arrive(.generate(), madeAt: TestDevice.tuesday)
        let firstModel = await first.started()
        #expect(await firstModel.makeNewCode())
        try await firstModel.finishNewCode(typedGroups: typedGroups(of: TestDevice.codes[0]))
        let keys = try first.store.keys().map(\.key.id)

        let device = try first.newDevice()
        let model = await device.started()
        model.waitForKey()
        model.showRecovery()
        device.store.failWhenAdding(with: .failed(-1), after: 1)
        await #expect(throws: EncryptionError.keys(.keyStore(.failed(-1)))) {
            try await model.recover(typed: TestDevice.codes[0].formatted)
        }
        #expect(await eventually { model.status != .noKey })
        #expect(model.status == .ready(keys: [keys[0]], code: .missingKey(madeAt: TestDevice.monday)))
        #expect(model.screen == .recover)
        #expect(model.notice == nil)

        model.backToWaiting()
        #expect(model.screen == nil)
        #expect(model.notice == .keyMissing)
        let relaunched = await device.started()
        #expect(relaunched.notice == .keyMissing)

        // A new code can't open the missing key, so its screen never says that the old one stops working.
        #expect(await relaunched.makeNewCode())
        let screen = RecoveryCodeScreen(model: relaunched, newCode: try #require(relaunched.newCode))
        #expect(screen.message.contains("Keep your older codes too"))
        #expect(!screen.message.contains("stops working"))
        relaunched.cancelNewCode()

        device.store.failWhenAdding(with: nil)
        await relaunched.act(on: .keyMissing)
        #expect(relaunched.screen == .recover)
        try await relaunched.recover(typed: TestDevice.codes[0].formatted)
        #expect(relaunched.status == .ready(keys: keys, code: .complete(madeAt: TestDevice.monday)))
        #expect(relaunched.screen == nil)
        #expect(relaunched.notice == nil)
        #expect(await eventually { model.notice == nil }, "The first model still looks for the key")
    }

    @Test("A code that opens only one of two keys brings that one, and Today asks for the other's code")
    func opensOneOfTwo() async throws {
        let first = StoredKey(key: .generate(), madeAt: TestDevice.monday)
        let second = StoredKey(key: .generate(), madeAt: TestDevice.tuesday)
        let device = try TestDevice(expectsExistingKey: true)
        // Two devices made these without knowing of each other.
        try device.save([
            KeyBackup(
                LockedKeys.lock([first.key], with: TestDevice.codes[0]), madeAt: TestDevice.monday, replacing: []),
            KeyBackup(
                LockedKeys.lock([first.key, second.key], with: TestDevice.codes[1]), madeAt: TestDevice.tuesday,
                replacing: []),
        ])
        let model = await device.started()
        model.showRecovery()
        try await model.recover(typed: TestDevice.codes[0].formatted)
        #expect(model.status == .ready(keys: [first.key.id], code: .missingKey(madeAt: TestDevice.tuesday)))
        #expect(model.screen == nil)
        #expect(model.notice == .keyMissing)

        await model.act(on: .keyMissing)
        await #expect(throws: EncryptionError.keyStillMissing) {
            try await model.recover(typed: TestDevice.codes[0].formatted)
        }
        #expect(model.screen == .recover)
        try await model.recover(typed: TestDevice.codes[1].formatted)
        #expect(
            model.status == .ready(keys: [first.key.id, second.key.id], code: .incomplete(madeAt: TestDevice.tuesday)))
        #expect(model.screen == nil)
        // The first code still opens only one of them, so one code for both is needed.
        #expect(model.notice == .newRecoveryCodeNeeded)
    }

    @Test("Without the locked copy, the code can't bring the key back yet")
    func noBackup() async throws {
        let device = try TestDevice(expectsExistingKey: true)
        let model = await device.started()
        model.showRecovery()
        await #expect(throws: EncryptionError.keys(.noBackup)) {
            try await model.recover(typed: TestDevice.codes[0].formatted)
        }
        model.backToWaiting()
        #expect(model.screen == .waiting)
    }
}

@MainActor
@Suite("The recovery code, later")
struct RecoveryCodeLaterTests {
    /// A device set up with the first test code, on Monday.
    func setUp() async throws -> (TestDevice, EncryptionModel) {
        let device = try TestDevice()
        let model = await device.started()
        try await model.setUpFirstDevice()
        try await model.finishNewCode(typedGroups: typedGroups(of: TestDevice.codes[0]))
        return (device, model)
    }

    @Test("Checking a code changes nothing")
    func checks() async throws {
        let (device, model) = try await setUp()
        let before = try device.savedCopies()
        try await model.check(typed: TestDevice.codes[0].formatted.lowercased())
        await #expect(throws: EncryptionError.keys(.lockedKeys(.wrongCode))) {
            try await model.check(typed: TestDevice.codes[2].formatted)
        }
        await #expect(throws: EncryptionError.notACode(.wrongLength(4))) {
            try await model.check(typed: "7KQ4")
        }
        #expect(try device.savedCopies() == before)
    }

    @Test("A new code from Settings needs the owner's check, shows over Settings, and replaces the old one")
    func replaces() async throws {
        let (device, model) = try await setUp()
        device.ownerCheck.passes = false
        #expect(await model.makeNewCode(fromSettings: true) == false)
        #expect(model.newCode == nil)

        device.ownerCheck.passes = true
        #expect(await model.makeNewCode(fromSettings: true))
        let newCode = try #require(model.newCode)
        #expect(newCode.reason == .replace)
        #expect(model.settingsScreen == .code(newCode))
        #expect(model.screen == nil, "It shows over Settings, not over the window")
        #expect(model.hasRecoveryCode)

        model.cancelNewCode()
        #expect(model.settingsScreen == nil)
        try await model.check(typed: TestDevice.codes[0].formatted)

        #expect(await model.makeNewCode(fromSettings: true))
        let replacement = try #require(model.newCode)
        device.clock.set(TestDevice.tuesday)
        model.codeWrittenDown()
        #expect(model.settingsScreen == .check(replacement))
        try await model.finishNewCode(typedGroups: typedGroups(of: replacement.code))

        #expect(model.settingsScreen == nil)
        guard case .ready(_, .complete(let madeAt)) = model.status else {
            Issue.record("Expected a complete code, not \(model.status)")
            return
        }
        #expect(madeAt == TestDevice.tuesday)
        try await model.check(typed: replacement.code.formatted)
        await #expect(throws: EncryptionError.keys(.lockedKeys(.wrongCode))) {
            try await model.check(typed: TestDevice.codes[0].formatted)
        }
    }

    @Test("A second key needs a new code that covers both")
    func secondKey() async throws {
        let (device, model) = try await setUp()
        device.store.arrive(.generate(), madeAt: TestDevice.tuesday)
        await model.refresh()
        guard case .ready(let keys, .incomplete) = model.status else {
            Issue.record("Expected a code that doesn't cover every key, not \(model.status)")
            return
        }
        #expect(keys.count == 2)
        #expect(model.notice == .newRecoveryCodeNeeded)

        await model.act(on: .newRecoveryCodeNeeded)
        let newCode = try #require(model.newCode)
        #expect(newCode.reason == .finish)
        model.codeWrittenDown()
        try await model.finishNewCode(typedGroups: typedGroups(of: newCode.code))
        #expect(model.notice == nil)
        let backup = try #require(try device.savedCopies().first)
        #expect(try backup.lockedKeys.get().keyIDs == keys)
    }
}

@MainActor
@Suite("When the keychain or the database fails")
struct FailureTests {
    @Test("A build that can't use iCloud Keychain asks nothing and shows no notice")
    func unavailable() async throws {
        let device = try TestDevice(failure: .unavailable)
        let model = await device.started()
        #expect(model.status == .unavailable)
        #expect(model.screen == nil)
        #expect(model.notice == nil)
    }

    @Test(
        "A keychain that fails shows a notice whose button tries again", arguments: [KeyStoreError.locked, .failed(-1)])
    func keychainFails(error: KeyStoreError) async throws {
        let device = try TestDevice(failure: error)
        let model = await device.started()
        #expect(model.status == .failed(error == .locked ? .keychainLocked : .keychain))
        #expect(model.screen == nil)
        #expect(model.notice == .keyUnreachable)

        device.store.fail(with: nil)
        await model.act(on: .keyUnreachable)
        #expect(model.status == .noKey)
        #expect(model.screen == .ask)
    }

    @Test("A database that doesn't open shows a notice, and Atrium tries again")
    func databaseFails() async throws {
        let device = try TestDevice()
        let attempts = Attempts()
        let model = EncryptionModel(
            open: { [store = device.store, database = device.database, keys = device.keys] in
                guard attempts.next() > 1 else { throw CocoaError(.fileReadCorruptFile) }
                return KeyManager(store: store, database: database, keys: keys, mirror: SealedMirror([]))
            },
            memory: .inMemory(),
            ownerCheck: StubOwnerCheck()
        )
        await model.start()
        #expect(model.status == .failed(.database))
        #expect(model.notice == .databaseFailed)
        await #expect(throws: EncryptionError.notReady) { try await model.setUpFirstDevice() }

        await model.act(on: .databaseFailed)
        #expect(attempts.count == 2)
        #expect(model.status == .noKey)
        await model.start()
        #expect(attempts.count == 2, "Once open, it stays open")
    }
}
