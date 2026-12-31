import Foundation
import Testing

@testable import Persistence
@testable import Sync

@Suite("Every made-up state shows what its screenshot is for", .timeLimit(.minutes(1)))
@MainActor
struct SyncDemoTests {
    static let utc = TimeZone.gmt

    @Test("Each demo reaches its state once it has started", arguments: SyncDemo.allCases)
    func states(demo: SyncDemo) async throws {
        let model = SyncModel.demo(demo, timeZone: Self.utc)
        await model.start()
        let status: SyncModel.Status =
            switch demo {
            case .sending: .sending(40)
            case .offline: .cantConnect
            case .paused, .today: .clockWrong(by: 14 * minute)
            case .waiting: .waitingForKey
            case .failed: .failed
            case .signIn, .setUp: .signedOut(.neverSignedIn)
            case .signedOut: .signedOut(.removed)
            case .ready, .refused, .device, .kept, .text, .settings: .upToDate
            }
        // At once, because a screenshot doesn't wait.
        #expect(model.status == status)
        #expect((model.refused != nil) == [.refused, .today].contains(demo))
        let unsent: [SyncDemo: Int] = [.sending: 40, .offline: 3, .paused: 5, .signedOut: 3]
        #expect(model.unsentCount == unsent[demo] ?? 0)
        let kept =
            switch demo {
            case .signIn, .setUp, .waiting: nil as Int?
            case .offline, .paused, .refused, .signedOut: 0
            case .today: 1
            case .ready, .sending, .failed, .device, .kept, .text, .settings: 2
            }
        #expect(model.kept?.count == kept)
        if demo == .today {
            #expect(model.notices.map(\.id) == ["sync.paused", "sync.refused", "sync.new-device", "sync.kept"])
            #expect(model.notices.last?.message == "“Cabin weekend” changed on two devices. The later edit shows.")
        }
        let signIn = try #require(model.signIn)
        let screens: [SyncDemo: SignInModel.Screen] = [.signIn: .signIn, .setUp: .setUp]
        #expect(signIn.screen(in: .window) == screens[demo])
        #expect(signIn.devices?.count == (screens[demo] == nil ? 3 : nil))
    }

    @Test("In the demo of signing in, the button signs in, and no setup code works")
    func signsIn() async throws {
        let model = SyncModel.demo(.signIn)
        await model.start()
        let signIn = try #require(model.signIn)
        signIn.startSettingUp()
        await signIn.setUp(typed: "W3RT 6YBN C8JV 4TAE")
        #expect(signIn.problem == .signIn(.wrongCode))
        signIn.backToSignIn()
        await signIn.signIn()
        #expect(signIn.screen(in: .window) == nil)
        try await until("it syncs") { model.status == .upToDate }
    }

    @Test("The page of one device is one that the model has")
    func devicePage() async throws {
        let model = SyncModel.demo(.device)
        await model.start()
        let device = try #require(model.signIn?.devices?.last)
        #expect(SyncDemo.device.pages?.last == .device(device.id))
        #expect(!device.isThis)
    }

    @Test("The page of one text is one that the model has")
    func textPage() async throws {
        let model = SyncModel.demo(.text)
        await model.start()
        let kept = try #require(model.kept?.first)
        #expect(SyncDemo.text.pages?.last == .keptText(kept.id))
        #expect(kept.title == "Cabin weekend")
    }

    @Test("An unknown launch value shows the normal state, and none shows no demo")
    func launchValue() {
        #expect(SyncDemo(launchValue: nil) == nil)
        #expect(SyncDemo(launchValue: "Paused") == .paused)
        #expect(SyncDemo(launchValue: "sign-in") == .signIn)
        #expect(SyncDemo(launchValue: "typo") == .ready)
    }
}
