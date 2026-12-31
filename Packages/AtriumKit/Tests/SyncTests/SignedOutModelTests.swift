import Foundation
import Testing

@testable import Persistence
@testable import Sync

@Suite("A signed-out device")
@MainActor
struct SignedOutModelTests {
    let fixture: ModelFixture
    var model: SyncModel { fixture.model }
    var login: DeviceLogin { fixture.device.login }

    init() throws {
        fixture = try ModelFixture(signingInAs: .iphone)
    }

    /// Everything that makes Atrium sync when it's signed in.
    func pokeEverything() async throws {
        model.enter(.front)
        model.syncNow()
        try await fixture.addNote("typed while signed out")
        await model.syncBeforeSleep()
        await model.syncInBackground()
        await model.openKept()
        fixture.time.wait(1000)
    }

    @Test("It asks nothing until the owner signs in, and then syncs at once, with all they typed")
    func neverSignedIn() async throws {
        #expect(model.status == .checking)
        await model.start()
        #expect(model.status == .signedOut(.neverSignedIn))
        try await pokeEverything()
        #expect(fixture.requestCount == 0)
        #expect(fixture.time.nextWake == nil)
        #expect(model.unsentCount == 1)
        #expect(model.status == .signedOut(.neverSignedIn))

        try login.signIn(with: login.keyToTry())
        #expect(model.status == .sending(1))
        try await until("the note left") { model.status == .upToDate }
        #expect(try await fixture.device.waiting() == 0)
        try await fixture.sleeps(5)
    }

    @Test("Removed while it runs, it stops, says so after a restart too, and goes on once it's in again")
    func removed() async throws {
        try login.signIn(with: login.keyToTry())
        try await fixture.start()
        #expect(model.status == .upToDate)
        // Until then, that request could still be on its way when another one hears that the device is out.
        try await until("the kept texts are read") { model.kept != nil }
        fixture.service.set { $0.problem = .signedOut }
        fixture.time.wait(5)
        try await until("it hears of it") { model.status == .signedOut(.removed) }
        let requests = fixture.requestCount
        try await until("no sync is due") { fixture.time.nextWake == nil }
        try await pokeEverything()
        #expect(fixture.requestCount == requests)

        try await fixture.restart()
        #expect(model.status == .signedOut(.removed))
        #expect(fixture.time.nextWake == nil)
        #expect(fixture.requestCount == requests)

        fixture.service.set { $0.problem = nil }
        try login.signIn(with: login.keyToTry())
        try await until("the note left") { model.status == .upToDate && model.unsentCount == 0 }
    }

    @Test("Signing in syncs at once, though nobody asks for it and nothing is unsent")
    func syncsAtOnce() async throws {
        let key = try login.keyToTry()
        try login.signIn(with: key)
        try await fixture.start()
        login.signOut(key, .removed)
        #expect(model.status == .signedOut(.removed))
        try await until("no sync is due") { fixture.time.nextWake == nil }
        try login.signIn(with: login.keyToTry())
        #expect(model.status == .checking)
        try await until("it's up to date") { model.status == .upToDate }
    }

    @Test("Signing out lets go of whoever waits for a sync, such as iOS, though a request is still on its way")
    func whileWaiting() async throws {
        let key = try login.keyToTry()
        try login.signIn(with: key)
        try await fixture.start()
        try await until("the kept texts are read") { model.kept != nil }
        fixture.service.set { $0.isStuck = true }
        let before = fixture.count(of: .page)
        var isLetGo = false
        Task {
            await model.syncInBackground()
            isLetGo = true
        }
        try await until("the sync is under way") { fixture.count(of: .page) > before }
        #expect(!isLetGo)
        login.signOut(key, .removed)
        try await until("whoever waited is let go") { isLetGo }
        #expect(model.status == .signedOut(.removed))
        await model.syncInBackground()
    }

    @Test("It says so before it says that it has no key, because signing in comes first")
    func withoutKey() async throws {
        let fixture = try ModelFixture(hasKey: false, signingInAs: .iphone)
        await fixture.model.start()
        #expect(fixture.model.status == .signedOut(.neverSignedIn))
        try fixture.device.login.signIn(with: fixture.device.login.keyToTry())
        #expect(fixture.model.status == .waitingForKey)
        #expect(fixture.requestCount == 0)
    }

    @Test("If the keychain can't be read as Atrium opens, a later check signs, and Atrium never says it's signed out")
    func lockedKeychain() async throws {
        try fixture.device.loginStore.save(.signedIn(.newInMemory()))
        fixture.device.loginStore.fail(with: .locked)
        try await fixture.start()
        #expect(model.status == .failed)
        #expect(fixture.requestCount == 0)
        fixture.device.loginStore.fail(with: nil)
        try await fixture.wait(10)
        #expect(model.status == .upToDate)
    }
}
