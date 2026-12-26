import Foundation
import GRDB
import Sealing
import Synchronization
import Testing

@testable import Persistence

@Suite("Opening waiting rows in batches")
struct MirrorBatchTests {
    /// A fixture without the key, with `count` lists and a task in each, all from other devices and all waiting.
    static func waiting(_ count: Int) throws -> MirrorFixture {
        let fixture = try MirrorFixture(withKey: false)
        for _ in 0..<count {
            let list = UUID()
            try fixture.fromSync("sealedLists", list, sealing: ["title": .text("List")])
            try fixture.fromSync(
                "sealedTasks", UUID(), sealing: ["title": .text("Task"), "isDone": .integer(0)],
                asIs: ["listID": list.lowercased])
        }
        #expect(try fixture.waitingRows().count == 2 * count)
        return fixture
    }

    @Test("A batch stops at its limit, and the next starts where it stopped, parents first")
    func cursor() throws {
        let fixture = try Self.waiting(5)
        fixture.keys.update(fixture.keyring)
        let mirror = MirrorFixture.mirror

        // Lists come first: three, then the last two and a task, then the other tasks.
        let first = try fixture.database.write {
            try mirror.openWaitingRows(in: $0, from: WaitingRowsCursor(), limit: 3)
        }
        #expect(first.opened == 3)
        #expect(first.next?.table == 0)
        #expect(try fixture.count("lists") == 3)
        #expect(try fixture.count("tasks") == 0)

        let second = try fixture.database.write {
            try mirror.openWaitingRows(in: $0, from: #require(first.next), limit: 3)
        }
        #expect(second.opened == 3)
        #expect(second.next?.table == 1)
        #expect(try fixture.count("lists") == 5)
        #expect(try fixture.count("tasks") == 1)

        let third = try fixture.database.write {
            try mirror.openWaitingRows(in: $0, from: #require(second.next), limit: 10)
        }
        #expect(third.opened == 4)
        #expect(third.next == nil)
        #expect(try fixture.waitingRows().isEmpty)
    }

    @Test("Rows that still can't open are tried once, and the pass ends")
    func stuckRows() throws {
        let fixture = try Self.waiting(2)
        try fixture.fromSync("sealedLists", UUID(), asIs: ["title": "not sealed"])
        fixture.keys.update(fixture.keyring)

        var cursor: WaitingRowsCursor? = WaitingRowsCursor()
        var opened = 0
        var batches = 0
        while let start = cursor {
            let batch = try fixture.database.write {
                try MirrorFixture.mirror.openWaitingRows(in: $0, from: start, limit: 1)
            }
            opened += batch.opened
            cursor = batch.next
            batches += 1
            try #require(batches < 20, "The pass doesn't end")
        }
        #expect(opened == 4)
        #expect(try fixture.waitingRows().count == 1)
    }

    @Test("The background pass opens every row, whatever the batch size", arguments: [1, 2, 3, 7, 250])
    func batchSizes(batchSize: Int) async throws {
        let fixture = try Self.waiting(5)
        fixture.keys.update(fixture.keyring)
        #expect(try await MirrorFixture.mirror.openWaitingRows(in: fixture.database, batchSize: batchSize) == 10)
        #expect(try fixture.waitingRows().isEmpty)
        #expect(try fixture.count("lists") == 5)
        #expect(try fixture.count("tasks") == 5)
    }

    @Test("Each batch is a write of its own, so an edit waits for one batch at most")
    func separateWrites() async throws {
        let fixture = try Self.waiting(5)
        fixture.keys.update(fixture.keyring)
        let watcher = CommitWatcher(tables: ["lists", "tasks"])
        fixture.database.add(transactionObserver: watcher)

        try await MirrorFixture.mirror.openWaitingRows(in: fixture.database, batchSize: 3)

        #expect(watcher.rowsPerCommit == [3, 3, 3, 1])
    }

    @Test("A pass cancelled before it starts opens nothing")
    func cancelledFirst() async throws {
        let fixture = try Self.waiting(5)
        fixture.keys.update(fixture.keyring)
        let pass = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await MirrorFixture.mirror.openWaitingRows(in: fixture.database, batchSize: 1)
        }
        await #expect(throws: CancellationError.self) { try await pass.value }
        #expect(try fixture.waitingRows().count == 10)
    }

    @Test("Cancelling stops the pass after the batch that's running, and the next pass opens the rest")
    func cancelledMidway() async throws {
        let fixture = try Self.waiting(5)
        fixture.keys.update(fixture.keyring)
        let canceller = CancelOnCommit(tables: ["lists", "tasks"])
        fixture.database.add(transactionObserver: canceller)

        // The pass waits for the gate, so the canceller has it before its first batch commits.
        let (gate, open) = AsyncStream.makeStream(of: Never.self)
        let pass = Task {
            for await _ in gate {}
            return try await MirrorFixture.mirror.openWaitingRows(in: fixture.database, batchSize: 3)
        }
        canceller.cancelAfterNextWrite(pass)
        open.finish()

        await #expect(throws: CancellationError.self) { try await pass.value }
        #expect(try fixture.count("lists") == 3)
        #expect(try fixture.waitingRows().count == 7)

        #expect(try await MirrorFixture.mirror.openWaitingRows(in: fixture.database, batchSize: 3) == 7)
        #expect(try fixture.waitingRows().isEmpty)
    }

    @Test("A pass with nothing waiting opens nothing")
    func nothingWaits() async throws {
        let fixture = try MirrorFixture()
        #expect(try await MirrorFixture.mirror.openWaitingRows(in: fixture.database) == 0)
    }
}

/// Counts the rows each committed transaction wrote to some tables.
final class CommitWatcher: TransactionObserver, Sendable {
    private let tables: Set<String>
    private let state = Mutex((current: 0, commits: [Int]()))

    init(tables: Set<String>) {
        self.tables = tables
    }

    /// For each commit that wrote to the tables, how many rows it wrote, in order.
    var rowsPerCommit: [Int] {
        state.withLock { $0.commits }
    }

    func observes(eventsOfKind eventKind: DatabaseEventKind) -> Bool {
        tables.contains(eventKind.tableName)
    }

    func databaseDidChange(with event: DatabaseEvent) {
        state.withLock { $0.current += 1 }
    }

    func databaseDidCommit(_ db: Database) {
        state.withLock { state in
            if state.current > 0 { state.commits.append(state.current) }
            state.current = 0
        }
    }

    func databaseDidRollback(_ db: Database) {
        state.withLock { $0.current = 0 }
    }
}

/// Cancels a task when a transaction that writes to some tables commits.
final class CancelOnCommit: TransactionObserver, Sendable {
    private let tables: Set<String>
    private let state = Mutex((wrote: false, task: Task<Int, any Error>?.none))

    init(tables: Set<String>) {
        self.tables = tables
    }

    /// Cancels `task` once the next transaction that writes to the tables commits.
    func cancelAfterNextWrite(_ task: Task<Int, any Error>) {
        state.withLock { $0.task = task }
    }

    func observes(eventsOfKind eventKind: DatabaseEventKind) -> Bool {
        tables.contains(eventKind.tableName)
    }

    func databaseDidChange(with event: DatabaseEvent) {
        state.withLock { $0.wrote = true }
    }

    func databaseDidCommit(_ db: Database) {
        state.withLock { state in
            if state.wrote {
                state.task?.cancel()
                state.task = nil
            }
            state.wrote = false
        }
    }

    func databaseDidRollback(_ db: Database) {
        state.withLock { $0.wrote = false }
    }
}
