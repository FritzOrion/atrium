import Core
import Foundation
import GRDB
import Persistence
import Sealing

/// One sync: this device's edits go to the service, the service's changes come here, and then this device's erases go. An
/// erase goes last because the service refuses one whose author hadn't seen everything the item holds.
///
/// Every step is saved as it's done, so a sync that stops partway loses nothing, and the next one goes on from there.
struct Conversation {
    let database: any DatabaseWriter
    let mirror: SealedMirror
    let keyring: Keyring
    let service: SyncService
    /// How many items to ask for in a page.
    let pageLimit: Int
    let now: @Sendable () -> Date

    /// Whether anything arrived, so that rows that were waiting may open now.
    private(set) var hasTakenItems = false
    private var hasRedated = false
    private var requestCount = 0

    /// How far apart this device's clock and the service's may be. It's also how far ahead of its clock the service takes
    /// an edit (`AHEAD` in `server/sync/src/sync.ts`).
    private static let allowance: TimeInterval = 10 * 60
    private static let mostRounds = 6
    /// Enough for 400,000 items. A service that always has one more page would keep a sync going for ever.
    private static let mostRequests = 2_000

    init(
        database: any DatabaseWriter, mirror: SealedMirror, keyring: Keyring, service: SyncService, pageLimit: Int,
        now: @escaping @Sendable () -> Date
    ) {
        self.database = database
        self.mirror = mirror
        self.keyring = keyring
        self.service = service
        self.pageLimit = pageLimit
        self.now = now
    }

    /// Syncs until nothing here is unsent. What the owner changes meanwhile goes in another round, and after six it waits
    /// for the next sync.
    mutating func run() async throws {
        try await database.write { [mirror, keyring] in try mirror.noticeShape(readingWith: keyring, in: $0) }
        for round in 1...Self.mostRounds {
            do {
                try await push(.edits)
                try await readPages()
                try await push(.erases)
                if try await database.read(mirror.unsentCount) == 0 { return }
            } catch is StartAgain {
                guard round < Self.mostRounds else {
                    Log.sync.error("The sync service keeps asking this device to start again")
                    throw SyncProblem.failed
                }
            }
        }
    }

    private mutating func push(_ kind: Push.Kind) async throws {
        var cursor = SendingCursor()
        while let push = try await nextPush(of: kind, after: cursor) {
            guard let answer = try await ask(.push(push.changes), for: PushAnswer.self) else { continue }
            let date = now()
            try await database.write { [mirror, keyring] db in
                try mirror.take(
                    answer.items, answering: push, mark: answer.mark, at: date, checkingWith: keyring, in: db)
            }
            hasTakenItems = hasTakenItems || !answer.items.isEmpty
            cursor = push.end
        }
    }

    private func nextPush(of kind: Push.Kind, after cursor: SendingCursor) async throws -> Push? {
        try await database.read { [mirror, keyring] db in
            try mirror.nextPush(of: kind, after: cursor, signingWith: keyring, in: db)
        }
    }

    private mutating func readPages() async throws {
        var isMore = true
        while isMore {
            let start = try await database.read(SyncState.read).cursor
            guard let page = try await ask(.page(since: start, limit: pageLimit), for: Page.self) else {
                throw brokenReply("said a page was dated ahead")
            }
            // The service refuses a cursor that's too large for JavaScript to count with, so one must never be saved.
            guard page.cursor > start || (page.cursor == start && !page.more), page.cursor < 1 << 53 else {
                throw brokenReply("sent a page that goes nowhere")
            }
            let date = now()
            try await database.write { [mirror, keyring] db in
                try mirror.take(
                    page.answer.items, readingTo: page.cursor, mark: page.answer.mark, at: date,
                    checkingWith: keyring, in: db)
            }
            hasTakenItems = hasTakenItems || !page.answer.items.isEmpty
            isMore = page.more
        }
    }

    /// Asks the service one thing.
    ///
    /// - Returns: Its answer, or `nil` if a change in the push was dated ahead of its clock. By then, those changes have
    ///   today's time, so send them again.
    /// - Throws: `StartAgain` once this device is ready to.
    private mutating func ask<Answer: Decodable>(
        _ question: SyncRequest.Question, for answer: Answer.Type
    ) async throws -> Answer? {
        requestCount += 1
        guard requestCount <= Self.mostRequests else {
            Log.sync.error("The sync service never lets a sync end")
            throw SyncProblem.failed
        }
        let state = try await database.read(SyncState.read)
        let request = SyncRequest(epoch: state.epoch, mark: state.mark, question: question)
        let body = try await service.post("v1/sync", JSONEncoder.forService.encode(request))
        guard let reply = try? JSONDecoder().decode(SyncReply<Answer>.self, from: body) else {
            throw brokenReply("broke the contract")
        }

        let difference = now().timeIntervalSince(reply.now)
        guard abs(difference) <= Self.allowance else { throw SyncProblem.clockWrong(by: difference) }
        switch reply.status {
        case .ok(let answer): return answer
        case .startAgain(let epoch):
            Log.sync.notice("Starting again with the sync service")
            try await database.write { [mirror] in try mirror.startAgain(epoch: epoch, in: $0) }
            throw StartAgain()
        case .ahead:
            try await redate(aheadOf: reply.now)
            return nil
        }
    }

    /// The clocks agree, so the changes dated ahead were made while this device's clock was wrong. It dates them again,
    /// once. A change that's still ahead was sent before, and waits until its time has come.
    private mutating func redate(aheadOf serviceTime: Date) async throws {
        guard !hasRedated else {
            let latest = try await database.read(mirror.latestUnsent)
            throw SyncProblem.clockWrong(by: (latest ?? now()).timeIntervalSince(serviceTime))
        }
        hasRedated = true
        let date = now()
        try await database.write { [mirror] in
            try mirror.redate(aheadOf: serviceTime, now: date, allowance: Self.allowance, in: $0)
        }
    }

    private func brokenReply(_ what: StaticString) -> SyncProblem {
        Log.sync.error("The sync service \(what, privacy: .public)")
        return .failed
    }
}

/// The service told this device to start again, and it's ready to.
private struct StartAgain: Error {}

extension JSONEncoder {
    /// Without a backslash before each slash, which sealed values are full of.
    static var forService: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return encoder
    }
}
