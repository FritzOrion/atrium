import Core
import Encryption
import Foundation
import ModuleKit
import Persistence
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
                == ["encryption.waiting-for-key", "sync.paused", "sync.refused", "sync.kept"])
    }

    @Test("Up to date with every kept text seen, Today has no notice about sync")
    func quiet() async {
        let app = await app(.ready)
        #expect(app.sync?.status == .upToDate)
        await app.sync?.sawKept()
        #expect(Fixtures.window(in: app).context(for: "today").notices.isEmpty)
    }

    @Test("After a good sync, encryption looks at the service's locked copy of the keys", .timeLimit(.minutes(1)))
    func looksAtCopy() async throws {
        let (looks, look) = AsyncStream.makeStream(of: Void.self)
        let keyCopies = KeyCopyService(login: DeviceLogin(store: InMemoryLoginStore())) { _ in
            look.yield()
            return KeyCopyReply(copies: [], isFirst: false)
        }
        let encryption = EncryptionModel(
            open: {
                let shared = SharedDatabase(at: {
                    URL.temporaryDirectory.appending(path: "Atrium-test-\(UUID().uuidString).sqlite")
                })
                let opened = try await shared.open()
                return KeyManager(
                    store: InMemoryKeyStore(), database: opened.database, keys: opened.keys, mirror: opened.mirror)
            },
            memory: .inMemory(true), ownerCheck: DeviceOwnerCheck(), keyCopies: keyCopies)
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
    @Test("A notice's button opens the Sync tab of Settings", arguments: ["sync.paused", "sync.refused", "sync.kept"])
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
