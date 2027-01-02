import Foundation
import GRDB
import Sealing
import Synchronization
import Testing

@testable import Persistence
@testable import Planner
@testable import Planning
@testable import Sync

/// A random history of the owner planning on three devices for about two weeks. They add, tick, move, repeat, stop, let go,
/// put back, erase and wrap up, on screens that can be old, while connections drop and the service may go back in time. The seed
/// decides everything.
///
/// `History` checks the sync engine with any table. This one checks what the owner would notice.
actor PlannerHistory {
    private let world: World
    private var devices: [PlanningDevice] = []
    /// What each device last showed. The owner can act on it after more has arrived.
    private var screens: [Agenda] = []
    private var gone: [[LetGo]] = [[], [], []]
    private var random: SeededNumbers
    /// Whether the service is restored from a copy halfway, as in every fourth history.
    private let goesBack: Bool
    private var isFailing = true
    private var step = 0
    private var moment = ""
    private var problems: [String] = []
    private let watch = Watch()
    private(set) var totals = PlannerTotals()

    // MARK: What the owner did

    /// The titles they typed, with the ID of what each became.
    private var typed: [String: UUID] = [:]
    /// What they erased for good from a list.
    private var erased: Set<UUID> = []
    /// What they chose last for what repeats, by its ID and column, with when they did that and the time before.
    private var chosen: [UUID: [String: (value: String, at: Date, before: Date)]] = [:]
    /// The tasks that they ever made repeat.
    private var started: Set<UUID> = []
    /// The latest day of something that they erased for good, by what it's a day of.
    private var erasedDays: [UUID: Day] = [:]
    /// The latest thing they asked for, by task and column, with the time that its edit got. It has no value once they erased
    /// the task: if another device moved it meanwhile, it's back as that device had it.
    private var asked: [UUID: [String: (time: String, value: String?)]] = [:]

    init(seed: Int) throws {
        random = SeededNumbers(state: UInt64(seed) &* 7919)
        goesBack = seed.isMultiple(of: 4)
        // The IDs of days come from the key, and their order decides what the owner does next.
        var bytes = SeededNumbers(state: random.next())
        world = World(
            key: try ContentKey(rawRepresentation: Data((0..<32).map { _ in UInt8.random(in: 0...255, using: &bytes) }))
        )
    }

    func run() async throws -> [String] {
        world.wait(TimeInterval(roll(5_000_000)))
        for skew in [0, -3 * minute, 3 * minute] {
            let new = try PlanningDevice(in: world, skew: skew, random: SeededNumbers(state: random.next()))
            let number = devices.count
            new.device.onRequest { [unowned self] _, send in try await carry(from: number, send) }
            devices.append(new)
            screens.append(try await new.agenda())
        }
        for turn in 0..<220 {
            moment = "turn \(turn)"
            if goesBack, turn == 90 { try await world.service.copy() }
            if goesBack, turn == 130 { try await world.service.rewind() }
            if roll(20) < 14 { try await act(on: roll(3)) } else { await sync(roll(3)) }
            for number in devices.indices { try await look(at: number) }
            try await watch.look(at: devices.map(\.device), in: world, "turn \(turn)")
        }
        (isFailing, moment) = (false, "the end")
        for _ in 0..<3 {
            for number in devices.indices { await sync(number) }
        }
        try await atTheEnd()
        return problems
    }

    /// A request or its answer can vanish, and the owner goes on meanwhile.
    private func carry(from number: Int, _ send: @Sendable () async throws -> Data) async throws -> Data {
        guard isFailing else { return try await send() }
        let (fate, typing) = (roll(8), roll(4))
        if fate == 0 { throw SyncProblem.cantConnect }
        if typing == 0 { try await act(on: number, within: 20) }
        let answer = try await send()
        if typing == 1 { try await act(on: number, within: 20) }
        if fate == 1 { throw SyncProblem.cantConnect }
        return answer
    }

    private func sync(_ number: Int) async {
        switch await devices[number].device.sync() {
        case .done: break
        case .stopped(.cantConnect) where isFailing: totals.failedSyncs += 1
        case .stopped(let problem): problems.append("device \(number) couldn't sync: \(problem)")
        }
    }

    // MARK: - What the owner does

    /// - Parameter seconds: The most that pass before it. A day has about 15 of the usual ones.
    private func act(on number: Int, within seconds: Int = 3 * 3600) async throws {
        let device = devices[number]
        world.wait(TimeInterval(roll(seconds)))
        step += 1
        if roll(3) > 0 { screens[number] = try await device.agenda() }
        let screen = screens[number]
        let now = device.now
        let items = screen.today + screen.comingUp + screen.later
        guard let item = items.isEmpty ? nil : items[roll(items.count)] else { return try await add(on: number) }
        let before = try await plans(on: number)
        let byAtrium = try await act(on: number, item, screen: screen, at: now)
        try await notePlans(since: before, on: number, byAtrium: byAtrium)
    }

    /// Does one of the things that the owner can do on this screen.
    ///
    /// - Returns: The tasks that Atrium may have planned by itself meanwhile.
    private func act(on number: Int, _ item: PlanItem, screen: Agenda, at now: Now) async throws -> Set<UUID> {
        let device = devices[number]
        switch roll(30) {
        case 0..<6: try await add(on: number)
        case 6..<13:
            totals.ticks += 1
            let isDone = !item.isDone
            try await ask(number, item, ["doneAt"]) { $0.setDone(isDone, now: now) }
        case 13..<18:
            let when = [When.day(now.today + 1), .day(now.today), .later, .day(now.today + 2 + roll(5)), .skipped]
            let isDay = screen.source(of: item) != nil
            // Only a day of what repeats can be skipped, and it isn't put off without a day.
            let choice = isDay ? when[[0, 1, 3, 4][roll(4)]] : when[roll(4)]
            totals.moves += 1
            try await ask(number, item, []) { $0.plan(for: choice, now: now) }
        case 18..<20:
            let time = TimeOfDay(minutes: roll(96) * 15)
            try await ask(number, item, []) { $0.setTime(time, now: now) }
        case 20:
            let minutes = 15 * (1 + roll(8))
            try await ask(number, item, ["minutes"]) { $0.minutes = minutes }
        case 21: _ = try await device.write { try $0.makeGoal(item) }
        case 22: try await device.write { try $0.placeGoals() }
        case 23..<25:
            let choices = screen.evening.leftOver.compactMap { left -> (item: PlanItem, choice: LeftOver)? in
                let choice: LeftOver? =
                    screen.source(of: left) == nil
                    ? [.tomorrow, .later, .letGo, nil][roll(4)] : [.tomorrow, .skip, nil][roll(3)]
                return choice.map { (left, $0) }
            }
            totals.wrapUps += 1
            try await device.write { try $0.wrapUp(choices) }
        case 25: try await device.write { try $0.letGo([item]) }
        case 26:
            let rule = rule()
            // Often one that they made repeat on another device, which this one may not have heard of.
            let again = (screen.today + screen.comingUp + screen.later)
                .filter { started.contains($0.id) && screen.source(of: $0) == nil }
            let item = roll(2) == 0 ? again.randomElement(using: &random) ?? item : item
            guard screen.source(of: item) == nil else { return [] }
            try await noteRepeats(on: number) { try await device.write { try $0.startRepeating(item, rule) } }
            started.insert(item.id)
            // They change their mind now and then.
            guard roll(3) == 0, let repeated = try await device.agenda().repeats.first(where: { $0.title == item.name })
            else { return [] }
            try await noteRepeats(on: number) { try await device.write { try $0.stop(repeated) } }
            return Set(try await plans(on: number).keys).subtracting([item.id])
        case 27:
            guard let repeated = screen.repeats.randomElement(using: &random) else { return [] }
            let (rule, stops) = (rule(), roll(2) == 0)
            try await noteRepeats(on: number) {
                try await device.write { plans in
                    if stops {
                        try plans.stop(repeated)
                    } else {
                        try plans.change(repeated) { $0.change(rule: rule, now: now) }
                    }
                }
            }
            return Set(try await plans(on: number).keys)
        case 28:
            gone[number] = try await device.write { try $0.letGo() }
            guard let back = gone[number].randomElement(using: &random) else { return [] }
            try await noteRepeats(on: number) { try await device.write { try $0.putBack(back) } }
            try await checkInSight(back.id, on: number)
            // Something done on an earlier day is to do again.
            try await note(number, back.id, ["doneAt"])
        default:
            // The owner presses Erase on a list that can be old by now.
            if gone[number].isEmpty || roll(2) == 0 { gone[number] = try await device.write { try $0.letGo() } }
            if roll(3) == 0 { return [] }
            let listed = gone[number]
            for gone in listed {
                let days = try await device.device.texts(
                    "SELECT repeatID || ' ' || repeatDay FROM tasks WHERE id = '\(gone.id.lowercased)' AND repeatDay IS NOT NULL"
                )
                guard let parts = days.first?.split(separator: " ").map(String.init), let day = Day(parts[1]),
                    let id = UUID(uuidString: parts[0])
                else { continue }
                erasedDays[id] = max(erasedDays[id] ?? day, day)
            }
            try await device.write { try $0.erase(listed) }
            for gone in listed { chosen[gone.id] = nil }
            erased.formUnion(listed.map(\.id))
            for gone in listed { asked[gone.id] = asked[gone.id]?.mapValues { ($0.time, nil) } }
            totals.erased += listed.count
            gone[number] = []
        }
        return []
    }

    private func add(on number: Int) async throws {
        let title = "Task \(step)-\(number)"
        let end = [
            "", "", " at 3pm", " tomorrow", " on Monday at 9", " every day", " every day at 7am", " every Tuesday",
        ][roll(8)]
        try await noteRepeats(on: number) { typed[title] = try await devices[number].type(title + end).id }
    }

    /// Notes what the owner chose for what repeats. Starting something that this device never held chooses all of it. Otherwise
    /// it's what they changed, because choosing the same again is no edit.
    private func noteRepeats(on number: Int, _ work: () async throws -> Void) async throws {
        let before = try await repeats(on: devices[number].device)
        try await work()
        for (id, row) in try await repeats(on: devices[number].device) {
            for (column, now) in row where before[id].map({ $0[column]?.time != now.time }) ?? true {
                chosen[id, default: [:]][column] = (now.value, world.time, chosen[id]?[column]?.at ?? .distantPast)
            }
        }
    }

    /// What repeats on a device, with the time of the latest edit of each column. `deletedAt` tells whether it was stopped.
    private func repeats(on device: Device) async throws -> [UUID: [String: (time: String, value: String)]] {
        try await device.database.read { db in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT r.id, v.columnName, v.time, CASE v.columnName WHEN 'deletedAt' THEN r.deletedAt IS NOT NULL
                        WHEN 'rule' THEN r.rule WHEN 'time' THEN r.time ELSE r.minutes END
                    FROM repeats r JOIN versions v ON v.id = r.id
                    WHERE v.columnName IN ('deletedAt', 'rule', 'time', 'minutes')
                    """
            ).reduce(into: [:]) {
                $0[$1[0] as UUID, default: [:]][$1[1]] = ($1[2], ($1[3] as DatabaseValue).description)
            }
        }
    }

    private func rule() -> RepeatRule { [.daily, .weekdays, .weekly([.tuesday]), .monthly(31)][roll(4)] }

    /// Changes a task, and notes what the owner asked for in these columns.
    private func ask(
        _ number: Int, _ item: PlanItem, _ columns: [String], _ change: @Sendable (inout PlanItem) -> Void
    ) async throws {
        try await devices[number].write { try $0.change(item, change) }
        try await note(number, item.id, columns)
    }

    private func note(_ number: Int, _ id: UUID, _ columns: [String]) async throws {
        for column in columns {
            let found = try await devices[number].device.database.read { db in
                try Row.fetchOne(
                    db,
                    sql: """
                        SELECT v.time, t.\(column) FROM tasks t JOIN versions v ON v.id = t.id AND v.columnName = ?
                        WHERE t.id = ?
                        """, arguments: [column, id.lowercased]
                ).map { (time: $0[0] as String, value: ($0[1] as DatabaseValue).description) }
            }
            // An edit that changed nothing has no time of its own, so an older one stands.
            guard let found, found.time > asked[id]?[column]?.time ?? "0000000000001" else { continue }
            asked[id, default: [:]][column] = (found.time, found.value)
        }
    }

    /// What each task is planned for on a device, with the time of that edit.
    private func plans(on number: Int) async throws -> [UUID: (time: String, value: String)] {
        try await devices[number].device.database.read { db in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT t.id, v.time, t.plannedFor FROM tasks t JOIN versions v ON v.id = t.id AND v.columnName = 'plannedFor'
                    """
            ).reduce(into: [:]) { $0[$1[0] as UUID] = ($1[1], ($1[2] as DatabaseValue).description) }
        }
    }

    /// Notes what the owner planned. Atrium may replace that by itself only on a device that knew it. Then it's up to Atrium,
    /// which can do it on two devices, until they plan it again.
    private func notePlans(
        since before: [UUID: (time: String, value: String)], on number: Int, byAtrium: Set<UUID>
    ) async throws {
        for (id, plan) in try await plans(on: number)
        where plan.time != before[id]?.time && plan.time > "0000000000001" {
            let latest = asked[id]?["plannedFor"]?.time
            if byAtrium.contains(id) {
                if latest == before[id]?.time { asked[id, default: [:]]["plannedFor"] = (plan.time, nil) }
            } else {
                try await checkInSight(id, on: number)
                if plan.time > latest ?? "" { asked[id, default: [:]]["plannedFor"] = (plan.time, plan.value) }
            }
        }
    }

    // MARK: - What must be true

    /// What the owner just planned for today is there, or comes once they've done that day's own.
    private func checkInSight(_ id: UUID, on number: Int) async throws {
        let (agenda, now) = (try await devices[number].agenda(), devices[number].now)
        guard let hidden = agenda.missed.first(where: { $0.id == id }), now.day(of: hidden.when) == now.today else {
            return
        }
        let waits = agenda.today.contains { !$0.isDone && $0.repeatID == hidden.repeatID }
        if waits, hidden.repeatDay == nil { return }
        problems.append("\(moment): device \(number) hides \(hidden.name), which the owner just planned for today")
    }

    /// What the owner must never see on any screen, whatever happened.
    private func look(at number: Int) async throws {
        let agenda = try await devices[number].agenda()
        let shown = agenda.today + agenda.comingUp + agenda.later + agenda.missed
        if Set(shown.map(\.id)).count != shown.count {
            problems.append("\(moment): device \(number) shows a task twice")
        }
        for item in shown where item.name.isEmpty { problems.append("\(moment): \(item.id.lowercased) has no title") }
        // They typed each title once. So it's to do once at most today, whatever it's a day of, and repeats once at most.
        let open = agenda.today.filter { !$0.isDone }
        // A task that they erased comes back if another device had done something with it. That one may never have heard that it
        // had started to repeat.
        let typedOnce = open.filter { $0.repeatID != nil || !erased.contains($0.id) }
        for (title, twins) in Dictionary(grouping: typedOnce, by: \.name) where twins.count > 1 {
            let rows = twins.map {
                "\($0.id.lowercased) of \($0.repeatID?.lowercased ?? "-") \($0.repeatDay?.text ?? "-")"
            }
            problems.append("\(moment): \(title) shows on device \(number) as \(rows)")
        }
        for (title, twins) in Dictionary(grouping: agenda.repeats, by: \.title) where twins.count > 1 {
            problems.append("\(moment): \(title) repeats as \(twins.map(\.id.lowercased)) on device \(number)")
        }
        // A day that they did isn't to do in another row, today or later.
        let ticked = try await Set(
            devices[number].device.texts(
                "SELECT repeatID || ' ' || repeatDay FROM tasks WHERE doneAt IS NOT NULL AND repeatDay IS NOT NULL"))
        for item in open + agenda.comingUp + agenda.later {
            guard let id = item.repeatID, let day = item.repeatDay, ticked.contains("\(id.lowercased) \(day.text)")
            else {
                continue
            }
            problems.append("\(moment): device \(number) shows \(item.name) of \(day.text), which was ticked")
        }
        // Whatever isn't done is on a list.
        let toDo = try await devices[number].device.texts(
            "SELECT id FROM visibleTasks WHERE doneAt IS NULL AND plannedFor IS NOT 'skipped'")
        let missing = Set(toDo).subtracting(shown.map(\.id.lowercased))
        if !missing.isEmpty { problems.append("\(moment): device \(number) hides \(missing)") }
        try await lookAtHidden(agenda, on: number)
    }

    /// An open day is only hidden because one that's planned for the same day or later shows, because there was one after both
    /// its own day and the one it's planned for, or because the owner saw to it in another row.
    private func lookAtHidden(_ agenda: Agenda, on number: Int) async throws {
        let settled = try await Set(
            devices[number].device.texts(
                """
                SELECT repeatID || ' ' || repeatDay FROM tasks WHERE repeatDay IS NOT NULL
                AND (doneAt IS NOT NULL OR deletedAt IS NOT NULL OR plannedFor = 'skipped')
                """))
        let days = try await devices[number].device.texts(
            """
            SELECT repeatID || ' ' || MAX(repeatDay) FROM tasks
            WHERE repeatDay <= '\((devices[number].now.today + 1).text)' GROUP BY repeatID
            """
        ).map { $0.split(separator: " ").map(String.init) }
        let latest = Dictionary(uniqueKeysWithValues: days.map { ($0[0], $0[1]) })
        let now = devices[number].now
        for item in agenda.missed {
            guard let id = item.repeatID else {
                problems.append("\(moment): device \(number) hides \(item.name), which doesn't repeat")
                continue
            }
            let planned = now.day(of: item.when) ?? now.today
            let shows = agenda.today.first { !$0.isDone && $0.repeatID == id }
            if let shows, now.day(of: shows.when) ?? now.today >= planned { continue }
            if let day = item.repeatDay {
                let latest = latest[id.lowercased] ?? ""
                if settled.contains("\(id.lowercased) \(day.text)") || (latest > day.text && latest >= planned.text) {
                    continue
                }
                if let erased = erasedDays[id], erased >= max(day, planned) { continue }
            } else if let repeated = agenda.repeats.first(where: { $0.id == id }), let due = repeated.lastDue(now),
                let reached = now.day(of: repeated.when(on: due)), planned < reached
            {
                // The owner brought it back, and the next one came since.
                continue
            }
            problems.append(
                """
                \(moment): device \(number) hides \(item.name) of \(item.repeatDay?.text ?? "-"), planned for \(item.when), \
                and shows \(shows.map { "\($0.repeatDay?.text ?? "-") \($0.when)" } ?? "none") for no reason
                """)
        }
    }

    private func atTheEnd() async throws {
        let first = devices[0].device
        let contents = try await first.contents()
        for (number, device) in devices.enumerated() {
            if try await device.device.contents() != contents {
                problems.append("device \(number) holds something else")
            }
            if try await device.device.waiting() != 0 { problems.append("something waits on device \(number)") }
            if try await device.device.refused() != 0 { problems.append("device \(number) refused a change") }
            try await look(at: number)
        }

        // Nothing typed is lost, and nothing is offered as lost.
        let titles = try await Set(first.texts("SELECT title FROM tasks UNION SELECT title FROM repeats"))
        let gone = try await Set(first.texts("SELECT id FROM erasedRows"))
        for (title, id) in typed where !titles.contains(title) && !(erased.contains(id) && gone.contains(id.lowercased))
        {
            problems.append("\(title) is lost")
        }
        // What repeats is as they last chose, unless they chose twice at about the same time on clocks that differ.
        for (id, row) in try await repeats(on: first) {
            for (column, shown) in row {
                guard let last = chosen[id]?[column], last.at.timeIntervalSince(last.before) > 10 * minute,
                    last.value != shown.value
                else { continue }
                problems.append("\(id.lowercased) has \(column) \(shown.value), and the owner chose \(last.value)")
            }
        }
        let lost = try await devices[0].lostTexts()
        if !lost.isEmpty {
            problems.append("these were replaced: \(lost.map { "\($0.text) of \($0.item.id.lowercased)" })")
        }

        // The latest thing the owner asked for counts. So a tick is only undone by someone who saw it, and Atrium never undoes a
        // plan that it hadn't heard of.
        let tasks = try await first.database.read { db in
            try Row.fetchAll(db, sql: "SELECT id, doneAt, minutes, plannedFor FROM tasks").map { row in
                (
                    id: row["id"] as UUID,
                    values: ["doneAt", "minutes", "plannedFor"].map { ($0, (row[$0] as DatabaseValue).description) }
                )
            }
        }
        for task in tasks {
            for (column, shown) in task.values {
                guard let wanted = asked[task.id]?[column]?.value, wanted != shown else { continue }
                problems.append("\(task.id.lowercased) has \(column) \(shown), and the owner asked for \(wanted)")
            }
        }
        totals.tasks = tasks.count
        totals.typed = typed.count
    }

    private func roll(_ count: Int) -> Int { Int.random(in: 0..<count, using: &random) }
}

/// How much happened, which shows that the histories put the promises to the test.
struct PlannerTotals {
    var tasks = 0, typed = 0, ticks = 0, moves = 0, wrapUps = 0, erased = 0, failedSyncs = 0

    static func += (sum: inout PlannerTotals, more: PlannerTotals) {
        for number in [
            \PlannerTotals.tasks, \.typed, \.ticks, \.moves, \.wrapUps, \.erased, \.failedSyncs,
        ] as [WritableKeyPath<PlannerTotals, Int>] {
            sum[keyPath: number] += more[keyPath: number]
        }
    }
}

@Suite("Random histories of planning", .needsService, .usesService)
struct PlannerHistoryTests {
    static let seeds = Set(HistoryTests.plans.map(\.seed)).sorted()
    static let sum = Mutex((histories: 0, totals: PlannerTotals()))

    @Test("The owner sees the same plan everywhere, and nothing they typed or ticked is lost", arguments: seeds)
    func promises(seed: Int) async throws {
        let history = try PlannerHistory(seed: seed)
        let problems = try await history.run()
        #expect(problems == [], "ATRIUM_SYNC_SEEDS=\(seed) runs it again")
        let totals = await history.totals
        Self.sum.withLock {
            $0.histories += 1
            $0.totals += totals
            guard $0.histories == Self.seeds.count else { return }
            let sum = $0.totals
            print(
                """
                \($0.histories) histories of planning: \(sum.typed) tasks typed, \(sum.ticks) ticked or unticked, \
                \(sum.moves) moved, \(sum.wrapUps) evenings wrapped up, \(sum.erased) erased, \(sum.failedSyncs) syncs cut \
                short, \(sum.tasks) tasks at the end.
                """)
        }
    }
}
