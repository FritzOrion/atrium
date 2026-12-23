import Encryption
import ModuleKit
import Testing

@testable import Shell

@MainActor
@Suite("Atrium's notices")
struct NoticeTests {
    @Test("Without encryption, Today gets no notices")
    func none() {
        let window = Fixtures.window()
        #expect(window.app.notices.isEmpty)
        #expect(window.context(for: "today").notices.isEmpty)
    }

    @Test("Today gets encryption's notice, and its button does what it says")
    func waitingForKey() async {
        let encryption = EncryptionModel.demo(.banner)
        await encryption.start()
        let app = AppModel(registry: Fixtures.registry(), encryption: encryption)
        let window = Fixtures.window(in: app)

        let notices = window.context(for: "today").notices
        #expect(notices.map(\.id) == ["encryption.waiting-for-key"])
        #expect(notices.first?.title == "Waiting for your key")
        #expect(notices.first?.actionTitle == "Details")
        #expect(notices.first?.kind == .warning)

        notices.first?.action()
        #expect(await eventually { encryption.screen == .waiting })
        #expect(window.context(for: "today").notices.isEmpty)
    }

    @Test("A device that's set up has no notice")
    func ready() async {
        let encryption = EncryptionModel.demo(.ready)
        await encryption.start()
        let app = AppModel(registry: Fixtures.registry(), encryption: encryption)
        #expect(app.notices.isEmpty)
    }

    /// Waits until `condition` holds, for up to two seconds.
    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<200 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }
}
