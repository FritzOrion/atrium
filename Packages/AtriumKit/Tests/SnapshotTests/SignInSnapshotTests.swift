#if os(iOS)
import DesignSystem
import Foundation
import SnapshotTesting
import SwiftUI
import Testing

@testable import Persistence
@testable import Sync

/// Reference images of signing in to sync, and of the devices that are in (ADR 0025), in the demos' made-up states. See
/// `DesignSnapshotTests` for how to run and record them.
@MainActor
@Suite
struct SignInSnapshotTests {
    typealias Variant = SnapshotVariant

    /// A demo's model, once it has reached its state.
    private func model(_ demo: SyncDemo) async -> SyncModel {
        let model = SyncModel.demo(demo, timeZone: .gmt)
        await model.start()
        return model
    }

    /// The setup screen after a code that didn't work.
    private func wrongCode() async throws -> some View {
        let typed = "W3RT 6YBN C8JV 4TAE"
        let signIn = try #require(await model(.setUp).signIn)
        await signIn.setUp(typed: typed)
        #expect(signIn.problem == .signIn(.wrongCode))
        return SetUpScreen(model: signIn, text: typed)
    }

    @Test("Each way in", arguments: [SyncDemo.signIn, .setUp])
    func screen(demo: SyncDemo) async throws {
        let signIn = try #require(await model(demo).signIn)
        assertAtriumSnapshot(SignInScreenView(model: signIn, place: .window), named: demo.rawValue, size: .phone)
    }

    @Test("Signing in under each accessibility setting", arguments: [Variant.increaseContrast, .reduceTransparency])
    func accessibility(variant: Variant) async throws {
        let signIn = try #require(await model(.signIn).signIn)
        assertAtriumSnapshot(
            SignInScreenView(model: signIn, place: .window), variant: variant, named: variant.rawValue, size: .phone)
    }

    @Test("A setup code that doesn't work", arguments: [Variant.standard, .increaseContrast])
    func wrongCode(variant: Variant) async throws {
        assertAtriumSnapshot(try await wrongCode(), variant: variant, named: variant.rawValue, size: .phone)
    }

    @Test("After the owner closed Apple's sheet")
    func closedSheet() async {
        let challenge = "1804066860000.\(String(repeating: "a", count: 32)).\(String(repeating: "b", count: 64))"
        let connection = ServiceConnection(host: "sync.example.com", now: { .now }) { _, _, _ in
            .init(status: 200, body: Data(#"{"challenge":"\#(challenge)","passkey":"AAAA"}"#.utf8))
        }
        let access = DeviceAccess(
            connection: connection, login: DeviceLogin(store: InMemoryLoginStore()), passkeys: ClosedSheet(),
            kind: .iphone)
        let signIn = SignInModel(
            access: access, memory: .inMemory(), unlockMethod: "Face ID", uptime: SyncClock.system.uptime)
        await signIn.signIn()
        #expect(signIn.problem == .signIn(.cancelled))
        assertAtriumSnapshot(SignInScreenView(model: signIn, place: .window), named: "hint", size: .phone)
    }

    /// Tall, to show all of it.
    @Test("Both ways in at a large accessibility text size")
    func largeText() async throws {
        let signIn = try #require(await model(.signIn).signIn)
        assertAtriumSnapshot(
            SignInScreenView(model: signIn, place: .window), named: "sign-in", size: .tallPhone,
            textSize: .accessibility3)
        assertAtriumSnapshot(
            try await wrongCode(), named: "wrong-code", size: .tallPhone, textSize: .accessibility3)
    }

    // MARK: - Settings

    /// One of the pages about sync in Settings.
    private func page(_ page: SyncPage, of model: SyncModel) -> some View {
        NavigationStack {
            SyncPageView(page, model: model) {}
        }
    }

    @Test("Settings › Sync on a device that isn't in", arguments: [SyncDemo.signIn, .signedOut])
    func signedOut(demo: SyncDemo) async {
        assertAtriumSnapshot(page(.sync, of: await model(demo)), named: demo.rawValue, size: .phone)
    }

    @Test(
        "One device: another one, this one, and one that was removed meanwhile", arguments: ["other", "this", "gone"])
    func device(which: String) async throws {
        let model = await model(.device)
        let devices = try #require(model.signIn?.devices)
        let id = ["other": devices.last?.id, "this": devices.first?.id][which] ?? "gone"
        assertAtriumSnapshot(page(.device(id ?? ""), of: model), named: which, size: .phone)
    }

    @Test("One device at a large accessibility text size")
    func deviceLargeText() async {
        let model = await model(.device)
        assertAtriumSnapshot(
            page(SyncDemo.device.pages?.last ?? .sync, of: model), named: "device", size: .tallPhone,
            textSize: .accessibility3)
    }
}

/// The owner closes every sheet.
private struct ClosedSheet: Passkeys {
    func make(for host: String, user: Data, signing challenge: Data) async throws(PasskeyProblem) -> MadePasskey {
        throw .cancelled
    }

    func use(_ passkey: Data, for host: String, signing challenge: Data) async throws(PasskeyProblem) -> UsedPasskey {
        throw .cancelled
    }
}
#endif
