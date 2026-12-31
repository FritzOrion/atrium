import DesignSystem
import Foundation
import Persistence

// What the sync screens and Today say, apart from what never changes on a screen.

/// Dates, numbers and lengths of time as the sync screens write them, in the owner's locale and time zone.
struct SyncWords {
    /// The moment the screen shows, which decides what "today" is.
    let now: Date
    let locale: Locale
    let calendar: Calendar

    init(now: Date, locale: Locale, calendar: Calendar, timeZone: TimeZone) {
        self.now = now
        self.locale = locale
        var calendar = calendar
        calendar.timeZone = timeZone
        self.calendar = calendar
    }

    /// When something happened: "Just now", "Today at 8:02 AM", "Yesterday at 9:20 PM", or a longer ago `day(_:)`.
    ///
    /// - Parameter isInSentence: Whether it follows other words, as in "1 change, today at 8:02 AM".
    func date(_ date: Date, isInSentence: Bool = false) -> String {
        if abs(now.timeIntervalSince(date)) < 60 { return isInSentence ? "just now" : "Just now" }
        if calendar.isDate(date, inSameDayAs: now) { return "\(isInSentence ? "today" : "Today") at \(time(date))" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
            calendar.isDate(date, inSameDayAs: yesterday)
        {
            return "\(isInSentence ? "yesterday" : "Yesterday") at \(time(date))"
        }
        return day(date)
    }

    /// The day alone, in a sentence: "today at 8:02 AM", "yesterday", "Mar 2" or "Dec 30, 2026".
    func shortDay(_ date: Date) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return self.date(date, isInSentence: true) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now),
            calendar.isDate(date, inSameDayAs: yesterday)
        {
            return "yesterday"
        }
        return dayAlone(date)
    }

    /// When a text was written: "Mar 2 at 6:15 PM", or "Dec 30, 2026 at 6:15 PM" in another year.
    func day(_ date: Date) -> String {
        "\(dayAlone(date)) at \(time(date))"
    }

    private func dayAlone(_ date: Date) -> String {
        let isThisYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
        let day = style.month(.abbreviated).day()
        return date.formatted(isThisYear ? day : day.year())
    }

    /// Such as "1 change" or "1,200 changes".
    func changes(_ count: Int) -> String {
        "\(count.formatted(.number.locale(locale))) \(count == 1 ? "change" : "changes")"
    }

    /// How wrong the clock of this device is, such as "14 minutes ahead" or "1 day, 2 hours behind".
    func clock(wrongBy difference: TimeInterval) -> String {
        let length = Duration.seconds(abs(difference).rounded()).formatted(
            .units(allowed: [.days, .hours, .minutes], width: .wide, maximumUnitCount: 2).locale(locale))
        return "\(length) \(difference > 0 ? "ahead" : "behind")"
    }

    private func time(_ date: Date) -> String {
        date.formatted(style.hour().minute())
    }

    private var style: Date.FormatStyle {
        Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    }
}

/// What the card at the top of Settings › Sync says.
struct SyncCard: Equatable {
    let status: String
    let kind: AtriumStatusKind
    let message: String

    /// - Parameter device: The kind of device, such as "iPhone".
    init(_ status: SyncModel.Status, refused: RefusedChanges?, on device: String, words: SyncWords) {
        if let refused {
            self.init(
                "Change refused", .warning,
                refused.count == 1
                    ? "The sync service sent a change that wasn't signed with your key. Atrium refused it, so your data is "
                        + "as you left it."
                    : "The sync service sent \(words.changes(refused.count)) that weren't signed with your key. Atrium "
                        + "refused them, so your data is as you left it.")
            return
        }
        switch status {
        case .checking:
            self.init("Checking", .info, "Atrium is checking for changes from your other devices.")
        case .signedOut(let reason):
            switch reason {
            case .neverSignedIn:
                self.init("Not signed in", .warning, "This \(device) shows only what's already on it.")
            case .byOwner:
                self.init(
                    "Signed out", .warning,
                    "You signed out on this \(device), so it no longer syncs. Everything on it is still here.")
            case .removed:
                self.init(
                    "Signed out", .warning,
                    "This \(device) was removed from your devices, so it no longer syncs. Everything on it is still here."
                )
            }
        case .upToDate:
            self.init(
                "Up to date", .success, "While Atrium is open, your changes go to your other devices on their own.")
        case .sending(let count):
            self.init(
                "Sending", .info, "Sending \(words.changes(count)). You can keep working or close Atrium.")
        case .cantConnect:
            self.init(
                "Can't connect", .warning,
                "You can keep working. Your changes are saved on this \(device), and Atrium keeps trying to send them.")
        case .clockWrong(let difference):
            self.init(
                "Paused", .warning,
                "This \(device)'s clock is \(words.clock(wrongBy: difference)). The later edit wins, so a wrong clock "
                    + "could make an old edit win.")
        case .waitingForKey:
            self.init("Waiting for your key", .warning, "Sync starts once this \(device) has your key.")
        case .failed:
            self.init(
                "Can't sync", .danger,
                "Something in Atrium or the sync service needs fixing. Your changes are safe on this \(device), and "
                    + "Atrium keeps trying to send them.")
        }
    }

    private init(_ status: String, _ kind: AtriumStatusKind, _ message: String) {
        self.status = status
        self.kind = kind
        self.message = message
    }
}

// MARK: - Kept texts

extension KeptEntry {
    /// The item's name, or what to call it if it has none.
    var title: String {
        if let name = item.name, !name.allSatisfy(\.isWhitespace) { return name }
        switch item.state {
        case .here: return "Untitled \(text.itemWord)"
        case .waiting: return text.itemWord.prefix(1).uppercased() + text.itemWord.dropFirst()
        case .erased: return "Erased \(text.itemWord)"
        }
    }

    /// How the text starts, without line breaks, for the list.
    var preview: String {
        text.text.prefix(300).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Such as "Note · Written Mar 2 at 6:15 PM".
    func origin(_ words: SyncWords) -> String {
        "\(text.label) · Written \(words.day(text.writtenAt))"
    }

    /// What the item holds in the same place now.
    func now(_ words: SyncWords) -> Now {
        let word = text.itemWord
        switch item.state {
        case .here(let current, let editedAt, let isInTrash):
            let title = "In the \(word) now"
            return Now(
                title: editedAt.map { "\(title) · \(words.day($0))" } ?? title,
                text: current.flatMap { $0.allSatisfy(\.isWhitespace) ? nil : $0 },
                note: isInTrash ? "This \(word) is in the trash." : nil)
        case .waiting:
            return Now(title: "The \(word)", note: "Atrium can't show this \(word) on this device yet.")
        case .erased:
            return Now(
                title: "The \(word)",
                note: "This \(word) was erased. This text goes 30 days after that, so copy it if you want to keep it.")
        }
    }

    struct Now: Equatable {
        let title: String
        var text: String?
        /// Something to know about the item.
        let note: String?
    }

    /// What removing the text means, when Atrium asks.
    var removeWarning: String {
        let warning = "It goes from all your devices, and you can't undo that."
        guard case .here = item.state else { return warning }
        return "\(warning) The \(text.itemWord) keeps the text it has now."
    }

    /// Why the text is still there.
    static func removeFailure(_ problem: SyncProblem) -> String {
        problem == .cantConnect
            ? "Atrium can't connect right now, so the text is still there. Try again later."
            : "The text is still there. Try again later."
    }
}

/// A text that a screen shows whole, unless it's so long that the screen would stall.
struct ShownText: Equatable {
    let text: String
    let isCut: Bool

    init(_ whole: String, limit: Int = 10_000) {
        // Counting every character of a long text takes a moment, so it looks only as far as it needs to.
        let end = whole.index(whole.startIndex, offsetBy: limit, limitedBy: whole.endIndex) ?? whole.endIndex
        isCut = end < whole.endIndex
        text = isCut ? whole[..<end] + "…" : whole
    }
}

// MARK: - Today

extension SyncModel {
    /// What Today tells the owner about sync. A connection that fails isn't one of them, because it sorts itself out.
    public struct Notice: Equatable, Identifiable, Sendable {
        /// Stays the same while the notice applies.
        public let id: String
        public let title: String
        public let message: String
        public let systemImage: String
        public let kind: AtriumStatusKind
        public let actionTitle: String
        /// What its button does.
        public let action: Action
    }

    public enum Action: Equatable, Sendable {
        /// Opens Settings with these pages, one on top of the other.
        case open([SyncPage])
        /// Shows the screen for signing in.
        case signIn
    }

    public var notices: [Notice] {
        let words = SyncWords(now: clock.now(), locale: .current, calendar: .current, timeZone: .current)
        var notices: [Notice] = []
        if signIn?.isPutOff == true { notices.append(.signIn(on: DeviceName.current)) }
        if status == .signedOut(.removed) { notices.append(.removed(DeviceName.current)) }
        if case .clockWrong(let difference) = status {
            notices.append(.paused(clockWrongBy: difference, on: DeviceName.current, words: words))
        }
        if let refused { notices.append(.refused(refused.count, words: words)) }
        if let signedIn = Notice.signedIn(signIn?.newDevices ?? [], words: words) { notices.append(signedIn) }
        if let kept = Notice.kept(unseenKept) { notices.append(kept) }
        return notices
    }
}

extension SyncModel.Notice {
    static func paused(clockWrongBy difference: TimeInterval, on device: String, words: SyncWords) -> Self {
        Self(
            id: "sync.paused", title: "Sync is paused",
            message: "This \(device)'s clock is \(words.clock(wrongBy: difference)).", systemImage: "clock",
            kind: .warning, actionTitle: "Details", action: .open([.sync]))
    }

    static func refused(_ count: Int, words: SyncWords) -> Self {
        Self(
            id: "sync.refused",
            title: count == 1 ? "Atrium refused a change" : "Atrium refused \(words.changes(count))",
            message: count == 1
                ? "It wasn't signed with your key. Your data is as you left it."
                : "They weren't signed with your key. Your data is as you left it.",
            systemImage: "exclamationmark.triangle", kind: .warning, actionTitle: "Details", action: .open([.sync]))
    }

    /// - Returns: `nil` if `entries` is empty.
    static func kept(_ entries: [KeptEntry]) -> Self? {
        // The newest text of an item that still exists names the notice.
        guard let first = entries.first(where: { $0.item.state != .erased }) ?? entries.first else { return nil }
        let others = Set(entries.map(\.text.item)).count - 1
        let message =
            if first.item.state == .erased {
                entries.count == 1
                    ? "The \(first.text.itemWord) it's from was erased. You can still copy it."
                    : "The items they're from were erased. You can still copy them."
            } else {
                "“\(first.title)” \(others == 0 ? "" : others == 1 ? "and 1 other " : "and \(others) others ")changed on two "
                    + "devices. The later \(entries.count == 1 ? "edit shows" : "edits show")."
            }
        return Self(
            id: "sync.kept",
            title: entries.count == 1 ? "Atrium kept a text for you" : "Atrium kept \(entries.count) texts for you",
            message: message, systemImage: "note.text", kind: .info,
            actionTitle: entries.count == 1 ? "See it" : "See them", action: .open([.sync, .keptTexts]))
    }
}

/// A page about sync in Settings.
public enum SyncPage: Hashable, Sendable {
    case sync
    /// One of the devices that are signed in, by its ID. On the Mac they're on the same page as the rest.
    case device(SignedInDevice.ID)
    /// The list of kept texts. On the Mac they're on the same page as the rest.
    case keptTexts
    case keptText(KeptKey)
}
