import Foundation
import Testing

@testable import Persistence
@testable import Sync

// Every case that needs the service uses it as it is. The devices are real ones too (`Device`), so a test reads as what the
// owner does and what they find afterwards.

@Suite("Erasing never destroys what its author hadn't seen", .needsService, .usesService)
struct EraseCases {
    let world = World()

    @Test("What moved into a list survives the list's erase")
    func movedIn() async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let (errands, bank) = (try await mac.add("lists", ["title": "A"]), try await mac.add("lists", ["title": "B"]))
        let task = try await mac.add("tasks", ["title": "call the bank", "listID": bank.id.lowercased])
        try await settle(mac, pad)

        world.wait(hour)
        try await pad.type(errands.id.lowercased, in: "listID", of: task)
        try await pad.add("tasks", ["title": "an hour of writing", "listID": errands.id.lowercased])
        world.wait(hour)
        try await mac.erase(errands)
        try await settle(mac, pad)

        for device in [mac, pad] {
            let tasks = try await device.texts(#"SELECT title FROM tasks WHERE "listID" IS NULL ORDER BY title"#)
            #expect(tasks == ["an hour of writing", "call the bank"])
            #expect(try await device.texts("SELECT title FROM lists") == ["B"])
        }
    }

    @Test("What moved out of a list survives the list's erase", arguments: [false, true])
    func movedOut(sentFirst: Bool) async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let (old, new) = (try await mac.add("lists", ["title": "A"]), try await mac.add("lists", ["title": "B"]))
        let task = try await mac.add("tasks", ["title": "renew passport", "listID": old.id.lowercased])
        try await mac.add("steps", ["title": "find the form", "taskID": task.id.lowercased])
        try await settle(mac, pad)

        world.wait(hour)
        try await pad.type(new.id.lowercased, in: "listID", of: task)
        if sentFirst { await pad.sync() }
        world.wait(hour)
        try await mac.erase(old)
        try await settle(mac, pad)

        for device in [mac, pad] {
            let tasks = try await device.texts(
                "SELECT lists.title || '/' || tasks.title FROM tasks JOIN lists ON lists.id = listID")
            #expect(tasks == ["B/renew passport"])
        }
    }

    @Test("What was put back on another device survives, whole", arguments: [false, true])
    func putBackElsewhere(sentFirst: Bool) async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let note = try await mac.add("notes", ["title": "Trip", "body": "old", "color": "green"])
        try await mac.moveToTrash(note)
        try await settle(mac, pad)

        world.wait(day)
        try await pad.putBack(note)
        try await pad.type("a week of writing", in: "body", of: note)
        if sentFirst { await pad.sync() }
        world.wait(day)
        try await mac.erase(note)
        try await settle(mac, pad)

        let new = try world.device()
        try await settle(new)
        for device in [mac, pad, new] {
            let notes = try await device.texts(#"SELECT title || '/' || body || '/' || color FROM "visibleNotes""#)
            #expect(notes == ["Trip/a week of writing/green"])
        }
    }

    @Test(
        "A list that was put back on another device survives an erase that hadn't heard, with all that's in it",
        arguments: [false, true])
    func listPutBackElsewhere(sentFirst: Bool) async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let list = try await mac.add("lists", ["title": "Moving house"])
        let lease = try await mac.add("tasks", ["title": "cancel the lease", "listID": list.id.lowercased])
        try await mac.add("steps", ["title": "find the contract", "taskID": lease.id.lowercased])
        try await mac.add("tasks", ["title": "book the van", "listID": list.id.lowercased])
        try await mac.moveToTrash(list)
        try await settle(mac, pad)

        world.wait(day)
        try await pad.putBack(list)
        if sentFirst { await pad.sync() }
        world.wait(day)
        try await mac.erase(list)
        try await settle(mac, pad)
        for device in [mac, pad] {
            #expect(try await device.texts(#"SELECT "title" FROM "visibleLists""#) == ["Moving house"])
            #expect(
                try await device.texts(#"SELECT "title" FROM "visibleTasks" ORDER BY "title""#)
                    == ["book the van", "cancel the lease"])
            #expect(try await device.texts(#"SELECT "title" FROM "visibleSteps""#) == ["find the contract"])
            #expect(try await device.waiting() == 0)
        }
    }

    @Test("What was added elsewhere to a list in the trash survives the list's erase, unless the trash listed it")
    func addedToATrashedList() async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let list = try await mac.add("lists", ["title": "Old list"])
        try await settle(mac, pad)

        try await mac.moveToTrash(list)
        // The trash is open on the Mac, and lists nothing inside. The iPad hasn't heard that the list is there.
        let listed = try await mac.database.read { [mirror = mac.mirror] in
            try [list] + mirror.hidden(with: [list], in: $0)
        }
        #expect(listed == [list])
        try await pad.add("tasks", ["title": "an hour of writing", "listID": list.id.lowercased])
        try await settle(mac, pad)
        #expect(try await mac.texts(#"SELECT "title" FROM "visibleTasks""#) == [])

        try await mac.write { [mirror = mac.mirror] in _ = try mirror.erase(listed, in: $0) }
        try await settle(mac, pad)
        for device in [mac, pad] {
            #expect(try await device.count("lists") == 0)
            #expect(try await device.texts(#"SELECT "title" FROM "visibleTasks""#) == ["an hour of writing"])
        }
    }

    @Test("An edit that reaches the service just before the erase survives")
    func editJustBefore() async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let note = try await mac.add("notes", ["title": "n"])
        try await settle(mac, pad)

        try await pad.type("written meanwhile", in: "body", of: note)
        try await mac.erase(note)
        // By now, the Mac has read everything there was.
        mac.beforeNext(.erases) { await pad.sync() }
        try await settle(mac, pad)
        for device in [mac, pad] {
            #expect(try await device.texts("SELECT title || '/' || body FROM notes") == ["n/written meanwhile"])
        }
    }

    @Test("An erase that the service refused doesn't wait for ever")
    func refusedErase() async throws {
        let (mac, pad) = (try world.device(), try world.device(skew: 2 * minute))
        let note = try await mac.add("notes", ["title": "start"])
        try await settle(mac, pad)
        try await pad.type("from the iPad", in: "title", of: note)
        await pad.sync()

        // While the Mac reads, the owner types an earlier title there, so it doesn't take the iPad's. The connection drops
        // before it can send that, and the owner erases the note.
        mac.beforeNext(.page) {
            try await mac.type("from the Mac", in: "title", of: note)
            mac.onRequest { _, _ in throw SyncProblem.cantConnect }
        }
        #expect(await mac.sync() == .stopped(.cantConnect))
        mac.onRequest(nil)
        try await mac.erase(note)
        try await settle(mac, pad)
        for device in [mac, pad] {
            #expect(try await device.texts("SELECT title FROM notes") == ["from the iPad"])
            #expect(try await device.waiting() == 0)
        }
        #expect(try await mac.contents() == pad.contents())
    }

    @Test("A note that comes back has the newest value of each field, from whichever device has it")
    func newerValueComesBack() async throws {
        let (mac, pad, phone) = (try world.device(), try world.device(), try world.device())
        let note = try await mac.add("notes", ["title": "start", "color": "green"])
        try await settle(mac, pad, phone)

        try await pad.type("from the iPad", in: "title", of: note)  // It's offline.
        world.wait(minute)
        try await mac.type("red", in: "color", of: note)
        await mac.sync()
        await phone.sync()
        try await mac.erase(note)
        await mac.sync()
        // The iPad brings the note back, and knows only the old color. The iPhone still has the new one.
        try await settle(pad, mac, phone)
        for device in [mac, pad, phone] {
            #expect(try await device.texts("SELECT title || '/' || color FROM notes") == ["from the iPad/red"])
        }
    }

    @Test("A text that the erase's author replaced without seeing it is kept")
    func replacedUnseen() async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let note = try await mac.add("notes", ["title": "start"])
        try await settle(mac, pad)
        try await pad.type("from the iPad", in: "title", of: note)
        await pad.sync()

        world.wait(minute)
        // The Mac hasn't heard of that.
        try await mac.type("from the Mac", in: "title", of: note)
        try await mac.erase(note)
        try await settle(mac, pad)
        let shown = try await mac.texts("SELECT title FROM notes")
        #expect(try await pad.texts("SELECT title FROM notes") == shown)
        #expect(try await (shown + world.kept()).contains("from the iPad"))
    }

    @Test("A lost reply doesn't undo another device's erase")
    func lostReply() async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let note = try await mac.add("notes", ["title": "start"])
        try await settle(mac, pad)

        // The service takes the Mac's edit, and the Mac never hears so.
        try await mac.type("from the Mac", in: "title", of: note)
        mac.afterNext(.edits) { throw SyncProblem.cantConnect }
        #expect(await mac.sync() == .stopped(.cantConnect))
        // On the iPad, the owner reads it and erases the note.
        await pad.sync()
        #expect(try await pad.texts("SELECT title FROM notes") == ["from the Mac"])
        try await pad.erase(note)
        try await settle(pad, mac)
        for device in [mac, pad] {
            #expect(try await device.count("notes") == 0)
            #expect(try await device.waiting() == 0)
        }
    }

    @Test("A note that was brought back and erased again stays erased, even where nobody heard it was back")
    func lostReplyToBringingBack() async throws {
        let (mac, phone, pad) = (try world.device(), try world.device(), try world.device())
        let note = try await mac.add("notes", ["title": "start", "body": "old body"])
        try await settle(mac, phone, pad)
        world.wait(minute)
        try await pad.type("from the iPad", in: "title", of: note)  // It's offline.
        world.wait(minute)
        try await mac.type("new body", in: "body", of: note)
        await mac.sync()
        await phone.sync()
        try await phone.erase(note)
        await phone.sync()

        // The iPad brings the note back with the old body, and the reply gets lost.
        world.wait(minute)
        pad.afterNext(.edits) { pad.afterNext(.edits) { throw SyncProblem.cantConnect } }
        #expect(await pad.sync() == .stopped(.cantConnect))
        // The Mac has the newer body, so it shows all there is, and the owner erases it there.
        try await settle(mac)
        #expect(try await mac.texts("SELECT title || '/' || body FROM notes") == ["from the iPad/new body"])
        world.wait(minute)
        try await mac.erase(note)
        try await settle(mac, pad, phone)
        for device in [mac, pad, phone] {
            #expect(try await device.count("notes") == 0)
            #expect(try await device.waiting() == 0)
        }
    }

    @Test("An unsent edit that lost to one the eraser saw is kept, and its note is gone", arguments: [false, true])
    func onlyLaterSeen(sentFirst: Bool) async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let note = try await mac.add("notes", ["title": "start"])
        try await settle(mac, pad)
        try await mac.type("from the Mac, offline", in: "title", of: note)
        world.wait(minute)
        try await pad.type("from the iPad, later", in: "title", of: note)
        try await pad.erase(note)
        if sentFirst { await mac.sync() }
        await pad.sync()
        try await settle(mac, pad)
        for device in [mac, pad] {
            #expect(try await device.count("notes") == 0)
            #expect(try await device.waiting() == 0)
        }
        #expect(try await world.kept().contains("from the Mac, offline"))
    }

    @Test("What was typed during a sync, and lost to an edit that the eraser saw, is sent before the note goes")
    func lostWhileSyncing() async throws {
        let (mac, pad) = (try world.device(), try world.device(skew: 2 * minute))
        let note = try await mac.add("notes", ["title": "start"])
        try await settle(mac, pad)
        try await pad.type("from the iPad", in: "title", of: note)
        try await pad.erase(note)
        await pad.sync()
        // The Mac's clock is behind the iPad's. The connection drops before it can send this.
        mac.beforeNext(.page) {
            try await mac.type("from the Mac", in: "title", of: note)
            mac.onRequest { request, send in
                guard request.kind == .page else { throw SyncProblem.cantConnect }
                return try await send()
            }
        }
        #expect(await mac.sync() == .stopped(.cantConnect))
        #expect(try await mac.texts("SELECT title FROM notes") == ["from the Mac"])
        mac.onRequest(nil)
        try await settle(mac, pad)
        for device in [mac, pad] { #expect(try await device.count("notes") == 0) }
        #expect(try await world.kept().contains("from the Mac"))
    }

    @Test(
        "A note erased on two devices stays erased, though each had seen something that the other hadn't",
        arguments: [false, true])
    func erasedTwice(atTheSameTime: Bool) async throws {
        let (mac, pad, phone) = (try world.device(), try world.device(), try world.device())
        let laptop = try world.device()
        let note = try await mac.add("notes", ["title": "start"])
        try await settle(mac, pad, phone, laptop)
        try await mac.type("new title", in: "title", of: note)
        await mac.sync()
        await phone.sync()
        await laptop.sync()
        try await mac.erase(note)
        await mac.sync()
        world.wait(minute)
        // The iPad still has the old title. It brings the note back, and then the owner erases it there.
        try await pad.type("from the iPad", in: "body", of: note)
        let eraseOnPad = { @Sendable in
            await pad.sync()
            try await pad.erase(note)
            await pad.sync()
        }
        // The iPhone never saw the iPad's text, and the iPad never saw the new title.
        try await phone.erase(note)
        if atTheSameTime { phone.beforeNext(.erases, eraseOnPad) } else { try await eraseOnPad() }
        await phone.sync()
        // Together, they had seen everything that the laptop still has.
        try await settle(laptop, mac, pad, phone)
        for device in [laptop, mac, pad, phone] {
            #expect(try await device.count("notes") == 0)
            #expect(try await device.waiting() == 0)
        }
    }

    @Test("A note that came back shows even where it was erased with everything it holds now")
    func nothingNewCameBack() async throws {
        let (mac, pad, phone) = (try world.device(), try world.device(), try world.device())
        let note = try await mac.add("notes", ["title": "start", "body": "old body"])
        try await settle(mac, pad, phone)
        world.wait(minute)
        try await mac.type("new body", in: "body", of: note)
        await mac.sync()
        await pad.sync()
        // The owner erases it on the Mac, which then stays offline.
        try await mac.erase(note)
        await mac.sync()
        world.wait(minute)
        // The iPhone never had the new body. It brings the note back for a title, and then the owner erases it there.
        try await phone.type("from the iPhone", in: "title", of: note)
        await phone.sync()
        try await phone.erase(note)
        await phone.sync()
        // The iPad has the body that the iPhone never showed, so the note comes back once more, as the Mac knew it.
        await pad.sync()
        try await settle(mac, phone, pad)
        for device in [mac, phone, pad] {
            #expect(try await device.texts("SELECT title || '/' || body FROM notes") == ["start/new body"])
            #expect(try await device.waiting() == 0)
        }
    }

    @Test("What was erased stays erased, and its kept text goes after 30 days")
    func staysErased() async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let note = try await mac.add("notes", ["title": "n", "body": "start"])
        try await settle(mac, pad)
        try await mac.type("Mac", in: "body", of: note)
        world.wait(minute)
        try await pad.type("iPad", in: "body", of: note)
        try await settle(mac, pad)
        #expect(try await world.kept() == ["Mac"])

        try await mac.erase(note)
        try await pad.erase(note)
        try await settle(mac, pad)
        for device in [mac, pad] {
            #expect(try await device.count("notes") == 0)
            #expect(try await device.waiting() == 0)
        }
        world.wait(29 * day)
        try await world.service.runDailyJob(at: world.time)
        #expect(try await world.kept() == ["Mac"])
        world.wait(2 * day)
        try await world.service.runDailyJob(at: world.time)
        #expect(try await world.kept() == [])
    }

    @Test("An erased item can be made again with the same ID, as an import does")
    func sameID() async throws {
        let (mac, pad) = (try world.device(), try world.device())
        let note = try await mac.add("notes", ["title": "first"])
        try await settle(mac, pad)
        try await mac.erase(note)
        try await settle(mac, pad)
        #expect(try await pad.count("notes") == 0)

        try await mac.add("notes", ["title": "imported again"], id: note.id)
        try await settle(mac, pad)
        for device in [mac, pad] { #expect(try await device.texts("SELECT title FROM notes") == ["imported again"]) }
    }
}
