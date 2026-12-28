import Testing

@testable import Sync

@Suite("When Atrium syncs next")
struct SyncScheduleTests {
    static let start = ContinuousClock.now
    var schedule = SyncSchedule()

    init() {
        schedule.hasKey = true
    }

    /// A moment, in seconds from the start.
    func at(_ seconds: Double) -> ContinuousClock.Instant {
        // In whole milliseconds, because a tenth of a second isn't exact.
        Self.start + .milliseconds(Int((seconds * 1000).rounded()))
    }

    @Test("Nothing syncs until someone asks, and nothing at all without a key")
    mutating func nothingToDo() {
        #expect(schedule.next == nil)
        schedule.ask(at: at(0))
        #expect(schedule.next == at(0))
        schedule.hasKey = false
        #expect(schedule.next == nil)
    }

    @Test("A check follows 5 seconds after the last sync in front, 30 behind another app, and never when away")
    mutating func checks() {
        schedule.enter(.front, at: at(0))
        #expect(schedule.next == at(0))
        schedule.begin()
        schedule.end(at: at(2), failed: false)
        #expect(schedule.next == at(7))
        schedule.enter(.behind, at: at(3))
        #expect(schedule.next == at(32))
        schedule.enter(.away, at: at(4))
        #expect(schedule.next == nil)
        // Its window shows again, but another app is still in front.
        schedule.enter(.behind, at: at(5))
        #expect(schedule.next == at(32))
        schedule.enter(.front, at: at(6))
        #expect(schedule.next == at(6))
    }

    @Test("An edit goes a second after the last one, and typing on postpones it to 5 seconds at most")
    mutating func edits() {
        schedule.enter(.front, at: at(0))
        schedule.begin()
        schedule.end(at: at(0), failed: false)
        schedule.enter(.behind, at: at(0))
        for (typedAt, expected) in [(10.0, 11.0), (10.8, 11.8), (11.6, 12.6), (12.4, 13.4), (13.9, 14.9), (14.8, 15)] {
            schedule.noteEdit(at: at(typedAt))
            #expect(schedule.next == at(expected))
        }
        // What's typed during that sync counts from its own first edit.
        schedule.begin()
        schedule.noteEdit(at: at(15.1))
        schedule.end(at: at(15.5), failed: false)
        #expect(schedule.next == at(16.1))
        // The sync took it along after all.
        schedule.noteNothingUnsent()
        #expect(schedule.next == at(45.5))
    }

    @Test("An edit syncs from the background too, such as one from the Mac's menu bar")
    mutating func editWhileAway() {
        schedule.noteEdit(at: at(0))
        #expect(schedule.next == at(1))
    }

    @Test(
        "After each failure it waits longer, up to a minute, until something new happens",
        arguments: [(SyncModel.Presence.front, [10, 20, 40, 60, 60]), (.behind, [60, 60, 60, 60, 60])])
    func failures(presence: SyncModel.Presence, waits: [Double]) {
        var schedule = schedule
        schedule.enter(.front, at: at(0))
        schedule.enter(presence, at: at(0))
        for wait in waits + Array(repeating: 60, count: 40) {
            schedule.begin()
            schedule.end(at: at(100), failed: true)
            #expect(schedule.next == at(100 + wait))
        }
        var edited = schedule
        edited.noteEdit(at: at(101))
        #expect(edited.next == at(102))
        var asked = schedule
        asked.ask(at: at(101))
        #expect(asked.next == at(101))
        schedule.enter(.front, at: at(101))
        #expect(schedule.next == at(101))
        for var fresh in [edited, asked, schedule] {
            fresh.enter(presence, at: at(101))
            fresh.begin()
            fresh.end(at: at(200), failed: true)
            #expect(fresh.next == at(200 + waits[0]), "It starts afresh")
        }
    }

    @Test("Whoever asks during a sync gets one after it")
    mutating func askedMeanwhile() {
        schedule.ask(at: at(0))
        schedule.begin()
        #expect(!schedule.isAsked)
        schedule.ask(at: at(1))
        schedule.end(at: at(2), failed: false)
        #expect(schedule.isAsked)
        #expect(schedule.next == at(1))
    }
}
