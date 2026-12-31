/// When Atrium syncs next. This is the one place that decides it, from what has happened so far:
/// - **At once,** when someone asks: Atrium opened its database or came to the front, the key arrived, or the owner pressed
///   a button.
/// - **A second after the owner's last edit.** More typing postpones it, but never past five seconds from the first edit.
/// - **Every few seconds,** to hear what the other devices changed: 5 in front, 30 while another app is in front, and never
///   in the background.
/// - **Without a connection, every 2 seconds in front,** so that two devices in front match within 10 seconds after it
///   returns. At worst, the first tries again after 2 seconds, and the other hears of its changes 5 seconds later. Most such
///   tries reach nobody. Some do reach the service, which answered with an error of its own (500 or more), but an owner has
///   too few devices for that to be a burden.
///
/// While something needs fixing (`SyncProblem.failed`), it waits twice as long as usual, then twice that, up to a minute,
/// because each try may cost the service work.
///
/// It holds no clock and no timer. `SyncModel` tells it what happens, and wakes when `next` says.
///
/// Its times are from a clock that only goes forward, so the schedule stays right when the owner corrects a wrong one.
struct SyncSchedule {
    typealias Instant = ContinuousClock.Instant

    /// Whether there's a key. Nothing syncs without one.
    var hasKey = false
    /// Whether the device is signed out. Nothing syncs then either, and what's asked waits.
    var isSignedOut = false
    private(set) var presence = SyncModel.Presence.away
    private var askedAt: Instant?
    /// The owner's edits since the last sync began.
    private var edits: (first: Instant, last: Instant)?
    private var endedAt: Instant?
    /// How many syncs in a row found something that needs fixing.
    private var failures = 0
    /// Whether the last sync couldn't connect.
    private var isOffline = false

    /// When to sync next, or `nil` while there's nothing to wait for. If it has passed, sync now.
    var next: Instant? {
        guard canSync else { return nil }
        let afterEdits = edits.map { min($0.last + .seconds(1), $0.first + .seconds(5)) }
        let check = endedAt.flatMap { ended in wait.map { ended + $0 } }
        return [askedAt, afterEdits, check].compactMap(\.self).min()
    }

    var canSync: Bool { hasKey && !isSignedOut }

    /// Whether a sync that someone asked for is still to begin.
    var isAsked: Bool { canSync && askedAt != nil }

    /// How long to wait after a sync before the next check.
    private var wait: Duration? {
        let usual: Duration
        switch presence {
        case .front: usual = isOffline ? .seconds(2) : .seconds(5)
        case .behind: usual = .seconds(30)
        case .away: return nil
        }
        // Six times twice as long is past a minute from either, and more could overflow.
        return failures == 0 ? usual : min(usual * (1 << min(failures, 6)), .seconds(60))
    }

    /// Someone asks for a sync, so earlier failures no longer count.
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

    mutating func end(at now: Instant, with outcome: SyncOutcome) {
        endedAt = now
        failures = outcome == .stopped(.failed) ? failures + 1 : 0
        isOffline = outcome == .stopped(.cantConnect)
    }
}
