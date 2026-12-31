import Foundation
import GRDB
import Sealing
import Synchronization
import Testing

@testable import Encryption
@testable import Persistence

/// A device for the tests: a stand-in key store, Atrium's database, and what Atrium remembers about setting up. Each
/// `launch()` makes a model for them, as opening the app does.
@MainActor
final class TestDevice {
    static let monday = Date(timeIntervalSince1970: 1_800_000_000)
    static let tuesday = monday.addingTimeInterval(86_400)

    /// The spec's example code, the demo's, and one of zeros: three codes that pass their check.
    static let codes = [
        "0123-4567-89AB-CDEF-GHJK-MNPQ-RSWX", "7KQ4-M2XD-9PHF-W3RT-6YBN-C8JV-4TYP",
        "0000-0000-0000-0000-0000-0000-0000",
    ]
    .compactMap { try? RecoveryCode(typed: $0) }

    let store: InMemoryKeyStore
    let database: any DatabaseWriter
    let keys = SealingKeys()
    let memory: SetupMemory
    let ownerCheck = StubOwnerCheck()
    let clock = TestClock(TestDevice.monday)
    /// The codes new models make, in turn.
    let codeSequence = CodeSequence(TestDevice.codes)
    /// The way to the sync service, or `nil` as in a build that has none.
    let service: MadeUpKeyCopies?

    init(
        _ stored: [StoredKey] = [], failure: KeyStoreError? = nil, expectsExistingKey: Bool = false,
        service: MadeUpKeyCopies? = nil
    ) throws {
        self.service = service
        store = InMemoryKeyStore(stored, failure: failure)
        // In tests SQLiteData opens a new temporary database, whatever the path.
        database = try AtriumDatabase.open(
            at: URL(filePath: "/dev/null"),
            keys: keys,
            migrator: DatabaseMigrator(),
            mirror: SealedMirror([])
        )
        memory = .inMemory(expectsExistingKey)
    }

    /// Another device, without keys, whose database has this one's locked copies.
    func newDevice() throws -> TestDevice {
        let device = try TestDevice()
        try device.save(savedCopies())
        return device
    }

    /// A model for this device, as at launch. It isn't started.
    func launch() -> EncryptionModel {
        EncryptionModel(
            open: { [store, database, keys, clock] in
                KeyManager(store: store, database: database, keys: keys, mirror: SealedMirror([]), now: clock.now)
            },
            memory: memory,
            ownerCheck: ownerCheck,
            makeCode: { [codeSequence] in codeSequence.next() },
            pickGroups: { [2, 5] },
            pollInterval: .milliseconds(10),
            keyCopies: service?.service,
            uptime: { [service] in service?.uptime() ?? .now }
        )
    }

    /// A model for this device, started.
    func started() async -> EncryptionModel {
        let model = launch()
        await model.start()
        return model
    }

    func savedCopies() throws -> [KeyBackup] {
        try database.read(KeyCopies.read).all
    }

    func save(_ copies: [KeyBackup]) throws {
        try database.write(KeyCopies(copies).save)
    }
}

/// The owner's check, passing or not as the test says. While `holds` is set, it waits for `release()`, as the
/// owner would take a moment.
///
/// A check held for ten seconds gives up: it fails the test and doesn't pass. So a bug that waits for a check
/// the test never releases fails the tests instead of hanging them.
@MainActor
final class StubOwnerCheck: OwnerCheck {
    var passes = true
    var holds = false
    private(set) var asked = 0
    /// The checks waiting for `release()`, by the number of the request.
    private var held: [Int: CheckedContinuation<Bool, Never>] = [:]

    var method: String { "Face ID" }

    func confirm(reason: String) async -> Bool {
        asked += 1
        guard holds else { return passes }
        let request = asked
        return await withCheckedContinuation { check in
            held[request] = check
            Task {
                try? await Task.sleep(for: .seconds(10))
                giveUp(request)
            }
        }
    }

    /// Lets every held check finish, passing or not as `passes` then says.
    func release() {
        let waiting = held
        held = [:]
        for check in waiting.values { check.resume(returning: passes) }
    }

    private func giveUp(_ request: Int) {
        guard let check = held.removeValue(forKey: request) else { return }
        Issue.record("The owner's check waited ten seconds for release()")
        check.resume(returning: false)
    }
}

/// A clock the tests move.
final class TestClock: Sendable {
    private let date: Mutex<Date>

    init(_ date: Date) {
        self.date = Mutex(date)
    }

    @Sendable func now() -> Date {
        date.withLock { $0 }
    }

    func set(_ newDate: Date) {
        date.withLock { $0 = newDate }
    }
}

/// Codes to hand out in turn, starting again after the last.
final class CodeSequence: Sendable {
    private let state: Mutex<Int>
    let codes: [RecoveryCode]

    init(_ codes: [RecoveryCode]) {
        self.codes = codes
        state = Mutex(0)
    }

    func next() -> RecoveryCode {
        state.withLock { index in
            defer { index = (index + 1) % codes.count }
            return codes[index]
        }
    }
}

/// Waits until `condition` holds, for up to ten seconds.
@MainActor
func eventually(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<1000 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}

/// Two groups of `code`, as the owner would type them for the check of groups 3 and 6.
func typedGroups(of code: RecoveryCode) -> [String] {
    [code.groups[2].lowercased(), " \(code.groups[5]) "]
}

/// Counts calls, from any thread.
final class Attempts: Sendable {
    private let state = Mutex(0)

    /// Counts one more call, and returns how many there have been.
    func next() -> Int {
        state.withLock { count in
            count += 1
            return count
        }
    }

    var count: Int { state.withLock { $0 } }
}
