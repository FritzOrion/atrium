import Foundation

/// The four parts of the owner's day. The Today hero and the canvas palette follow it.
public enum DayPhase: String, CaseIterable, Codable, Sendable, Identifiable {
    case morning
    case day
    case evening
    case night

    public var id: String { rawValue }

    /// The label in the time-of-day switch.
    public var title: String {
        switch self {
        case .morning: "Morning"
        case .day: "Day"
        case .evening: "Evening"
        case .night: "Night"
        }
    }

    public var systemImage: String {
        switch self {
        case .morning: "sunrise"
        case .day: "sun.max"
        case .evening: "sunset"
        case .night: "moon"
        }
    }
}

extension DayPhase {
    /// When each phase starts, as a wall-clock time. Later, these come from the owner's wake and bed times.
    public struct Schedule: Equatable, Sendable {
        /// Minutes after midnight.
        public let morning: Int
        public let day: Int
        public let evening: Int
        public let night: Int

        /// Returns `nil` unless the four start times increase within one day.
        public init?(morning: Int, day: Int, evening: Int, night: Int) {
            guard 0 <= morning, morning < day, day < evening, evening < night, night < 24 * 60 else { return nil }
            self.morning = morning
            self.day = day
            self.evening = evening
            self.night = night
        }

        private init(uncheckedMorning morning: Int, day: Int, evening: Int, night: Int) {
            self.morning = morning
            self.day = day
            self.evening = evening
            self.night = night
        }

        /// Morning 05:00, day 11:00, evening 17:00, night 21:00.
        public static let standard = Schedule(uncheckedMorning: 5 * 60, day: 11 * 60, evening: 17 * 60, night: 21 * 60)

        public func start(of phase: DayPhase) -> Int {
            switch phase {
            case .morning: morning
            case .day: day
            case .evening: evening
            case .night: night
            }
        }
    }

    /// The phase at `date` on the wall clock of `calendar`.
    public static func at(_ date: Date, calendar: Calendar = .current, schedule: Schedule = .standard) -> DayPhase {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        switch minute {
        case schedule.morning..<schedule.day: return .morning
        case schedule.day..<schedule.evening: return .day
        case schedule.evening..<schedule.night: return .evening
        default: return .night
        }
    }

    /// The next moment after `date` when the phase changes. Handles daylight-saving changes.
    public static func nextChange(after date: Date, calendar: Calendar = .current, schedule: Schedule = .standard)
        -> Date
    {
        let candidates = DayPhase.allCases.compactMap { phase -> Date? in
            let start = schedule.start(of: phase)
            let parts = DateComponents(hour: start / 60, minute: start % 60, second: 0)
            return calendar.nextDate(after: date, matching: parts, matchingPolicy: .nextTime)
        }
        return candidates.min() ?? date.addingTimeInterval(60 * 60)
    }
}
