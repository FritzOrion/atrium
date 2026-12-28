import Foundation
import Persistence
import Sealing
import Synchronization

/// A stand-in for the sync service, for demos and tests. It takes every change a device sends, and sends only what it's
/// given. It decides nothing, so what the real service does is tested with the real one (`make test-sync`).
final class MadeUpService: Sendable {
    struct State {
        var now: Date
        /// How far its clock is ahead of `now`.
        var skew: TimeInterval = 0
        /// Why it fails, if it does.
        var problem: SyncProblem?
        /// Whether it takes for ever to answer.
        var isStuck = false
        /// What the next page brings.
        var arriving: [Field] = []
        var kept: [Field] = []
        /// How many changes it has.
        fileprivate var changes = 0
    }

    /// A value as the service stores it.
    struct Field: Encodable {
        var table, id, column, time: String
        var value: String?
        var signature: String
    }

    private let state: Mutex<State>
    private static let epoch = String(repeating: "e", count: 32)

    init(now: Date) {
        state = Mutex(State(now: now))
    }

    func set(_ change: @Sendable (inout State) -> Void) {
        state.withLock { change(&$0) }
    }

    var now: Date { state.withLock { $0.now } }

    var service: SyncService {
        SyncService { [self] path, body async throws(SyncProblem) in
            if state.withLock({ $0.isStuck }) {
                try? await Task.sleep(for: .seconds(3600))
                throw .cantConnect
            }
            return try answer(path, body)
        }
    }

    private func answer(_ path: String, _ body: Data) throws(SyncProblem) -> Data {
        let result = state.withLock { state -> Result<Data, SyncProblem> in
            if let problem = state.problem { return .failure(problem) }
            let request = String(decoding: body, as: UTF8.self)
            if path == "v1/kept" {
                // It names what to remove by its time, which no two have in common.
                state.kept.removeAll { request.contains(#""remove""#) && request.contains($0.time) }
                return Self.json(KeptAnswer(kept: state.kept))
            }
            let isPage = request.contains(#""since""#)
            let items = isPage ? Item.group(state.arriving) : []
            if isPage { state.arriving = [] }
            if !isPage || !items.isEmpty { state.changes += 1 }
            return Self.json(
                Answer(
                    epoch: Self.epoch, now: Int((state.now + state.skew).timeIntervalSince1970 * 1000),
                    mark: "\(state.changes):\(Self.epoch)", items: items, cursor: state.changes))
        }
        return try result.get()
    }

    private static func json(_ answer: some Encodable) -> Result<Data, SyncProblem> {
        (try? JSONEncoder().encode(answer)).map { .success($0) } ?? .failure(.failed)
    }

    /// The answer to a push or a page. A push passes over the last two.
    private struct Answer: Encodable {
        var status = "ok"
        let epoch: String
        let now: Int
        let mark: String
        let items: [Item]
        let cursor: Int
        var more = false
    }

    private struct KeptAnswer: Encodable {
        let kept: [Field]
        var more = false
    }

    private struct Item: Encodable {
        let table, id: String
        let fields: [Field]

        static func group(_ fields: [Field]) -> [Item] {
            Dictionary(grouping: fields, by: \.id).values
                .map { Item(table: $0[0].table, id: $0[0].id, fields: $0) }
        }
    }
}

extension MadeUpService.Field {
    /// A text that was written at `date` on another device with `key`.
    init(
        _ column: String, _ text: String, of item: SyncedItem, at date: Date,
        random: UInt64 = .random(in: .min ... .max), key: ContentKey
    ) throws {
        let keyring = Keyring(current: key)
        let address = try FieldAddress(table: SyncedTable.sealedName(of: item.table), column: column, row: item.id)
        guard let time = EditTime(now: date, random: random, replacing: nil) else {
            throw SyncProblem.failed
        }
        let value = try keyring.seal(.text(text), at: address)
        self.init(
            table: address.table, id: item.id.uuidString.lowercased(), column: column, time: time.text, value: value,
            signature: keyring.sign(SignedChange(editOf: address, time: time, value: value)))
    }
}
