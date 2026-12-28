/// When Atrium syncs next. This is the one place that decides it, from what has happened so far:
/// - **At once,** when someone asks: Atrium opened its database or came to the front, the key arrived, or the owner pressed
///   a button.
/// - **A second after the owner's last edit.** More typing postpones it, but never past five seconds from the first edit.
/// - **Every few seconds,** to hear what the other devices changed: 5 in front, 30 while another app is in front, and never
///   in the background. After a failure it waits twice as long, then twice that, up to a minute.
///
/// It holds no clock and no timer. `SyncModel` tells it what happens, and wakes when `next` says.
///
/// Its times are from a clock that only goes forward, so the schedule stays right when the owner corrects a wrong one.
struct SyncSchedule {
    typealias Instant = ContinuousClock.Instant

    /// Whether there's a key. Nothing syncs without one.
    var hasKey = false
    private(set) var presence = SyncModel.Presence.away
    private var askedAt: Instant?
    /// The owner's edits since the last sync began.
    private var edits: (first: Instant, last: Instant)?
    private var endedAt: Instant?
    /// How many syncs have failed in a row.
    private var failures = 0

    /// When to sync next, or `nil` while there's nothing to wait for. If it has passed, sync now.
    var next: Instant? {
        guard hasKey else { return nil }
        let afterEdits = edits.map { min($0.last + .seconds(1), $0.first + .seconds(5)) }
        let check = endedAt.flatMap { ended in wait.map { ended + $0 } }
        return [askedAt, afterEdits, check].compactMap(\.self).min()
    }

    /// Whether a sync that someone asked for hasn't begun.
    var isAsked: Bool { askedAt != nil }

    /// How long to wait after a sync before the next check.
    private var wait: Duration? {
        let usual: Duration
        switch presence {
        case .front: usual = .seconds(5)
        case .behind: usual = .seconds(30)
        case .away: return nil
        }
        // Six times twice as long is past a minute from either, and more could overflow.
        return failures == 0 ? usual : min(usual * (1 << min(failures, 6)), .seconds(60))
    }

    /// Someone asks for a sync, so what failed before no longer counts.
    mutating func ask(at now: Instant) {
        failures = 0
        askedAt = askedAt ?? now
    }

    /// Atrium came to the front, went behind another app or left the screen. Coming to the front asks for a sync.
    mutating func enter(_ presence: SyncModel.Presence, at now: Instant) {
        self.presence = presence
        if presence == .front { ask(at: now) }
    }

    /// The owner changed something.
    mutating func noteEdit(at now: Instant) {
        failures = 0
        edits = (edits?.first ?? now, now)
    }

    /// The service has everything, so no edit waits.
    mutating func noteNothingUnsent() {
        edits = nil
    }

    /// A sync begins. It takes what was asked and edited until now with it.
    mutating func begin() {
        askedAt = nil
        edits = nil
    }

    mutating func end(at now: Instant, failed: Bool) {
        endedAt = now
        failures = failed ? failures + 1 : 0
    }
}
