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
            case .ready, .refused, .kept, .text, .settings: .upToDate
            }
        // At once, because a screenshot doesn't wait.
        #expect(model.status == status)
        #expect((model.refused != nil) == [.refused, .today].contains(demo))
        let unsent: [SyncDemo: Int] = [.sending: 40, .offline: 3, .paused: 5]
        #expect(model.unsentCount == unsent[demo] ?? 0)
        let kept =
            switch demo {
            case .waiting: nil as Int?
            case .offline, .paused, .refused: 0
            case .today: 1
            case .ready, .sending, .failed, .kept, .text, .settings: 2
            }
        #expect(model.kept?.count == kept)
        if demo == .today {
            #expect(model.notices.map(\.id) == ["sync.paused", "sync.refused", "sync.kept"])
            #expect(model.notices.last?.message == "“Cabin weekend” changed on two devices. The later edit shows.")
        }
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
        #expect(SyncDemo(launchValue: "typo") == .ready)
    }
}
