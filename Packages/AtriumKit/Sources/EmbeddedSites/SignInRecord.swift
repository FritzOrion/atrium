import Foundation

/// When the owner had to sign in to each embedded site, so spike C1 can tell how long a sign-in lasts.
///
/// It keeps site IDs, what happened and dates, nothing else: never a page's address, its content or anything
/// the owner types. Atrium notes the kind of page a tab shows (`Page.Kind`), and the record turns that into events:
/// a sign-in page after one of the site's own pages means a sign-in was needed, and the site's own page after a
/// sign-in page means the owner signed in.
///
/// Limits: an abandoned sign-in that returns to the site's own pages looks like one that finished, and a site
/// that still works signed out, as ChatGPT does, only shows a sign-in page when the owner asks for one.
public struct SignInRecord: Codable, Equatable, Sendable {
    public enum EventKind: String, Codable, Sendable {
        /// A sign-in page appeared: the owner had to sign in.
        case signInNeeded
        /// The site's own page appeared after a sign-in page: the owner signed in.
        case signedIn
        /// The owner used the tab that day. At most one a day for each site.
        case used
    }

    public struct Event: Codable, Equatable, Sendable {
        public var site: String
        public var kind: EventKind
        public var date: Date

        public init(site: String, kind: EventKind, date: Date) {
            self.site = site
            self.kind = kind
            self.date = date
        }
    }

    /// Oldest first.
    public private(set) var events: [Event]

    /// Enough for years of daily use. Past it, the oldest events go.
    public static let eventLimit = 2_000

    public init(events: [Event] = []) {
        self.events = Array(events.suffix(Self.eventLimit))
    }

    /// Notes the kind of page a site's tab is showing. Returns whether the record changed, so it can be saved.
    @discardableResult
    public mutating func note(_ kind: Page.Kind, site: String, at date: Date, calendar: Calendar) -> Bool {
        switch kind {
        case .signIn:
            guard lastSignInEvent(of: site)?.kind != .signInNeeded else { return false }
            append(Event(site: site, kind: .signInNeeded, date: date))
            return true
        case .site:
            var changed = false
            if lastSignInEvent(of: site)?.kind == .signInNeeded {
                append(Event(site: site, kind: .signedIn, date: date))
                changed = true
            }
            let usedToday = events.contains {
                $0.site == site && $0.kind == .used && calendar.isDate($0.date, inSameDayAs: date)
            }
            if !usedToday {
                append(Event(site: site, kind: .used, date: date))
                changed = true
            }
            return changed
        case .elsewhere:
            return false
        }
    }

    /// Removes everything about a site, as when the owner makes Atrium forget its sign-in.
    public mutating func forget(site: String) {
        events.removeAll { $0.site == site }
    }

    /// What the record says about one site.
    public func summary(for site: String, now: Date, calendar: Calendar) -> SignInSummary {
        let events = events.filter { $0.site == site }
        let used = events.filter { $0.kind == .used }

        // Each sign-in lasts from when the owner signed in until the next sign-in page, or until now.
        var spans: [(start: Date, end: Date?)] = []
        for event in events {
            switch event.kind {
            case .signedIn:
                spans.append((event.date, nil))
            case .signInNeeded:
                if let last = spans.last, last.end == nil { spans[spans.count - 1].end = event.date }
            case .used:
                break
            }
        }
        let days = { (start: Date, end: Date) in
            calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: end))
                .day ?? 0
        }
        let current = spans.last.flatMap { $0.end == nil ? $0.start : nil }
        let firstSignIn = spans.first?.start
        return SignInSummary(
            signedInSince: current,
            daysSignedIn: current.map { days($0, now) },
            longestDays: spans.map { days($0.start, $0.end ?? now) }.max(),
            signInsNeededSinceFirst: firstSignIn.map { first in
                events.filter { $0.kind == .signInNeeded && $0.date > first }.count
            } ?? 0,
            daysUsed: used.count,
            lastUsed: used.last?.date
        )
    }

    private func lastSignInEvent(of site: String) -> Event? {
        events.last { $0.site == site && $0.kind != .used }
    }

    private mutating func append(_ event: Event) {
        events.append(event)
        if events.count > Self.eventLimit { events.removeFirst(events.count - Self.eventLimit) }
    }
}

/// How one site's sign-in has fared, for the sign-in test.
public struct SignInSummary: Equatable, Sendable {
    /// When the owner last signed in, if no sign-in page has appeared since.
    public var signedInSince: Date?
    /// Whole days the current sign-in has lasted, counting calendar days.
    public var daysSignedIn: Int?
    /// The longest a sign-in has lasted, in whole days, counting the current one.
    public var longestDays: Int?
    /// Sign-in pages that appeared after the owner first signed in. Each meant signing in again.
    public var signInsNeededSinceFirst: Int
    /// The days the owner used the tab.
    public var daysUsed: Int
    public var lastUsed: Date?

    /// How long a sign-in must last for spike C1 to pass.
    public static let goalDays = 30

    /// Whether a sign-in has lasted `goalDays`.
    public var reachedGoal: Bool { (longestDays ?? 0) >= Self.goalDays }

    public init(
        signedInSince: Date? = nil,
        daysSignedIn: Int? = nil,
        longestDays: Int? = nil,
        signInsNeededSinceFirst: Int = 0,
        daysUsed: Int = 0,
        lastUsed: Date? = nil
    ) {
        self.signedInSince = signedInSince
        self.daysSignedIn = daysSignedIn
        self.longestDays = longestDays
        self.signInsNeededSinceFirst = signInsNeededSinceFirst
        self.daysUsed = daysUsed
        self.lastUsed = lastUsed
    }
}
