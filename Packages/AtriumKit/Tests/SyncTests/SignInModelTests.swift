import Foundation
import Testing

@testable import Persistence
@testable import Sync

@Suite("Signing in, as its screens show it")
@MainActor
struct SignInModelTests {
    let fixture: ModelFixture
    var model: SyncModel { fixture.model }
    var signIn: SignInModel { fixture.model.signIn! }
    var login: DeviceLogin { fixture.device.login }

    init() throws {
        fixture = try ModelFixture(signingInAs: .iphone)
    }

    /// Has the service ask for a passkey, and Apple's sheet end this way.
    private func answerSheet(with problem: PasskeyProblem) {
        fixture.device.onLine { _, _, _ in
            let challenge = "1798000000000.\(String(repeating: "a", count: 32)).\(String(repeating: "b", count: 64))"
            return .init(status: 200, body: Data(#"{"challenge":"\#(challenge)","passkey":"AAAA"}"#.utf8))
        }
        fixture.world.passkeys.fail(with: problem)
    }

    /// The service refuses every try, and says why.
    private func refuse(with status: Int, _ error: String) {
        fixture.device.onLine { _, _, _ in .init(status: status, body: Data(#"{"error":"\#(error)"}"#.utf8)) }
    }

    // MARK: - The screen

    @Test("A new device shows the screen by itself, over the window, once Atrium knows that it never signed in")
    func byItself() async {
        #expect(signIn.screen(in: .window) == nil)
        await model.start()
        #expect(signIn.screen(in: .window) == .signIn)
        #expect(signIn.screen(in: .settings) == nil)
        #expect(model.notices.isEmpty)
    }

    @Test("“Not now” holds after Atrium starts again, and Today offers it instead")
    func notNow() async throws {
        await model.start()
        signIn.putOff()
        for _ in 1...2 {
            #expect(signIn.screen(in: .window) == nil)
            #expect(model.notices.map(\.id) == ["sync.sign-in"])
            #expect(model.notices.first?.action == .signIn)
            try await fixture.restart()
        }
        signIn.open(in: .window)
        #expect(signIn.screen(in: .window) == .signIn)
        signIn.putOff()
        #expect(signIn.screen(in: .window) == nil)
    }

    @Test("Signing in closes the screen and syncs, and the notice goes")
    func signsIn() async throws {
        await model.start()
        signIn.putOff()
        signIn.open(in: .window)
        await signIn.signIn()
        #expect(signIn.screen(in: .window) == nil)
        #expect(!signIn.isWorking)
        #expect(model.notices.isEmpty)
        try await until("it's up to date") { model.status == .upToDate }
        // On a new iPhone, the login is gone and what Atrium remembers comes along.
        try fixture.device.loginStore.save(.signedOut(.neverSignedIn, tried: nil))
        try await fixture.restart()
        #expect(signIn.screen(in: .window) == .signIn)
    }

    @Test("The screen stays until what comes next is known, and nothing else happens meanwhile")
    func whenIn() async throws {
        await model.start()
        var isInside = false
        signIn.whenIn = { [signIn, login] in
            guard !isInside else {
                Issue.record("It signed in again while it was still at it")
                return
            }
            isInside = true
            #expect(login.signedOut == nil)
            #expect(signIn.isWorking)
            #expect(signIn.screen(in: .window) == .signIn)
            let requests = fixture.count(at: "v1/challenge")
            await signIn.signIn()
            signIn.putOff()
            signIn.open(in: .settings)
            #expect(fixture.count(at: "v1/challenge") == requests)
            #expect(signIn.screen(in: .window) == .signIn)
        }
        await signIn.signIn()
        #expect(isInside)
        #expect(signIn.screen(in: .window) == nil)
    }

    @Test("A sign-in that's asked for in Settings stays there, also with a setup code")
    func inSettings() async {
        await model.start()
        signIn.putOff()
        signIn.open(in: .settings)
        #expect(signIn.screen(in: .settings) == .signIn)
        signIn.startSettingUp()
        #expect(signIn.screen(in: .settings) == .setUp)
        #expect(signIn.screen(in: .window) == nil)
        signIn.backToSignIn()
        #expect(signIn.screen(in: .settings) == .signIn)
        await signIn.signIn()
        #expect(signIn.screen(in: .settings) == nil)
    }

    @Test("While Settings has the screen, the window doesn't show one too")
    func oneAtATime() async {
        await model.start()
        signIn.open(in: .settings)
        #expect(signIn.screen(in: .window) == nil)
    }

    @Test("A device that's in has nothing to open")
    func alreadyIn() async throws {
        try login.signIn(with: login.keyToTry())
        await model.start()
        signIn.open(in: .window)
        #expect(signIn.screen(in: .window) == nil)
    }

    // MARK: - What can go wrong

    @Test("Closing Apple's sheet leaves the screen as it was, with a hint, and the next try starts afresh")
    func closedSheet() async throws {
        await model.start()
        answerSheet(with: .cancelled)
        await signIn.signIn()
        #expect(signIn.problem == .signIn(.cancelled))
        #expect(signIn.screen(in: .window) == .signIn)
        #expect(!signIn.isWorking)
        #expect(model.status == .signedOut(.neverSignedIn))
        signIn.startSettingUp()
        #expect(signIn.problem == nil)
    }

    @Test(
        "What the service says reaches the owner",
        arguments: [
            (403, "wrongCode", SignInProblem.wrongCode), (403, "wrongPasskey", .wrongPasskey),
            (409, "notSetUp", .notSetUp),
            (410, "tooLate", .tookTooLong), (503, "", .cantConnect), (400, "badRequest", .failed),
        ])
    func refusals(status: Int, error: String, problem: SignInProblem) async {
        await model.start()
        refuse(with: status, error)
        signIn.startSettingUp()
        await signIn.setUp(typed: "W3RT 6YBN C8JV 4TAE")
        #expect(signIn.problem == .signIn(problem))
        #expect(signIn.screen(in: .window) == .setUp)
        signIn.clearProblem()
        #expect(signIn.problem == nil)
    }

    @Test("Something that can't be a setup code never leaves the device")
    func notACode() async {
        await model.start()
        signIn.startSettingUp()
        for text in ["", "W3RT", "W3RT 6YBN C8JV 4TAEE", "W3RT 6YBN C8JV 4TA!"] {
            signIn.clearProblem()
            await signIn.setUp(typed: text)
            #expect(signIn.problem == .notACode, "\(text)")
        }
        #expect(fixture.requestCount == 0)
    }

    // MARK: - The devices

    /// What the service lists.
    private func device(
        _ digit: String, _ kind: DeviceKind = .ipad, isThis: Bool = false, after seconds: TimeInterval = 0
    ) -> MadeUpService.Device {
        MadeUpService.Device(
            id: String(repeating: digit, count: 64), kind: kind, signedInAt: fixture.world.time + seconds,
            seenAt: fixture.world.time, isThis: isThis)
    }

    private func start(with devices: MadeUpService.Device...) async throws {
        fixture.service.set { $0.devices = devices }
        try login.signIn(with: login.keyToTry())
        try await fixture.start()
        try await until("it has the list") { signIn.devices != nil }
    }

    private var newKinds: [DeviceKind] { signIn.newDevices.map(\.kind) }

    @Test("It asks for the list after the first good sync, then once an hour, and after a minute if that failed")
    func looks() async throws {
        try await start(with: device("1", isThis: true))
        func looks() -> Int { fixture.count(at: "v1/devices") }
        #expect(looks() == 1)
        for _ in 1...3 { try await fixture.wait(1000) }
        #expect(looks() == 1)
        fixture.device.onLine { [service = fixture.service, fixture] path, body, _ in
            fixture.note(path)
            return path == "v1/devices" ? .init(status: 503, body: Data()) : try await service.reply(to: path, body)
        }
        try await fixture.wait(601)
        try await until("it asks again") { looks() == 2 && signIn.areDevicesOutdated }
        #expect(signIn.devices?.count == 1)
        try await fixture.wait(30)
        #expect(looks() == 2)
        try await fixture.wait(31)
        try await until("it tries again") { looks() == 3 }
    }

    @Test("Today tells of a device that signed in, also after Atrium starts again, until the owner has seen the list")
    func newDevice() async throws {
        try await start(with: device("1", .iphone, isThis: true), device("2", .mac))
        #expect(newKinds.isEmpty)
        fixture.service.set { [device = device("3")] in $0.devices.append(device) }
        await signIn.openDevices()
        #expect(newKinds == [.ipad])
        try await fixture.startAgain()
        try await until("it has the list") { signIn.devices != nil }
        #expect(newKinds == [.ipad])
        let notice = try #require(model.notices.first { $0.id == "sync.new-device" })
        #expect(notice.title == "An iPad signed in")
        #expect(notice.action == .open([.sync, .device(String(repeating: "3", count: 64))]))
        signIn.saw(signIn.devices ?? [])
        #expect(newKinds.isEmpty)
        try await fixture.startAgain()
        try await until("it has the list") { signIn.devices != nil }
        #expect(newKinds.isEmpty)
        #expect(model.notices.isEmpty)
    }

    @Test("The page of one new device leaves the news about another")
    func onePage() async throws {
        try await start(with: device("1", .iphone, isThis: true))
        fixture.service.set { [new = [device("2", .ipad, after: 60), device("3", .mac, after: 120)]] in
            $0.devices += new
        }
        await signIn.openDevices()
        #expect(newKinds == [.mac, .ipad])
        signIn.saw([try #require(signIn.newDevices.last)])
        #expect(newKinds == [.mac])
        #expect(model.notices.first { $0.id == "sync.new-device" }?.title == "A Mac signed in")
    }

    @Test("If the first list comes late, Today tells of a device that signed in after this one")
    func lateFirstList() async throws {
        try await start(
            with: device("1", .iphone, isThis: true), device("2", .mac, after: -60), device("3", after: 3600))
        #expect(newKinds == [.ipad])
    }

    @Test("A new device is no news on itself, and a removed one is no news at all")
    func noNews() async throws {
        try await start(with: device("2", .mac))
        fixture.service.set { [devices = [device("1", .iphone, isThis: true), device("3")]] in $0.devices += devices }
        await signIn.openDevices()
        #expect(newKinds == [.ipad])
        try await signIn.remove(#require(signIn.newDevices.first))
        #expect(newKinds.isEmpty)
        #expect(signIn.devices?.map(\.kind) == [.mac, .iphone])
    }

    @Test(
        "A list that was on its way during a removal, or a sign-out, doesn't bring a device back",
        arguments: [false, true])
    func lateList(signsOut: Bool) async throws {
        try await start(with: device("1", .iphone, isThis: true), device("2", .mac), device("3"))
        let old = try await fixture.service.reply(to: "v1/devices", Data("{}".utf8))
        let (arrivals, arrive) = AsyncStream.makeStream(of: Void.self)
        var isAsked = false
        fixture.device.onLine { [service = fixture.service] path, body, _ in
            if String(decoding: body, as: UTF8.self).contains("remove") {
                return try await service.reply(to: path, body)
            }
            await MainActor.run { isAsked = true }
            for await _ in arrivals {}
            return old
        }
        let late = Task { await signIn.openDevices() }
        try await until("the list is on its way") { isAsked }
        if signsOut { try await signIn.signOut() } else { try await signIn.remove(#require(signIn.devices?.last)) }
        arrive.finish()
        await late.value
        #expect(signIn.devices?.map(\.kind) == (signsOut ? nil : [.iphone, .mac]))
    }

    @Test("Signing out keeps the screen away, and Today says nothing, because the owner knows")
    func signsOut() async throws {
        try await start(with: device("1", .iphone, isThis: true), device("2", .mac))
        try await signIn.signOut()
        #expect(model.status == .signedOut(.byOwner))
        #expect(signIn.devices == nil)
        #expect(signIn.screen(in: .window) == nil)
        #expect(model.notices.isEmpty)
        signIn.open(in: .settings)
        #expect(signIn.screen(in: .settings) == .signIn)
    }

    @Test("A sign-out that the service never heard of leaves the device in, and says why")
    func cantSignOut() async throws {
        try await start(with: device("1", .iphone, isThis: true))
        fixture.service.set { $0.problem = .cantConnect }
        await #expect(throws: SyncProblem.cantConnect) { try await signIn.signOut() }
        #expect(login.signedOut == nil)
        #expect(signIn.devices != nil)
    }

    @Test("After a removal elsewhere, Today says so, and the screen waits until the owner asks for it")
    func removed() async throws {
        try await start(with: device("1", .iphone, isThis: true))
        fixture.service.set { $0.problem = .signedOut }
        fixture.time.wait(5)
        try await until("it hears of it") { model.status == .signedOut(.removed) }
        #expect(model.notices.map(\.id) == ["sync.removed"])
        #expect(model.notices.first?.action == .signIn)
        #expect(signIn.screen(in: .window) == nil)
    }

    @Test("What Atrium remembers about one service isn't about another")
    func memoryPerHost() throws {
        let name = "Atrium-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let memory = SignInMemory.stored(in: defaults, for: "a.example.com")
        #expect(memory.load() == .init())
        memory.save(.init(isPutOff: true, known: ["1"]))
        #expect(memory.load() == .init(isPutOff: true, known: ["1"]))
        #expect(SignInMemory.stored(in: defaults, for: "b.example.com").load() == .init())
    }
}

@Suite("What the screens for signing in and the devices say")
@MainActor
struct SignInWordsTests {
    private let words = SyncWords(
        now: Date(timeIntervalSince1970: 1_804_066_860), locale: Locale(identifier: "en_US"),
        calendar: Calendar(identifier: .gregorian), timeZone: .gmt)

    private func device(
        _ kind: DeviceKind = .ipad, signedIn: TimeInterval = 180, seen: TimeInterval = 0, isThis: Bool = false,
        id: String = "1"
    ) -> SignedInDevice {
        SignedInDevice(
            id: id, kind: kind, signedInAt: words.now - signedIn, seenAt: words.now - seen, isThis: isThis)
    }

    /// Plain spaces, because the system puts a narrow one before AM and PM.
    private func plain(_ text: String) -> String {
        text.replacing("\u{202F}", with: " ")
    }

    @Test(
        "When a device was last seen, in a list and on its page",
        arguments: [
            // The service writes it down only every ten minutes.
            (10.0, "Seen just now", "Seen just now", "Just now"),
            (100, "Seen today at 8:01 AM", "Seen today at 8:01 AM", "Today at 8:01 AM"),
            (12 * 60 + 21, "Seen yesterday at 9:20 PM", "Seen yesterday", "Yesterday at 9:20 PM"),
            (19 * 24 * 60, "Seen Feb 12 at 9:41 AM", "Seen Feb 12", "Feb 12 at 9:41 AM"),
            (90 * 24 * 60, "Seen Dec 3, 2026 at 9:41 AM", "Seen Dec 3, 2026", "Dec 3, 2026 at 9:41 AM"),
        ] as [(Double, String, String, String)])
    func seen(minutes: Double, long: String, short: String, beside: String) {
        let device = device(seen: minutes * 60)
        #expect(plain(words.seen(device)) == long)
        #expect(plain(words.seen(device, isShort: true)) == short)
        #expect(plain(words.lastSeen(device)) == beside)
    }

    @Test("Closing the sheet gets a hint only where the passkey may be missing, and no warning")
    func cancelled() {
        let problem = SignInModel.Problem.signIn(.cancelled)
        #expect(
            problem.message(on: .signIn, device: "iPad")?.hasPrefix("If your passkey isn't on this iPad yet") == true)
        #expect(problem.message(on: .setUp, device: "iPad") == nil)
        #expect(problem.kind == .info)
        #expect(SignInModel.Problem.signIn(.wrongCode).kind == .warning)
    }

    @Test("Before it signs out, Atrium says what hasn't been sent")
    func signOut() {
        let this = device(.iphone, isThis: true).removal
        #expect(this.message(unsent: 0, words: words) == "This iPhone stops syncing. Everything on it stays here.")
        #expect(
            this.message(unsent: 1, words: words)
                == "This iPhone stops syncing. Everything on it stays here. It still has 1 change to send. It goes to your "
                + "other devices once you sign in again.")
        #expect(this.message(unsent: 3, words: words).contains("3 changes to send. They go to"))
        let other = device().removal
        #expect(other.title == "Remove this iPad?")
        #expect(!other.message(unsent: 3, words: words).contains("3"))
        #expect(other.failure(.cantConnect, on: "iPhone").contains("the iPad may still sync"))
        #expect(this.failure(.cantConnect, on: "iPhone").contains("you're still signed in"))
    }

    @Test("Today names a device that signed in, or counts them, and never says that none did")
    func notice() throws {
        #expect(SyncModel.Notice.signedIn([], words: words) == nil)
        let one = try #require(SyncModel.Notice.signedIn([device(.mac)], words: words))
        #expect(one.title == "A Mac signed in")
        #expect(plain(one.message) == "Today at 9:38 AM. If that wasn't you, remove it.")
        let two = try #require(SyncModel.Notice.signedIn([device(), device(.mac, id: "2")], words: words))
        #expect(two.title == "2 devices signed in")
        #expect(two.message.hasSuffix("remove them."))
        #expect(two.action == .open([.sync]))
    }

    @Test("This device comes first in the list, then the last seen")
    func order() {
        let devices = [
            device(.mac, seen: 900, id: "1"), device(seen: 60, id: "2"), device(.iphone, isThis: true, id: "3"),
        ]
        #expect(devices.inOrder.map(\.id) == ["3", "2", "1"])
    }
}
