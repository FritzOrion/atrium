import Foundation
import Synchronization
import Testing

@Suite("Random histories", .needsService, .usesService)
struct HistoryTests {
    /// Each seed gives two histories, one of them with a rewind. `ATRIUM_SYNC_SEEDS` is a number, such as `37`, or a range,
    /// such as `1-400`.
    static let plans: [History.Plan] = {
        let bounds = (ProcessInfo.processInfo.environment["ATRIUM_SYNC_SEEDS"] ?? "1-20").split(separator: "-")
            .compactMap { Int($0) }
        guard let first = bounds.first, let last = bounds.last, first <= last else { return [] }
        return (first...last).flatMap { seed in [false, true].map { History.Plan(seed: seed, hasRewind: $0) } }
    }()
    static let sum = Mutex((histories: 0, totals: Totals()))

    @Test("Every device ends with the same items, and nothing the owner typed is lost", arguments: plans)
    func promises(plan: History.Plan) async throws {
        let history = History(plan)
        let problems = try await history.run()
        #expect(problems == [], "ATRIUM_SYNC_SEEDS=\(plan.seed) runs it again")
        let totals = await history.totals
        Self.sum.withLock {
            $0.histories += 1
            $0.totals += totals
            guard $0.histories == Self.plans.count else { return }
            let sum = $0.totals
            print(
                """
                \($0.histories) histories, \(sum.rewinds) with a rewind: \(sum.edits) edits, \(sum.typed) texts typed, \
                \(sum.kept) kept, \(sum.trashed) items trashed or put back, \(sum.erased) erased, \
                \(sum.actsDuringSync) things done during a sync, \(sum.overlappingSyncs) overlapping syncs, \
                \(sum.failedSyncs) syncs cut short, \(sum.backAfterRewind) items erased before a rewind and back after it.
                """)
        }
    }
}
