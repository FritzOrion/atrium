import Foundation
import GRDB
import Observation
import Persistence
import Sealing

/// Made-up states of sync, for screenshots, previews and snapshot tests (`-AtriumSync <state>`).
public enum SyncDemo: String, CaseIterable, Sendable {
    /// This device never signed in, so the screen for it shows over the window.
    case signIn = "sign-in"
    /// The same for the first device, which needs a setup code.
    case setUp = "set-up"
    /// Up to date, with two kept texts, and two other devices that are signed in.
    case ready
    /// Sending 40 changes, after a day in airplane mode.
    case sending
    /// No connection, with three changes to send.
    case offline
    /// This device's clock is 14 minutes ahead.
    case paused
    /// The service sent a change that the owner never signed.
    case refused
    /// This device waits for its key.
    case waiting
    /// Something needs fixing.
    case failed
    /// This device was removed on another one, with three changes to send.
    case signedOut = "signed-out"
    /// One of the other devices, with the button that removes it.
    case device
    /// The list of kept texts.
    case kept
    /// One kept text, beside what its note holds now.
    case text
    /// Today, with every notice that a signed-in device can show at once.
    case today
    /// Settings, with its row for Sync.
    case settings

    /// The demo a `-AtriumSync` launch argument asks for, or `nil` without one. A value Atrium doesn't know shows `ready`,
    /// so a mistyped argument never reaches the owner's data or service.
    public init?(launchValue: String?) {
        guard let launchValue else { return nil }
        self = SyncDemo(rawValue: launchValue.lowercased()) ?? .ready
    }

    /// The pages of Settings to open, one on top of the other, or `nil` to stay on Today.
    public var pages: [SyncPage]? {
        switch self {
        case .today, .signIn, .setUp: nil
        case .settings: []
        case .device: [.sync, .device(MadeUpData.idOfLastDevice)]
        case .kept: [.sync, .keptTexts]
        case .text: [.sync, .keptTexts, .keptText(MadeUpData(timeZone: .current).cabinKey)]
        case .ready, .sending, .offline, .paused, .refused, .waiting, .failed, .signedOut: [.sync]
        }
    }
}

extension SyncModel {
    /// A model in a made-up state. Its key is a made-up one, its database a throwaway one and its service a stand-in, so it
    /// never touches the owner's data or the network. It reaches its state through the model's own steps, once `start()`
    /// runs.
    ///
    /// It's always 9:41 in the morning there, on Wednesday, March 3, 2027.
    public static func demo(_ demo: SyncDemo, timeZone: TimeZone = .current) -> SyncModel {
        let data = MadeUpData(timeZone: timeZone)
        let service = MadeUpService(now: data.now)
        let database = SharedDatabase(
            at: { URL.temporaryDirectory.appending(path: "Atrium-demo-\(UUID().uuidString).sqlite") },
            migrator: MadeUpData.migrator, mirror: MadeUpData.mirror)
        let clock = SyncClock(now: { service.now }, uptime: SyncClock.system.uptime, sleep: SyncClock.system.sleep)
        let kind = DeviceKind.current
        let access = DeviceAccess(
            connection: service.connection, login: DeviceLogin(store: InMemoryLoginStore()), passkeys: NoPasskeys(),
            kind: kind)
        // Today tells of the device that signed in last, so there the owner knows only the others.
        let known = Set(data.devices(with: kind, for: demo).dropLast(demo == .today ? 1 : 0).map(\.id))
        let model = SyncModel(
            clock: clock, access: access, memory: .inMemory(.init(known: known)),
            // Named here, because a simulator says whatever its settings are.
            unlockMethod: kind == .mac ? "Touch ID" : "Face ID"
        ) {
            let opened = try await database.open()
            if demo != .waiting { opened.keys.update(Keyring(current: MadeUpData.key)) }
            let synchronizer = Synchronizer(
                database: opened.database, keys: opened.keys, mirror: opened.mirror,
                service: SyncService(service.connection, login: access.login), now: { service.now })
            return (opened, synchronizer)
        }
        if demo != .signIn, demo != .setUp { _ = try? access.login.signIn(with: access.login.keyToTry()) }
        model.demoSteps = { model in
            try? service.show(demo, with: data, on: kind)
            if demo == .setUp { model.signIn?.startSettingUp() }
            guard demo != .signIn, demo != .setUp else { return }
            await model.signIn?.openDevices()
            guard demo != .waiting else { return }
            // The last good sync, before whatever the demo shows.
            await model.syncToTheEnd()
            await model.openKept()

            service.set { $0.now = data.now }
            switch demo {
            case .sending: service.set { $0.isStuck = true }
            case .offline: service.set { $0.problem = .cantConnect }
            case .failed: service.set { $0.problem = .failed }
            case .paused, .today: service.set { $0.skew = -14 * 60 }
            case .signedOut: service.set { $0.problem = .signedOut }
            case .signIn, .setUp, .ready, .refused, .waiting, .device, .kept, .text, .settings: break
            }
            let count = [.sending: 40, .offline: 3, .paused: 5, .signedOut: 3][demo] ?? 0
            guard (try? await MadeUpData.add(count, to: database.open().database)) != nil else { return }
            // The model hears what the database holds a moment later.
            let isRefused = [.refused, .today].contains(demo)
            let hasHeard = Observations { @MainActor in
                model.unsentCount == count && (model.refused != nil) == isRefused
            }
            for await hasHeard in hasHeard where hasHeard { break }
            if demo == .sending { model.syncNow() } else { await model.syncToTheEnd() }
            // So the owner can sign in again.
            if demo == .signedOut { service.set { $0.problem = nil } }
        }
        return model
    }
}

extension MadeUpService {
    /// What it had when the device last synced.
    fileprivate func show(_ demo: SyncDemo, with data: MadeUpData, on kind: DeviceKind) throws {
        let lastSync =
            switch demo {
            case .offline, .signedOut: data.date(3, 8, 2)
            case .paused: data.date(2, 21, 20)
            case .refused, .today: data.date(3, 7, 31)
            default: data.now
            }
        let kept =
            switch demo {
            case .offline, .paused, .refused, .signedOut: [Field]()
            // One text, so Today's notice names it alone.
            case .today: [try data.keptCabin()]
            default: [try data.keptCabin(), try data.keptFern()]
            }
        let arriving = try data.items() + ([.refused, .today].contains(demo) ? [data.unsigned()] : [])
        set {
            $0.now = lastSync
            $0.arriving = arriving
            $0.kept = kept
            $0.devices = data.devices(with: kind, for: demo)
        }
    }
}

/// The made-up service lets every device in without a passkey.
private struct NoPasskeys: Passkeys {
    func make(for host: String, user: Data, signing challenge: Data) async throws(PasskeyProblem) -> MadePasskey {
        throw .failed
    }

    func use(_ passkey: Data, for host: String, signing challenge: Data) async throws(PasskeyProblem) -> UsedPasskey {
        throw .failed
    }
}

/// What the demos show. All of it is made up.
private struct MadeUpData {
    let timeZone: TimeZone

    /// The key from the sealed format's test vectors. It protects nothing.
    static let key = (try? ContentKey(rawRepresentation: Data(0..<32))) ?? .generate()

    static let mirror = SealedMirror([
        SyncedTable(
            "notes", item: "note", sealing: [.name("title", label: "Note title"), .text("body", label: "Note")]),
        SyncedTable("tasks", item: "task", sealing: [.name("title", label: "Task title")]),
    ])

    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("Demo: create notes and tasks") { db in
            try db.execute(
                sql: """
                    CREATE TABLE "notes" (
                        "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
                        "title" TEXT NOT NULL DEFAULT '', "body" TEXT NOT NULL DEFAULT '', "deletedAt" TEXT
                    ) STRICT;
                    CREATE TABLE "sealedNotes" (
                        "id" TEXT PRIMARY KEY NOT NULL, "title" TEXT, "body" TEXT, "deletedAt" TEXT
                    ) STRICT;
                    CREATE TABLE "tasks" (
                        "id" TEXT PRIMARY KEY NOT NULL ON CONFLICT REPLACE DEFAULT (uuid()),
                        "title" TEXT NOT NULL DEFAULT '', "deletedAt" TEXT
                    ) STRICT;
                    CREATE TABLE "sealedTasks" (
                        "id" TEXT PRIMARY KEY NOT NULL, "title" TEXT, "deletedAt" TEXT
                    ) STRICT;
                    """)
        }
        return migrator
    }

    private static let cabin = SyncedItem("notes", UUID(uuidString: "C4B1A000-0000-4000-8000-000000000001") ?? UUID())
    private static let fern = SyncedItem("tasks", UUID(uuidString: "FE480000-0000-4000-8000-000000000002") ?? UUID())

    var now: Date { date(3, 9, 41) }

    /// A time in March 2027. Day 0 is the last of February.
    func date(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(from: DateComponents(year: 2027, month: 3, day: day, hour: hour, minute: minute)) ?? .now
    }

    static let idOfLastDevice = String(repeating: "3", count: 64)

    /// The devices that are in: this one, of `kind`, and one of each other kind.
    func devices(with kind: DeviceKind, for demo: SyncDemo) -> [MadeUpService.Device] {
        let others = [DeviceKind.mac, .iphone, .ipad].filter { $0 != kind }
        let isNew = demo == .today
        return [
            MadeUpService.Device(
                id: String(repeating: "1", count: 64), kind: kind, signedInAt: date(-16, 18, 21), seenAt: now,
                isThis: true),
            MadeUpService.Device(
                id: String(repeating: "2", count: 64), kind: others[0], signedInAt: date(-16, 18, 33), seenAt: now),
            MadeUpService.Device(
                id: Self.idOfLastDevice, kind: others[1], signedInAt: isNew ? date(3, 9, 38) : date(-16, 18, 40),
                seenAt: isNew ? date(3, 9, 38) : date(2, 21, 20)),
        ]
    }

    /// Both items as they are now.
    func items() throws -> [MadeUpService.Field] {
        let evening = date(2, 20, 30)
        return try [
            field("title", "Cabin weekend", of: Self.cabin, at: date(1, 12, 0)),
            field(
                "body", "Bring the blue lantern and firewood. Leave by nine to miss the traffic.", of: Self.cabin,
                at: evening),
            field("title", "Water the fern", of: Self.fern, at: date(1, 12, 0)),
        ]
    }

    func keptCabin() throws -> MadeUpService.Field {
        try field(
            "body", "Bring the blue lantern, two sleeping bags and the board game with the missing dice.",
            of: Self.cabin,
            at: date(2, 18, 15))
    }

    func keptFern() throws -> MadeUpService.Field {
        try field("title", "Water the fern and the basil", of: Self.fern, at: date(-2, 7, 40))
    }

    /// What the service calls the note's kept text.
    var cabinKey: KeptKey {
        KeptKey(
            address: ItemAddress(table: SyncedTable.sealedName(of: Self.cabin.table), id: Self.cabin.id),
            column: "body",
            time: EditTime(now: date(2, 18, 15), random: 0, replacing: nil)?.text ?? "")
    }

    /// A change that someone altered after the owner signed it.
    func unsigned() throws -> MadeUpService.Field {
        var field = try field("title", "Not the owner's", of: SyncedItem("notes", UUID()), at: date(1, 12, 0))
        field.time = EditTime(now: date(3, 7, 30), random: 0, replacing: nil)?.text ?? ""
        return field
    }

    /// Adds notes that wait to be sent.
    static func add(_ count: Int, to database: any DatabaseWriter) async throws {
        try await database.write { db in
            for number in 0..<count {
                try db.execute(
                    sql: #"INSERT INTO "notes" ("title") VALUES (?)"#, arguments: ["Made-up note \(number + 1)"])
            }
        }
    }

    private func field(_ column: String, _ text: String, of item: SyncedItem, at date: Date) throws
        -> MadeUpService.Field
    {
        try MadeUpService.Field(column, text, of: item, at: date, random: 0, key: Self.key)
    }
}
