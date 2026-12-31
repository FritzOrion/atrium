import Core
import Encryption
import Foundation
import ModuleKit
import Persistence
import Sealing
import Synchronization
import Testing

@testable import Shell
@testable import Sync

/// Sync in the windows and Settings (ADR 0024).
@MainActor
@Suite("Sync in the shell")
struct SyncShellTests {
    /// An app that shows a demo of sync.
    private func app(
        _ demo: SyncDemo, encryption: EncryptionDemo = .ready, launch: LaunchOptions = .none
    ) async -> AppModel {
        let app = AppModel(
            registry: Fixtures.registry(), launch: launch, encryption: .demo(encryption),
            sync: .demo(demo, timeZone: .gmt))
        await app.startData()
        return app
    }

    @Test("Today tells what encryption needs first, then what sync does")
    func order() async {
        let window = Fixtures.window(in: await app(.today, encryption: .banner))
        #expect(
            window.context(for: "today").notices.map(\.id)
                == ["encryption.waiting-for-key", "sync.paused", "sync.refused", "sync.new-device", "sync.kept"])
    }

    @Test("Up to date with every kept text seen, Today has no notice about sync")
    func quiet() async {
        let app = await app(.ready)
        #expect(app.sync?.status == .upToDate)
        await app.sync?.sawKept()
        #expect(Fixtures.window(in: app).context(for: "today").notices.isEmpty)
    }

    /// Encryption on a device without a key, which asks the service with `keyCopies`.
    private func encryption(asking keyCopies: KeyCopyService, expectsKey: Bool) -> EncryptionModel {
        EncryptionModel(
            open: {
                let shared = SharedDatabase(at: {
                    URL.temporaryDirectory.appending(path: "Atrium-test-\(UUID().uuidString).sqlite")
                })
                let opened = try await shared.open()
                return KeyManager(
                    store: InMemoryKeyStore(), database: opened.database, keys: opened.keys, mirror: opened.mirror)
            },
            memory: .inMemory(expectsKey), ownerCheck: DeviceOwnerCheck(), keyCopies: keyCopies)
    }

    @Test("A new device signs in first, and what encryption needs follows without the sheet closing in between")
    func screens() async throws {
        let sync = SyncModel.demo(.signIn, timeZone: .gmt)
        let signIn = try #require(sync.signIn)
        let (looks, look) = AsyncStream.makeStream(of: Void.self)
        let (answers, answer) = AsyncStream.makeStream(of: Void.self)
        let keyCopies = KeyCopyService(login: try #require(sync.access?.login)) { _ in
            look.yield()
            for await _ in answers {}
            return KeyCopyReply(copies: [], isFirst: false)
        }
        let encryption = encryption(asking: keyCopies, expectsKey: false)
        let app = AppModel(registry: Fixtures.registry(), encryption: encryption, sync: sync)
        #expect(app.setupScreens == nil)
        await app.startData()
        #expect(encryption.screen == .ask)
        #expect(app.setupScreens == .signIn)
        #expect(app.canCloseSetupScreens)

        let signingIn = Task { await signIn.signIn() }
        var iterator = looks.makeAsyncIterator()
        _ = await iterator.next()
        // The service is being asked whether another device came first, so encryption has nothing to show yet.
        #expect(encryption.screen == nil)
        #expect(app.setupScreens == .signIn)
        #expect(!app.canCloseSetupScreens)
        app.closeSetupScreens()
        #expect(app.setupScreens == .signIn)
        answer.finish()
        await signingIn.value
        #expect(encryption.screen == .waiting)
        #expect(app.setupScreens == .encryption)
        app.closeSetupScreens()
        #expect(app.setupScreens == nil)
    }

    @Test("“Not now” goes on to what encryption asks, and Today's button brings the screen back")
    func notNow() async throws {
        let app = await app(.signIn, encryption: .setup)
        #expect(app.setupScreens == .signIn)
        app.closeSetupScreens()
        #expect(app.setupScreens == .encryption)
        #expect(!app.canCloseSetupScreens)
        let window = Fixtures.window(in: app)
        let notice = try #require(window.context(for: "today").notices.first { $0.id == "sync.sign-in" })
        notice.action()
        #expect(app.setupScreens == .signIn)
        #expect(!window.isSettingsPresented)
    }

    @Test("While the owner signs in from Settings, the window doesn't ask what that may answer")
    func signsInFromSettings() async throws {
        let app = await app(.signIn, encryption: .setup)
        let signIn = try #require(app.sync?.signIn)
        #expect(app.setupScreens == .signIn)
        signIn.open(in: .settings)
        #expect(app.encryption?.screen == .ask)
        #expect(app.setupScreens == nil)
        signIn.putOff()
        #expect(app.setupScreens == .encryption)
        // A step that the owner is in the middle of stays.
        app.encryption?.waitForKey()
        app.encryption?.showRecovery()
        signIn.open(in: .settings)
        #expect(app.setupScreens == .encryption)
    }

    @Test("If the database opens only when the owner tries again, sync starts too")
    func opensLater() async throws {
        let isFull = Mutex(true)
        let shared = SharedDatabase(at: {
            if isFull.withLock({ $0 }) { throw CocoaError(.fileWriteOutOfSpace) }
            return URL.temporaryDirectory.appending(path: "Atrium-test-\(UUID().uuidString).sqlite")
        })
        let encryption = EncryptionModel(
            open: {
                let opened = try await shared.open()
                let store = InMemoryKeyStore([StoredKey(key: .generate(), madeAt: .now)])
                return KeyManager(store: store, database: opened.database, keys: opened.keys, mirror: opened.mirror)
            },
            memory: .inMemory(false), ownerCheck: DeviceOwnerCheck())
        let service = MadeUpService(now: .now)
        let sync = SyncModel {
            let opened = try await shared.open()
            let synchronizer = Synchronizer(
                database: opened.database, keys: opened.keys, mirror: opened.mirror, service: service.service)
            return (opened, synchronizer)
        }
        let app = AppModel(registry: Fixtures.registry(), encryption: encryption, sync: sync)
        await app.startData()
        #expect(encryption.notice == .databaseFailed)
        isFull.withLock { $0 = false }
        await encryption.act(on: .databaseFailed)
        #expect(encryption.notice != .databaseFailed)
        await sync.syncToTheEnd()
        #expect(sync.status == .upToDate)
    }

    @Test("After a good sync, encryption looks at the service's locked copy of the keys", .timeLimit(.minutes(1)))
    func looksAtCopy() async throws {
        let (looks, look) = AsyncStream.makeStream(of: Void.self)
        let keyCopies = KeyCopyService(login: DeviceLogin(store: InMemoryLoginStore())) { _ in
            look.yield()
            return KeyCopyReply(copies: [], isFirst: false)
        }
        let encryption = encryption(asking: keyCopies, expectsKey: true)
        await encryption.start()
        let sync = SyncModel.demo(.ready, timeZone: .gmt)
        let app = AppModel(registry: Fixtures.registry(), encryption: encryption, sync: sync)
        #expect(sync.status != .upToDate)
        await app.startData()
        #expect(sync.status == .upToDate)
        var iterator = looks.makeAsyncIterator()
        #expect(await iterator.next() != nil)
    }

    @Test("Without an address to sync with, Today says nothing about it")
    func noAddress() {
        let window = Fixtures.window()
        #expect(window.app.sync == nil)
        #expect(window.context(for: "today").notices.isEmpty)
    }

    #if os(macOS)
    @Test(
        "A notice's button opens the Sync tab of Settings",
        arguments: ["sync.paused", "sync.refused", "sync.new-device", "sync.kept"])
    func button(id: String) async throws {
        let window = Fixtures.window(in: await app(.today))
        let notice = try #require(window.context(for: "today").notices.first { $0.id == id })
        #expect(notice.actionTitle == (id == "sync.kept" ? "See it" : "Details"))
        #expect(!window.isSettingsPresented)
        notice.action()
        #expect(window.isSettingsPresented)
        #expect(window.app.settingsTab == .sync)
    }

    @Test("Settings opens on the tab it had, unless something asks for Sync")
    func settingsTab() async {
        let window = Fixtures.window(in: await app(.ready))
        window.app.settingsTab = .privacy
        window.showSettings()
        #expect(window.app.settingsTab == .privacy)
        window.showSettings(syncPages: [.sync, .keptTexts])
        #expect(window.app.settingsTab == .sync)
    }

    @Test("A demo opens the screen it's for, in the first window only")
    func launch() async {
        let kept = await app(.kept, launch: LaunchOptions(sync: "kept"))
        #expect(Fixtures.window(in: kept).isSettingsPresented)
        #expect(kept.settingsTab == .sync)
        #expect(!Fixtures.window(in: kept).isSettingsPresented)

        let today = await app(.today, launch: LaunchOptions(sync: "today"))
        #expect(!Fixtures.window(in: today).isSettingsPresented)
    }
    #endif
}
