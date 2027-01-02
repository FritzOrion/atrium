#!/usr/bin/env python3
"""Takes one safeguard of the sync engine or the sync service out at a time, and checks that the tests notice.

    make test-sync-breaks               all of them, in about two and a half hours
    make test-sync-breaks BREAKS="3 7"  only these

A safeguard of the service is checked with the service's own tests too. Those of its login and of the locked copies it holds, at
the end of the list, need only them, which takes seconds. Those of planning the day need only the tests that reach its code.

It works in three copies at once, in the system's temporary folder, so the repo never holds a broken line. They stay there,
about 2 GB each with their builds, so that the next run starts sooner. Delete them when you're done.

It fails if a safeguard can go without a test failing, or if what it looks for isn't in the source any more. Then find the
safeguard's new place, or take it off the list if the design no longer needs it.
"""

import fcntl
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from queue import Queue

REPO = Path(__file__).resolve().parent.parent
COPIES = [Path(tempfile.gettempdir()) / f"atrium-sync-breaks-{number}" for number in (1, 2, 3)]
PACKAGE = "Packages/AtriumKit"
SENDING = f"{PACKAGE}/Sources/Persistence/Sending.swift"
RECEIVING = f"{PACKAGE}/Sources/Persistence/Receiving.swift"
STATE = f"{PACKAGE}/Sources/Persistence/SyncState.swift"
ITEM = f"{PACKAGE}/Sources/Persistence/ServiceItem.swift"
LOG = f"{PACKAGE}/Sources/Persistence/ChangeLog.swift"
TRIGGERS = f"{PACKAGE}/Sources/Persistence/MirroredTable+SQL.swift"
BACKUP = f"{PACKAGE}/Sources/Persistence/Backup.swift"
BACKUP_FORMAT = f"{PACKAGE}/Sources/Sealing/BackupFormat.swift"
TRASH = f"{PACKAGE}/Sources/Persistence/Trash.swift"
CONVERSATION = f"{PACKAGE}/Sources/Sync/Conversation.swift"
MESSAGES = f"{PACKAGE}/Sources/Sync/Messages.swift"
CONNECTION = f"{PACKAGE}/Sources/Sync/ServiceConnection.swift"
SIGNING = f"{PACKAGE}/Sources/Sync/SyncService.swift"
ACCESS = f"{PACKAGE}/Sources/Sync/DeviceAccess.swift"
DEVICE_LOGIN = f"{PACKAGE}/Sources/Persistence/DeviceLogin.swift"
DEVICE_KEY = f"{PACKAGE}/Sources/Persistence/DeviceKey.swift"
MODEL = f"{PACKAGE}/Sources/Sync/SyncModel.swift"
SIGN_IN = f"{PACKAGE}/Sources/Sync/SignInModel.swift"
SCHEDULE = f"{PACKAGE}/Sources/Sync/SyncSchedule.swift"
SYNCHRONIZER = f"{PACKAGE}/Sources/Sync/Synchronizer.swift"
KEPT = f"{PACKAGE}/Sources/Sync/KeptTexts.swift"
WORKED_OUT = f"{PACKAGE}/Sources/Persistence/WorkedOutRows.swift"
PLANNER = f"{PACKAGE}/Sources/Features/Planner/PlannerStore.swift"
PLANNER_TABLES = f"{PACKAGE}/Sources/Features/Planner/PlannerTables.swift"
AGENDA = f"{PACKAGE}/Sources/Planning/Agenda.swift"
READING = f"{PACKAGE}/Sources/Planning/Reading.swift"
KEY_COPIES = f"{PACKAGE}/Sources/Persistence/KeyCopies.swift"
KEY_BACKUP = f"{PACKAGE}/Sources/Persistence/KeyBackup.swift"
KEY_MANAGER = f"{PACKAGE}/Sources/Persistence/KeyManager.swift"
KEY_LOOK = f"{PACKAGE}/Sources/Sync/KeyCopyConversation.swift"
ENCRYPTION = f"{PACKAGE}/Sources/Encryption/EncryptionModel.swift"
ENCRYPTION_ERROR = f"{PACKAGE}/Sources/Encryption/EncryptionError.swift"
APP = f"{PACKAGE}/Sources/Shell/AppModel.swift"
SETUP_SCREENS = f"{PACKAGE}/Sources/Shell/SetupScreens.swift"
SERVICE = "server/sync/src/sync.ts"
DAILY = "server/sync/src/kept.ts"
LOGIN = "server/sync/src/login.ts"
PASSKEY = "server/sync/src/passkey.ts"
KEY_COPY = "server/sync/src/keyCopy.ts"
REQUESTS = "server/sync/src/request.ts"
ROUTES = "server/sync/src/service.ts"
STAND_IN = "server/sync/test/stand-in.ts"
WRANGLER = "server/sync/wrangler.toml"
DEPLOY = "server/sync/tools/deploy.ts"
STRANGER = "server/sync/tools/stranger.ts"
SETUP_CODE = "server/sync/tools/setup-code.ts"
# What only the service's own tests cover.
OF_THE_LOGIN = {LOGIN, PASSKEY, KEY_COPY, REQUESTS, ROUTES, STAND_IN, WRANGLER, DEPLOY, STRANGER, SETUP_CODE}
# Only the planner uses these, so only its tests can notice.
OF_PLANNING = {PLANNER, PLANNER_TABLES, AGENDA, READING, WORKED_OUT}

DEVICE_IGNORES_UNSEEN = (RECEIVING, "guard edits.allSatisfy({", "guard true || edits.allSatisfy({")
HEALS_NOTHING = (RECEIVING, "for edit in edits where edit.state == .sent &&", "for edit in edits where false && edit.state == .sent &&")

# What goes, then each place to change: the file, what's there once, and what takes its place.
BREAKS = [
    # Edits and erases
    ("neither the service nor the device protects unseen edits from an erase",
     (SERVICE, "const ALL_SEEN = `NOT EXISTS", "const ALL_SEEN = `1 OR NOT EXISTS"), DEVICE_IGNORES_UNSEEN),
    ("the device doesn't bring back what an erase missed", DEVICE_IGNORES_UNSEEN),
    ("the service takes edits to an erased item from a device that hadn't heard",
     (SERVICE, "const ITEM_IS_OPEN = `(", "const ITEM_IS_OPEN = `(1 OR ")),
    ("the service keeps no text that lost a conflict", (SERVICE, "WHERE e.time < f.time UNION", "WHERE 0 UNION")),
    ("the service keeps no text that was replaced unseen", (SERVICE, "WHERE e.time > f.time AND e.base <> f.time", "WHERE 0")),
    ("nobody hears of a text that was kept when its edit came late",
     (SERVICE, "THEN f.time IS NOT e.time", "THEN f.time IS NULL OR e.time > f.time")),
    ("nobody hears of a text that was kept when its edit came after the erase",
     (SERVICE, "ELSE EXISTS (SELECT 1 FROM kept k", "ELSE 0 AND EXISTS (SELECT 1 FROM kept k")),
    ("the service drops values the eraser never had", (SERVICE, "WHERE f.time IS NOT (", "WHERE 0 AND f.time IS NOT (")),
    ("every unsent edit undoes an erase, as in the prototype",
     (RECEIVING, "guard edits.allSatisfy({ saw(", "guard edits.allSatisfy({ $0.state != .unsent && saw(")),
    ("an edit that lost before the erase brings its item back",
     (RECEIVING, "? .allSeen : .someNotKept", "? .allSeen : .someUnseen"),
     (RECEIVING, "!erase.hadSeen(item.fields) { continue }", "!erase.hadSeen(item.fields) || true { continue }")),
    ("an edit that lost before the erase goes before the service has it",
     (RECEIVING, "? .allSeen : .someNotKept", "? .allSeen : .allSeen")),
    ("an edit that lost before the erase waits for ever, and its item with it",
     (RECEIVING, "!erase.hadSeen(item.fields) { continue }", "!erase.hadSeen(item.fields) || true { continue }")),
    ("the service keeps no edit that lost before the erase",
     (SERVICE, "WHERE NOT isUnseen AND time < seen", "WHERE 0")),
    ("the service keeps an edit that lost, though its item comes back with it",
     (SERVICE, "WHERE NOT isUnseen AND time < seen", "WHERE time < seen")),
    ("a device keeps an erase that the service refused",
     (RECEIVING, "if mine.isSent || isUnseen {", "if mine.isSent {")),
    ("of two erases, what this device's alone had seen is forgotten",
     (RECEIVING, "if erase.seen.covers(mine.seen) {", "if true {")),
    ("the service doesn't say that an erase lost to one that had seen less",
     (SERVICE, " OR (f.time <> e.time AND ${HAD_SEEN_MORE('e', 'f')})", "")),
    ("an unsent erase gives way to an item that holds nothing unseen",
     (RECEIVING, "if mine.isSent || isUnseen {", "if mine.isSent || isUnseen || true {")),
    ("an item that was brought back stays erased where it was erased",
     (RECEIVING, "if mine.isSent || isUnseen {", "if isUnseen {")),
    ("only the changed part of an item is brought back",
     (RECEIVING, """iif("state" = \\(unsent), \\(unsent), \\(ChangeLog.State.offeredAgain.rawValue))
                WHERE "tableName" = ? AND "id" = ?""", """iif("state" = \\(unsent), \\(unsent), \\(ChangeLog.State.offeredAgain.rawValue))
                WHERE "tableName" = ? AND "id" = ? AND "state" = 1""")),
    ("an unsent edit is replaced before it's sent",
     (RECEIVING, "$0.state == .sent && $0.time < field.time", "$0.time < field.time")),
    ("a newer value isn't offered again", HEALS_NOTHING),
    ("a value that the service lacks isn't offered again",
     (RECEIVING, "theirs[edit.column].map({ $0 < edit.time }) ?? true", "theirs[edit.column].map({ $0 < edit.time }) ?? false")),
    ("a waiting item counts as seen", (TRIGGERS, """WHEN \\(isWaiting("NEW.\\"id\\"")) THEN ''""", "WHEN 0 THEN ''")),
    ("an edit can be dated before what it replaces", (LOG, "random: digits, replacing: replaced", "random: digits, replacing: nil")),
    ("a device gives all its edits the same random digits", (LOG, "random: digits, replacing", "random: 7, replacing")),
    ("a change of case alone isn't an edit", (TRIGGERS, " COLLATE BINARY IS NOT OLD", " IS NOT OLD")),
    # The trash
    ("putting a list back doesn't protect what's in it",
     (TRASH, "for item in try hidden(with: items, in: db) {", "for item in try hidden(with: items, in: db).prefix(0) {")),
    ("an erase takes an item that isn't in the trash", (TRASH, "let isTrashed: Bool = row[0]", "let isTrashed = true")),
    ("a trash screen doesn't list what's hidden with a list",
     (TRASH, "hidden += inside.subtracting(chosen)", "hidden += inside.intersection(chosen)")),
    ("a kept text goes 30 days after an erase was made, not after it came",
     (DAILY, "${CHANGED_AT} < ?1", """CAST(substr((SELECT time FROM fields WHERE ${SAME_ITEM('fields', 'kept')} AND columnName = ''), 1, 13) AS INTEGER) < ?1""")),
    # What a sync does while the owner types
    ("an edit typed during a sync is marked as sent, and nothing heals it",
     (RECEIVING, """AND "columnName" = ? AND "time" = ?\n                    \"\"\")
            let replace""", """AND "columnName" = ? AND ? <> ''\n                    \"\"\")
            let replace"""), HEALS_NOTHING),
    ("typing over an edit on its way keeps a copy of it",
     (RECEIVING, "if db.changesCount == 0, !field.isOfferedAgain {", "if false, !field.isOfferedAgain {")),
    ("typing over an old value on its way claims to have seen what waited",
     (RECEIVING, "if db.changesCount == 0, !field.isOfferedAgain {", "if db.changesCount == 0 {")),
    ("what the owner changes during a sync waits for the next one",
     (CONVERSATION, "if try await database.read(mirror.unsentCount) == 0 { return }", "return")),
    ("two syncs run at once", (SYNCHRONIZER, "_ = await previous?.value", "_ = previous")),
    ("everyone who asks for a sync gets one of their own",
     (SYNCHRONIZER, "if let waiting { return await waiting.value }", "")),
    ("erases go before the device has read what's new",
     (CONVERSATION, "try await readPages()\n                try await push(.erases)", "try await push(.erases)\n                try await readPages()")),
    # Rewinds and backups
    ("a rewound database isn't noticed", (SERVICE, "(${mark} = '' OR EXISTS (", "(1 OR EXISTS (")),
    ("a push whose device missed a rewind is written all the same",
     (SERVICE, "json_each(item.value, '$.fields') field WHERE ${GOES_ON('?2', '?3')})`", "json_each(item.value, '$.fields') field WHERE ?2 <> ?3)`")),
    ("a restored device forgets how far it had read, and offers every old text again",
     (BACKUP, "syncedRows + [SyncState.table]", "syncedRows")),
    ("an erase without a time is sent",
     (STATE, """WHERE "state" = :sent AND "time" <> '';""", """WHERE "state" = :sent;"""),
     (SENDING, """WHERE "state" <> 0 AND "time" <> '' AND ("tableName", "id")""", """WHERE "state" <> 0 AND ("tableName", "id")""")),
    ("a mark can go backwards", (STATE, """WHERE CAST("mark" AS INTEGER) < CAST(?1 AS INTEGER)""", "WHERE ?1 = ?1")),
    # Pages, sizes and limits
    ("the last item of a full page is skipped but counted as read",
     (RECEIVING, """try take(items, at: date, checkingWith: keyring, in: db)
        try db.execute(sql: #"UPDATE "syncState" SET "cursor" = ?"#""", """try take(items.dropLast(items.count > 4 ? 1 : 0), at: date, checkingWith: keyring, in: db)
        try db.execute(sql: #"UPDATE "syncState" SET "cursor" = ?"#""")),
    ("an upload can split any item",
     (SENDING, """guard items.isEmpty || length + item.length <= pushLength else { break }
            let part = item.length <= longestRequest ? item : item.firstPart""",
      """guard items.last?.address != item.address, length < pushLength else { break }
            let part = EditedItem(
                address: item.address, fields: Array(item.fields.prefix(max(1, (pushLength - length) / 1_000))))""")),
    ("an item that's too long for one request is sent in one",
     (SENDING, "item.length <= longestRequest ? item : item.firstPart", "item")),
    ("erases all go in one request", (SENDING, "while length < pushLength, let row", "while let row")),
    ("a page that goes nowhere is followed",
     (CONVERSATION, "guard page.cursor > start || (page.cursor == start && !page.more), page.cursor < 1 << 53 else", "guard page.cursor < 1 << 53 else")),
    ("a sync has no limit",
     (CONVERSATION, "guard requestCount <= Self.mostRequests else", "guard requestCount <= .max else")),
    ("waiting rows open only after a sync that finished",
     (SYNCHRONIZER, "await openWaitingRows()\n        return outcome", "if outcome == .done { await openWaitingRows() }\n        return outcome")),
    ("nothing is read again after a new key or an update", (STATE, """SET "cursor" = 0, "shape" = ?1""", """SET "shape" = ?1""")),
    # Clocks
    ("a clock that disagrees is ignored",
     (CONVERSATION, "guard abs(difference) <= Self.allowance else", "guard abs(difference) <= .infinity else")),
    ("edits dated ahead keep their dates",
     (CONVERSATION, "try mirror.redate(aheadOf: serviceTime, now: date, allowance: Self.allowance, in: $0)", "_ = ($0, serviceTime, date, mirror)")),
    ("an edit dated again can come before what it replaced", (SENDING, """max(last, change["replaced"] as String)""", "last")),
    ("an edit dated again can take the time of one that was sent",
     (LOG, "random: digits, replacing", "random: 7, replacing"),
     (SENDING, "random: .random(in: 0 ... .max), replacing", "random: 7, replacing")),
    # What's taken from the service
    ("signatures aren't checked",
     (RECEIVING, "case .notSignedByOwner: return .refused(column: column, time: time)", "case .notSignedByOwner: return nil")),
    ("the rest of an item with a forged field is taken",
     (RECEIVING, "if let refused = check(field.signature, of: edit, field.column, field.time) { return refused }",
      "if let refused = check(field.signature, of: edit, field.column, field.time), fields.count == 1 { return refused }")),
    ("a change that another key signed is taken", (RECEIVING, "canTell = false", "canTell = true")),
    ("a refused change is counted each time it's read",
     (STATE, "ON CONFLICT DO NOTHING\n", """ON CONFLICT DO UPDATE SET "isAcknowledged" = 0\n""")),
    ("refused changes can fill the disk", (STATE, "< 1000", "< 1000000")),
    ("an item can hold a field twice", (ITEM, "Set(fields.map(\\.column)).count == fields.count", "true")),
    ("an ID can be spelled another way", (ITEM, "id.text == text", "true")),
    ("the name of a history isn't checked", (MESSAGES, "guard epoch.wholeMatch(of: /[0-9a-f]{32}/) != nil else", "guard !epoch.isEmpty else")),
    ("a mark isn't checked", (MESSAGES, "guard mark.wholeMatch(of: /([0-9]{1,15}:[0-9a-f]{32})?/) != nil else", "guard mark.count < 100 else")),
    ("a redirect is followed", (CONNECTION, ") async -> URLRequest? {\n        nil", ") async -> URLRequest? {\n        request")),
    ("an error counts as an answer", (CONNECTION, "guard reply.status == 200 else", "guard reply.status > 0 else")),
    ("dates and colors are listed as kept texts",
     (KEPT, "let label = table.label(for: kept.field.column),", 'let label = table.label(for: kept.field.column) ?? Optional(""),')),
    ("a kept text that the owner didn't sign is listed", (KEPT, ") == .signedByOwner,", ") != .cannotTellYet,")),
    # A device's own side of the login
    ("any 401 signs the device out", (CONNECTION, 'case (401, "signedOut"): .signedOut', "case (401, _): .signedOut")),
    ("a late answer about the last key signs out the new one",
     (DEVICE_LOGIN, 'case .signedIn(key): next =', 'case .signedIn: next =')),
    ("a late answer about the last key brings that back", (DEVICE_LOGIN, "            default: return false\n            }\n            return true",
      "            default: try Self.save(.signedIn(key), in: store, as: &login)\n            }\n            return true"),
     (DEVICE_LOGIN, "            case .signedIn: break\n", "")),
    ("a sign-out is forgotten at the next start",
     (DEVICE_LOGIN, 'try store.save(next)\n                return nil', 'if false { try store.save(next) }\n                return nil')),
    ("a sign-out whose answer was lost looks like a removal",
     (CONNECTION, '.signedOut(said?.removedBy.flatMap { Self.reasons[$0] })', '.signedOut(nil)')),
    ("a device keeps trying with a key that was removed",
     (DEVICE_LOGIN, 'case .signedOut(let earlier, tried: key): next = .signedOut(earlier, tried: nil)', 'case .signedOut(_, tried: key): return nil')),
    ("a login that can't be read looks like a sign-out",
     (SIGNING, "throw .failed", "throw .signedOut")),
    ("a request that took minutes to arrive blames the clock",
     (CONNECTION, "abs(difference) > ServiceConnection.clockAllowance ?", "abs(difference) >= 0 ?")),
    ("a sign-in whose answer was lost isn't sent again",
     (ACCESS, "catch Refusal.cantConnect {\n            reply = try await connection.post(path, body)",
      "catch Refusal.cantConnect {\n            throw Refusal.cantConnect")),
    ("a challenge that ended isn't replaced", (ACCESS, "for _ in 1...2 where", "for _ in 1...1 where")),
    ("a mistyped setup code makes a passkey for nothing",
     (ACCESS, '"code": code?.text]', '"cod": code?.text]')),
    ("a device forgets which key it tried when Atrium starts again",
     (DEVICE_LOGIN, "try Self.save(.signedOut(reason, tried: key), in: store, as: &login)", "login = .signedOut(reason, tried: key)")),
    ("a device that got in unheard, or tried twice at once, is in the list twice",
     (DEVICE_LOGIN, "case .signedIn(let key), .signedOut(_, tried: let key?): return key", "case .signedIn, .signedOut(_, tried: .some): break")),
    ("a new passkey takes the place of the last one in iCloud Keychain, though the service may never hear of it",
     (ACCESS, "SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }", "Data(connection.host.utf8)")),
    ("a device that was erased and restored signs with a key that no longer works", (DEVICE_KEY, '        _ = try sign("")\n', "")),
    ("an answer about another device lets this one in", (ACCESS, ".device == key.id else", '.device != "" else')),
    ("a signed-out device keeps trying to sync", (SCHEDULE, "{ hasKey && !isSignedOut }", "{ hasKey }")),
    ("signing out leaves iOS waiting for a sync that never ends",
     (MODEL, "plan()\n        endWaiting()\n    }\n", "plan()\n    }\n")),
    ("signing in waits for the next check",
     (MODEL, "if !isSignedOut { schedule.ask(at: clock.uptime()) }\n", "")),
    # The locked copies of the keys: what becomes of each
    ("a new code takes the place of one that holds a key it lacks", (KEY_COPIES, "Set(mine.keyIDs).isSuperset(of: others.keyIDs)", "true")),
    ("a new code takes the place of one that its device never knew",
     (KEY_COPIES, "guard replaces.contains(other.id), case", "guard other < self, case")),
    ("a copy that a newer Atrium made goes though nobody can tell its keys",
     (KEY_COPIES, "        else { return false }\n        return Set(mine.keyIDs)", "        else { return replaces.contains(other.id) }\n        return Set(mine.keyIDs)")),
    ("a device takes a copy that nobody signed",
     (KEY_COPIES, 'KeyCopies(all + signed.map(\\.unproven))', 'KeyCopies(all + (signed + refused).map(\\.unproven))')),
    ("a device takes a copy that it can't check yet",
     (KEY_COPIES, 'KeyCopies(all + signed.map(\\.unproven))', 'KeyCopies(all + (signed + unchecked).map(\\.unproven))')),
    ("a copy that a device can't check yet counts as refused",
     (KEY_COPIES, "let refused = checked[.notSignedByOwner] ?? []", "let refused = (checked[.notSignedByOwner] ?? []) + unchecked")),
    ("a copy stays as someone changed it on the service",
     (KEY_COPIES, 'put: mine.filter { !theirs.contains($0) }', 'put: mine.filter { one in !theirs.contains { $0.text == one.text } }')),
    ("a damaged copy is offered to the service",
     (KEY_COPIES, 'case .failure: []\n            }\n        return', 'case .failure: keyring.all\n            }\n        return')),
    ("a copy goes to the service each time",
     (KEY_COPIES, 'put: mine.filter { !theirs.contains($0) }', 'put: mine')),
    ("what a copy replaces stays on the service",
     (KEY_COPIES, 'refused + signed.filter { !mine.contains($0) }', 'refused')),
    ("a fake copy stays on the service",
     (KEY_COPIES, 'refused + signed.filter {', 'signed.filter {')),
    ("devices with different keys undo each other's work",
     (KEY_COPIES, "!copy.namesKeyInside && ours.all.contains { $0.covers(copy.unproven) }",
      "ours.all.contains { $0.covers(copy.unproven) || $0.text == copy.text }")),
    ("a replaced copy goes before the device whose key signed it has learned its list",
     (KEY_COPIES, "!copy.namesKeyInside && ours.all", "ours.all")),
    ("a replaced copy stays for a key that it doesn't hold", (KEY_COPIES, "return copy.keyIDs.contains(signer)", "return true")),
    ("a copy that nobody here can check stays though a new code replaced it",
     (KEY_COPIES, "+ unchecked.filter { copy in !copy.namesKeyInside && ours.all.contains { $0.covers(copy.unproven) } }", "")),
    ("a replaced code works again once the copy that replaced it is gone",
     (KEY_COPIES, "known = before.mapValues { copy in copy.inheriting(from: before.values.filter(copy.covers)) }", "known = before")),
    ("a copy takes over only the lists of the copies that it names itself", (KEY_COPIES, "} while known != before", "} while false")),
    ("what a copy takes over pushes out what it names",
     (KEY_COPIES, "replaces: replaces.union(more.prefix(Self.mostReplaces - replaces.count)))", "replaces: replaces.union(more))")),
    ("of what two devices know about a copy, one half is lost",
     (KEY_COPIES, "replaces: replaces.union(other.replaces))", "replaces: replaces)")),
    ("a device keeps only the latest copy", (KEY_COPIES, "for copy in all {", "for copy in all.prefix(1) {")),
    ("a new code replaces only the copies that are still around",
     (KEY_BACKUP, "Set((known + before).prefix(", "Set(known.prefix(")),
    ("a list that's too long for the service leaves out a copy that's still around",
     (KEY_BACKUP, "Set((known + before).prefix(", "Set((before + known).prefix(")),
    ("a list that's too long for the service is made all the same",
     (KEY_BACKUP, "replaces.count <= Self.mostReplaces ? replaces : Set(replaces.sorted().prefix(Self.mostReplaces))", "replaces")),
    ("a copy's signature doesn't cover when it was made",
     (KEY_BACKUP, "time: time, value:", "time: EditTime(milliseconds: 0), value:")),
    ("a copy's signature doesn't cover which ones it replaces", (KEY_BACKUP, r'value: "\(replacesText)\n\(text)"', "value: text")),
    ("whoever a copy's code lets in can't check it",
     (KEY_COPIES, 'copy.keyIDs.flatMap { keyring.keys(withID: $0) }', 'copy.keyIDs.isEmpty ? [] : [keyring.current]')),
    ("a device that has only one of a copy's keys can't check it",
     (KEY_COPIES, 'copy.keyIDs.flatMap { keyring.keys(withID: $0) }', 'copy.keyIDs.prefix(1).flatMap { keyring.keys(withID: $0) }')),
    ("a newer Atrium's copy isn't offered to the service",
     (KEY_COPIES, 'case .failure(.unsupportedVersion): keyring.all', 'case .failure(.unsupportedVersion): []')),
    ("a new code doesn't replace a copy whose key came after the last look",
     (KEY_MANAGER, ".settled(with: uncheckedThere, keyring: keyring).ours.all", ".settled(with: [], keyring: keyring).ours.all")),
    ("a new code replaces copies that this device can't check",
     (KEY_MANAGER, "madeAt: date, replacing: copies)", "madeAt: date, replacing: copies + uncheckedThere.map(\\.unproven))")),
    ("a new code doesn't replace the copies here", (KEY_MANAGER, "madeAt: date, replacing: copies)", "madeAt: date, replacing: [])")),
    ("a refused copy isn't counted", (KEY_MANAGER, "for copy in settlement.refused {", "for copy in settlement.refused where false {")),
    ("the owner doesn't hear of a refused copy",
     (KEY_MANAGER, "if !settlement.refused.isEmpty { try db.notifyChanges(in: Table(SyncState.table)) }", "")),
    ("a device without a key saves a copy that it can't check",
     (KEY_MANAGER, "guard let keyring = keys.keyring else { return nil }",
      "guard let keyring = keys.keyring else {\n"
      "            try? await database.write { try KeyCopies(there.map(\\.unproven)).save(in: $0) }\n            return nil\n        }")),
    ("Atrium doesn't ask for a new code when one lacks a key",
     (KEY_MANAGER, "guard held.allSatisfy(here.isSubset(of:)) else", "guard held.contains(where: here.isSubset(of:)) else")),
    ("a key that's missing here goes unnoticed", (KEY_MANAGER, "if !here.isSuperset(of: held.joined()) {", "if false {")),
    # The locked copies: recovering, and settling with the service
    ("the code opens only the copies on this device", (KEY_MANAGER, "readCopies().all + there.map(\\.unproven)", "readCopies().all")),
    ("the code opens only the latest copy",
     (KEY_MANAGER, 'uniquingKeysWith: max).values.sorted(by: >) {', 'uniquingKeysWith: max).values.sorted(by: >).prefix(1) {')),
    ("a copy that someone damaged hides that the code was wrong",
     (KEY_MANAGER, "if failure == .noBackup || error == .wrongCode {", "if failure == .noBackup {")),
    ("a recovered device doesn't look at the service's other copies", (KEY_MANAGER, "_ = try? await settle(with: there)", "")),
    ("a copy that the code opened is lost if someone changed what stands beside it",
     (KEY_MANAGER, 'let copy = try await keep(opened, from: there, opening: recovered)\n        try store(recovered, from: copy)\n', 'try store(recovered, from: opened)\n')),
    ("a copy that the code opened is kept only once all its keys are",
     (KEY_MANAGER, 'let copy = try await keep(opened, from: there, opening: recovered)\n        try store(recovered, from: copy)\n', 'try store(recovered, from: opened)\n        _ = try await keep(opened, from: there, opening: recovered)\n')),
    ("a date that nobody signed decides which key seals what the owner types",
     (KEY_MANAGER, "known = [KeyBackup(text: copy.text, madeAt: date)]", "known = [KeyBackup(text: copy.text, milliseconds: copy.milliseconds)]")),
    ("a list that nobody signed counts once the code has opened the copy",
     (KEY_MANAGER, '$0.text == copy.text && $0.check(with: keyring) == .signedByOwner', '$0.text == copy.text')),
    ("a copy that the code opened loses its list though the owner signed it",
     (KEY_MANAGER, '$0.check(with: keyring) == .signedByOwner }', '$0.check(with: keyring) == .signedByOwner && false }')),
    ("the screen for the code goes though a key is still missing",
     (ENCRYPTION, "if !isKeyMissing { isRecovering = false }", "isRecovering = false")),
    ("a code that doesn't bring the missing key back looks as if it had",
     (ENCRYPTION, "if wasKeyMissing, isKeyMissing { throw .keyStillMissing }", "_ = wasKeyMissing")),
    ("the screen for the code stays on a new device whose code brought one of two keys",
     (ENCRYPTION, "if wasKeyMissing, isKeyMissing { throw .keyStillMissing }\n            isRecovering = false\n",
      "if wasKeyMissing, isKeyMissing { throw .keyStillMissing }\n")),
    ("Atrium doesn't look for a key that's still missing", (ENCRYPTION, "case .ready(_, .missingKey): true", "case .ready(_, .missingKey): false")),
    ("Today doesn't say that a key is missing", (ENCRYPTION, "case .missingKey: return isRecovering ? nil : .keyMissing", "case .missingKey: return nil")),
    ("a device gives up once another one was quicker", (KEY_LOOK, "in 1...Self.mostChanges", "in 1...1")),
    ("a device asks for as long as the service changes nothing", (KEY_LOOK, "in 1...Self.mostChanges", "in 1...100")),
    ("a sync that failed makes a device look",
     (MODEL, "            await afterSync?()\n        }\n", "        }\n        await afterSync?()\n")),
    ("a good sync doesn't make a device look",
     (APP, "sync?.afterSync = { [weak encryption] in await encryption?.syncEnded() }", "")),
    ("every check of sync looks at the copy too", (ENCRYPTION, "if let nextLook, uptime() < nextLook { return }", "")),
    ("a look that failed waits an hour", (ENCRYPTION, "uptime() + .seconds(60)", "uptime() + .seconds(3600)")),
    ("a new code is made without asking what other devices made",
     (ENCRYPTION, "await lookAndShow()\n            do throws(KeyManagerError) {\n                apply(", "do throws(KeyManagerError) {\n                apply(")),
    ("a new code waits an hour before the service hears of it",
     (ENCRYPTION, "nextLook = nil\n        if newCode == pending {", "if newCode == pending {")),
    ("a code made during a look waits an hour", (ENCRYPTION, "if nextLook == nextTry { nextLook =", "if true { nextLook =")),
    ("a new key doesn't make a device look again", (ENCRYPTION, "if case .ready(keys, _) = status {} else { nextLook = nil }", "")),
    ("what a look brought shows only later", (ENCRYPTION, "_ = try? await look()\n        await refresh()", "_ = try? await look()")),
    ("Settings checks a code that another device has replaced",
     (ENCRYPTION, 'let (there, problem) = await askForCopies()\n            await refresh()\n', 'let (there, problem) = ([SignedKeyCopy](), KeyCopyProblem?.none)\n')),
    ("Settings calls a code wrong that opens a key which isn't here", (ENCRYPTION, "} catch .noBackup, .lockedKeys {", "} catch .noBackup {")),
    ("without a connection, Atrium says that there's no code", (ENCRYPTION_ERROR, "case (.noBackup, let problem?), (", "case (")),
    ("without a connection, Atrium calls the newest code wrong",
     (ENCRYPTION_ERROR, "case (.lockedKeys(.wrongCode), let problem?): .notOpenedHere(problem)\n", "")),
    ("the screen of a new code says that the old one stops working, though only that opens a missing key",
     (ENCRYPTION, "case .missingKey: return .mayOpenMissingKey", "case .missingKey: return .stops")),
    ("the screen of a new code says that older ones stop working, though another device's opens a missing key",
     (ENCRYPTION, "isNeeded == true ? .mayOpenMissingKey : problem", "problem")),
    ("the first code's screen says nothing of older codes", (ENCRYPTION, "        isChecking = false\n        askAboutOlderCodes()\n    }\n", "        isChecking = false\n        if reason != .setup { askAboutOlderCodes() }\n    }\n")),
    ("the screen of a new code counts only the copies on this device",
     (KEY_MANAGER, "(readCopies().all + uncheckedThere.map(\\.unproven)).contains", "readCopies().all.contains")),
    ("the screen of a new code forgets the code of a newer Atrium",
     (KEY_MANAGER, "case .failure(.unsupportedVersion): true\n", "case .failure(.unsupportedVersion): false\n")),
    ("a damaged copy makes the owner keep codes for nothing",
     (KEY_MANAGER, "            case .failure: false\n            }\n        }\n", "            case .failure: true\n            }\n        }\n")),
    ("the screen of a new code says that the old one stops working before the service has answered",
     (ENCRYPTION, "olderCodes = keyCopies == nil ? .stops : nil", "olderCodes = .stops")),
    ("without a connection, the screen of a new code says that the old one stops working",
     (ENCRYPTION, "problem == nil ? .stops : .neededUntilSynced", ".stops")),
    # Backups
    ("only one of a device's keys opens its backup", (BACKUP_FORMAT, "keyring.all.map {", "keyring.all.prefix(1).map {")),
    ("a restored device forgets which codes the owner replaced", (BACKUP, "replaces: Self.replaces(from: copy.replaces) ?? [])", "replaces: [])")),
    # Whether Atrium was set up before
    ("a second device asks the owner whether it's the first", (ENCRYPTION, "status == .noKey, !reply.isFirst else", "status == .noKey, false else")),
    ("the first device waits for a key that nobody may have", (ENCRYPTION, "status == .noKey, !reply.isFirst else", "status == .noKey else")),
    ("the question shows while the service is asked", (ENCRYPTION, "return isAskingService ? nil : .ask", "return .ask")),
    ("the service answers for the owner, who went back to the question",
     (ENCRYPTION, "isRecovering = false\n        isAnswered = true\n", "isRecovering = false\n")),
    ("signing in leaves the question on the screen", (ENCRYPTION, "nextLook = nil\n        answerQuestion()\n", "nextLook = nil\n")),
    ("a signed-out device hides the question to ask the service",
     (ENCRYPTION, "guard isSignedIn else { return }", "guard keyCopies != nil else { return }")),
    ("a device that has a locked copy can make a second key, if the service says that it's the first",
     (ENCRYPTION, "answerQuestion(isUsed: state.backup != .none)", "answerQuestion()")),
    # The login: requests that a device signs
    ("a request's signature isn't checked", (LOGIN, "if (!(await crypto.subtle.verify(ECDSA,", "if (false && !(await crypto.subtle.verify(ECDSA,")),
    ("a signed request is good forever", (LOGIN, "if (Math.abs(now - Number(claim.time)) > CLOCK_ALLOWANCE)", "if (false)")),
    ("a removed device is answered",
     (LOGIN, '  signedIn(id, device)\n  return device\n', '  return device\n')),
    ("the owner's own sign-out looks like another device's",
     (LOGIN, "removedBy === id ? 'itself' : 'another'", "'another'")),
    ("the service forgets who removed a device",
     (LOGIN, 'removedBy = ?3 WHERE', 'removedBy = nullif(?3, ?3) WHERE')),
    ("a device that was removed already gets another name for who did it",
     (LOGIN, "WHERE id = ?1 AND removedAt IS NULL'\nconst LIST", "WHERE id = ?1'\nconst LIST")),
    ("a stranger's body is read",
     (LOGIN, "  const device = await activeDevice(login, claim.device)\n  const known = clock()\n  const body = await readBody(request, MAX_BODY)\n",
      "  const body = await readBody(request, MAX_BODY)\n  const device = await activeDevice(login, claim.device)\n  const known = clock()\n")),
    ("a device that was removed while it held a request open is answered",
     (LOGIN, "if (now - known > MOMENT) await activeDevice(login, claim.device)", "")),
    ("a device can hold a request open for longer than one is good for",
     (LOGIN, "  const body = await readBody(request, MAX_BODY)\n  const now = clock()\n", "  const now = clock()\n  const body = await readBody(request, MAX_BODY)\n")),
    ("a setup code or a challenge can be used after it ended, by holding the request open",
     (ROUTES, "      const body = await readBody(request, MAX_OPEN_BODY)\n      return route.answer({ ...shared, now: clock() }, parsed(body))",
      "      const now = clock()\n      return route.answer({ ...shared, now }, parsed(await readBody(request, MAX_OPEN_BODY)))")),
    ("a route for devices answers anyone",
     (ROUTES, "'/v1/key-copy': {\n    for: 'device',", "'/v1/key-copy': {\n    for: 'anyone',\n    method: 'POST',")),
    ("every check writes when the device was seen", (LOGIN, "if (device.seenAt < now - SEEN_LASTS) ", "")),
    # The login: the passkey
    ("a passkey's signature isn't checked", (PASSKEY, "return verified\n", "return true\n")),
    ("what the passkey signed counts for any device", (PASSKEY, "expectedChallenge: challenge,", "expectedChallenge: () => true,")),
    ("a passkey counts on the domain around the service's host",
     (PASSKEY, "expectedOrigin: `https://${host}`", "expectedOrigin: [`https://${host}`, 'https://example.com']")),
    ("a passkey of another host counts", (PASSKEY, "expectedRPID: host", "expectedRPID: [host, 'example.com']")),
    ("a passkey counts without Face ID or Touch ID", (PASSKEY, "requireUserVerification: true", "requireUserVerification: false")),
    ("an attestation is read, though Atrium asks for none", (PASSKEY, ".get('fmt') !== 'none'", ".get('fmt') === ''")),
    ("a challenge never ends", (LOGIN, "!isOurs || now > Number(until)", "!isOurs")),
    ("a made-up challenge counts", (LOGIN, "!isOurs || now > Number(until)", "now > Number(until)")),
    ("a passkey that was just replaced signs in a device",
     (LOGIN, "FROM passkey WHERE id = ?5 AND publicKey = ?6", "FROM passkey WHERE ?5 <> ?6")),
    # The login: setup codes, removed devices and the locked copies
    ("a setup code works on two devices",
     (LOGIN, '(usedBy IS NULL OR usedBy = ?3)', '?3 = ?3')),
    ("a device can't use its code again when its first set-up got lost",
     (LOGIN, '(usedBy IS NULL OR usedBy = ?3)', 'usedBy IS NULL')),
    ("a stranger's wrong code makes the service forget the one that worked",
     (LOGIN, 'AND EXISTS (SELECT 1 ${GOOD_CODE})`', 'AND (1 OR EXISTS (SELECT 1 ${GOOD_CODE}))`')),
    ("a device that got in unheard asks for the passkey again",
     (LOGIN, "if (hash ? isDone : known) return", "if (hash && isDone) return")),
    ("a setup code that worked asks for another passkey on the device that used it",
     (LOGIN, "if (hash ? isDone : known) return", "if (!hash && known) return")),
    ("a setup code does nothing on a device that's in already",
     (LOGIN, "if (hash ? isDone : known) return", "if (isDone || known) return")),
    ("a device hears nothing of which passkey counts", (LOGIN, ", ...(!hash && { passkey: passkey!.id }) }", " }")),
    ("a device without a code isn't told that there's no passkey yet",
     (LOGIN, "if (!hash && !passkey) throw new Refusal(409, 'notSetUp')", "if (!hash && !passkey) throw new Refusal(403, 'wrongPasskey')")),
    ("a removed device hears that its setup code is wrong",
     (LOGIN, '  if (known) signedIn(device, known)\n', '')),
    ("a setup code never ends", (LOGIN, " AND until >= ?2", "")),
    ("a used code says that another passkey works",
     (LOGIN, "EXISTS (SELECT 1 FROM passkey WHERE id = ?3 AND publicKey = ?4)", "?3 <> ?4")),
    ("a removed device comes back by signing in again",
     (LOGIN, "AND publicKey = ?6 ON CONFLICT DO NOTHING", "AND publicKey = ?6 ON CONFLICT DO UPDATE SET removedAt = NULL")),
    ("a removed device uses up a setup code",
     (LOGIN, "\n  AND NOT EXISTS (SELECT 1 FROM devices WHERE id = ?3 AND removedAt IS NOT NULL)`", "`")),
    ("a key that can't check a signature is stored",
     (LOGIN, "await publicKey(key).catch(() => { throw new Refusal(400, 'badKey') })", "")),
    ("a mistyped setup code gets as far as Apple's sheet", (LOGIN, "if (hash && !isGood) throw new Refusal(403, 'wrongCode')", "")),
    ("a wrong code looks as if it had worked, on the device that made the passkey",
     (LOGIN, "WHERE hash = ?1 AND usedBy = ?3) AS isDone", "WHERE ?1 = ?1 AND usedBy = ?3) AS isDone")),
    ("a code that another device used looks as if it had worked", (LOGIN, "WHERE hash = ?1 AND usedBy = ?3) AS isDone", "WHERE hash = ?1) AS isDone")),
    ("the daily job forgets the code that made the passkey", (LOGIN, "WHERE until < ?1 AND usedBy IS NULL'", "WHERE until < ?1'")),
    ("a setup code looks as if it had just worked, though another one replaced its passkey",
     (LOGIN, "[FORGET_EARLIER_CODES, hash, now, id]", "[SECRET]")),
    ("a copy takes the place of the others", (KEY_COPY, "    for (const { text, madeAt,", "    changes.push(['DELETE FROM keyCopies'])\n    for (const { text, madeAt,")),
    ("what a device removes stays", (KEY_COPY, "if (remove.length > 0)", "if (remove.length < 0)")),
    ("removing one key's signature takes the others with it",
     (KEY_COPY, 'DELETE FROM keyCopies WHERE ${IS_NAMED}`\nconst PUT', "DELETE FROM keyCopies WHERE text IN (SELECT value ->> 'text' FROM json_each(?1))`\nconst PUT")),
    ("a device can't remove what someone else wrote",
     (REQUESTS, "=== 'string') && Number", "=== 'string') && RULES.keyCopy.pattern.test(String(text)) && Number")),
    ("a copy that nothing can read breaks every reply",
     (KEY_COPY, "FROM keyCopies WHERE ${IS_COPY} ORDER BY rowid DESC LIMIT ${MOST}`", "FROM keyCopies ORDER BY rowid DESC LIMIT ${MOST}`")),
    ("a copy with a list that nothing can read breaks every reply", (KEY_COPY, "AND ${isPlain('replaces', 0, 4000, '0-9a-f ')} ", "")),
    ("copies pile up without end",
     (KEY_COPY, '    changes.push([TIDY, JSON.stringify(put)])\n', '')),
    ("a flood of copies pushes out the one that was just put",
     (KEY_COPY, "WHERE NOT ${IS_NAMED}\n  AND rowid NOT IN (SELECT rowid FROM keyCopies WHERE NOT ${IS_NAMED} AND ${IS_COPY} ORDER BY random() LIMIT ${MOST} - json_array_length(?1))`",
      "WHERE ?1 = ?1\n  AND rowid NOT IN (SELECT rowid FROM keyCopies WHERE ${IS_COPY} ORDER BY random() LIMIT ${MOST})`")),
    ("a flood that knows the order pushes out the same copy each time", (KEY_COPY, "ORDER BY random()", "ORDER BY rowid DESC")),
    ("a device can put or remove as many copies as it likes", (REQUESTS, " || copies.length > MOST_COPIES", "")),
    ("a locked copy is stored without a signature",
     (REQUESTS, "replaces: text(input, 'replaces'), signature: text(input, 'signature') }", "replaces: text(input, 'replaces'), signature: String(input.signature) }")),
    ("a device is the first though others signed in", (KEY_COPY, " && !other.found", "")),
    ("a device is the first though another one was removed", (KEY_COPY, "WHERE id <> ?1", "WHERE id <> ?1 AND removedAt IS NULL")),
    ("no device is ever the first", (KEY_COPY, "WHERE id <> ?1", "WHERE ?1 = ?1")),
    ("a device is the first though there's a locked copy", (KEY_COPY, " && copies.length === 0", "")),
    ("a device is the first though items were synced", (KEY_COPY, "!item.found && ", "")),
    ("setup codes that ended stay", (ROUTES, "await tidyCodes(login, now)", "")),
    # The login: what's online
    ("a stranger can send as much as a device", (ROUTES, "readBody(request, MAX_OPEN_BODY)", "readBody(request, 1_900_000)")),
    ("the service answers without knowing its host and app",
     (ROUTES, "throw new Refusal(503, 'notReady')", "return { host: 'sync.example.com', app: 'ABCDE12345.com.example.atrium' }")),
    ("what runs without a sign-in would answer online",
     (STAND_IN, " && ['localhost', '127.0.0.1'].includes(new URL(request.url).hostname)", "")),
    # The screens for signing in, and the devices
    ("Today says nothing of a device that signed in",
     (SIGN_IN, "        guard memory.known == nil else { return }\n", ""), (SIGN_IN, "$0.signedInAt <= signedInAt", "$0.signedInAt <= max(signedInAt, .distantFuture)")),
    ("Atrium forgets what the owner knew once it closes", (SIGN_IN, "storage.save(memory)", "")),
    ("a list that was on its way brings a removed device back",
     (SIGN_IN, "if removals == removalsBefore { take(list) }", "take(list)")),
    ("a list that was on its way stays after a sign-out",
     (SIGN_IN, "removals += 1\n        devices = nil", "devices = nil")),
    ("a device that the owner removed asks for a sign-in over the window",
     (SIGN_IN, "signedOut == .neverSignedIn && !memory.isPutOff ? .signIn", "signedOut != nil && !memory.isPutOff ? .signIn")),
    ("a new iPhone, set up from the old one, doesn't ask by itself",
     (SIGN_IN, "remember { $0.isPutOff = false }", "")),
    ("signing in closes the screen before Atrium knows what comes next", (SIGN_IN, "await whenIn?()", "")),
    ("the owner can put the screen aside while it works", (SIGN_IN, "guard !isWorking else { return }\n        remember", "remember")),
    ("a second press signs in twice", (SIGN_IN, "guard !isWorking else { return }\n        // The screen stays", "// The screen stays")),
    ("the list is asked for after every sync", (SIGN_IN, "if let nextLook, uptime() < nextLook { return }", "")),
    ("a list that didn't come waits for an hour", (SIGN_IN, "nextLook = uptime() + .seconds(60)", "nextLook = uptime() + .seconds(3600)")),
    ("encryption asks before the owner has signed in",
     (SETUP_SCREENS, "if sync?.signIn?.screen(in: .window) != nil { return .signIn }", "")),
    # Putting the service online
    ("a later deploy makes a missing database again, empty", (DEPLOY, "missing.length > 0 && !isFirst", "false")),
    ("the service also answers at an address of Cloudflare's", (WRANGLER, "workers_dev = false", "workers_dev = true")),
    ("each version also answers at an address of its own", (WRANGLER, "preview_urls = false", "preview_urls = true")),
    ("Cloudflare's log holds each device's internet address", (WRANGLER, "invocation_logs = false", "invocation_logs = true")),
    ("the check from outside skips the routes for devices", (STRANGER, "=== 'device')", "=== 'nobody')")),
    ("the check from outside follows a redirect, which Apple doesn't", (STRANGER, "redirect: 'manual'", "redirect: 'follow'")),
    ("a new setup code leaves the earlier ones good", (SETUP_CODE, "'DELETE FROM setupCodes WHERE usedBy IS NULL'", "'SELECT 1'")),
    ("a new setup code forgets the one that made the passkey",
     (SETUP_CODE, "'DELETE FROM setupCodes WHERE usedBy IS NULL'", "'DELETE FROM setupCodes'")),
    ("a setup code works for a day", (SETUP_CODE, "unixepoch() + 3600", "unixepoch() + 86400")),
    ("in some terminals, Wrangler takes over an address without asking", (DEPLOY, "CI: 'false', ", "")),
    ("a deploy that the owner declined counts as online", (DEPLOY, "type === 'deploy' && version_id", "type || version_id")),
    ("the check from outside leaves out signing in", (STRANGER, "path: '/v1/sign-in'", "path: '/v1/set-up'")),
    ("a service that's set for another host doesn't say so", (ROUTES, "{ host: shared.host }", "{ host: new URL(request.url).host }")),
    # The screens for signing in
    ("“No, this is my first” makes a key without asking whether another device came first",
     (ENCRYPTION, "guard isSignedIn, !isOwnersToAnswer else", "guard false else")),
    ("a service that can't answer keeps the owner from making a key", (ENCRYPTION, "        isOwnersToAnswer = true\n", "")),
    ("a database that opens later leaves sync stopped", (ENCRYPTION, "        await afterRetry?()\n", "")),
    ("the question about another device shows while Settings has the sign-in",
     (SETUP_SCREENS, "!(isSigningIn && screen == .ask)", "!(false && isSigningIn && screen == .ask)")),
    ("the page of one device takes away the news about another", (SIGN_IN, ".intersection(seen.map(\\.id))", "")),
    # Planning the day
    ("a day of what repeats is written like an edit, so it undoes a tick",
     (WORKED_OUT, "now: Self.workedOutDate", "now: ChangeLog.clock()")),
    ("two devices that store the same day don't know that it's the same, so one brings back what the other erased",
     (WORKED_OUT, "random: digits,", "random: .random(in: 0 ... .max),")),
    ("a day that waits to be opened shows as not done", (WORKED_OUT, "OR EXISTS (SELECT 1 FROM \\(Self.unopenedRows)", "OR 0 AND EXISTS (SELECT 1 FROM \\(Self.unopenedRows)")),
    ("a day that was erased is due again", (WORKED_OUT, "OR EXISTS (SELECT 1 FROM \\(Self.erasedRows)", "OR 0 AND EXISTS (SELECT 1 FROM \\(Self.erasedRows)")),
    ("a day loses its title when what it's a day of is erased", (PLANNER_TABLES, "repeatTitle: repeatTitle ?? row.repeatTitle)", "repeatTitle: repeatTitle)")),
    ("a task that two devices make repeat does so twice", (PLANNER, "?? WorkedOutID.repeating(from: task.id, keyring)", "?? NewID.make()")),
    ("a task that starts to repeat again does so twice", (PLANNER, "let id = task.repeatID ?? Worked", "let id = Worked")),
    ("what repeats is made again while it waits to be opened", (PLANNER, "guard try !mirror.isWaiting(.repeated(id), in: db) else", "guard true else")),
    ("what was erased and started again loses to what another device still has of it",
     (PLANNER, "if try mirror.known([.repeated(id)], in: db).isEmpty {", "if true {")),
    ("what Atrium skips by itself can beat the owner's edit on a slow clock", (LOG, "now == SealedMirror.workedOutDate ? 0 : random()", "random()")),
    ("the day that one moved ahead is skipped by the other, which hasn't heard", (PLANNER, "try mirror.givingWay { try change(item) { $0.plan(for: .skipped, now: now) } }", "try change(item) { $0.plan(for: .skipped, now: now) }")),
    ("a title that Atrium worked out counts as lost", (KEPT, "kept.field.time.date != SealedMirror.workedOutDate,", "")),
    ("the same title on two devices counts as lost once it's erased",
     (PLANNER, 'try mirror.addWorkedOut(.repeated(id), only: ["title", "seed"], keys: opened.keys, in: db, add)', "try add()")),
    ("what one starts to repeat is stopped by the other, which had started and stopped it before",
     (PLANNER, 'only: ["title", "seed"], ', "")),
    ("the days that made way for today's come back when that's erased",
     (PLANNER, "for item in agenda.missed where", "for item in agenda.missed.prefix(0) where")),
    ("the days that made way for a later one come back", (AGENDA, "[next?.day, latest?.day]", "[next?.day]")),
    ("a day that the owner brought back stays hidden", (PLANNER, "try change(item) { $0.repeatDay = nil }", "")),
    ("an old screen that changes a ticked day's length brings it back", (PLANNER, "if new.when != old.when { try keepInSight(new) }", "try keepInSight(new)")),
    ("a day that the owner moved past the next one is hidden on its new day",
     (AGENDA, "(planned(item), isDue(item) ? 1 : 0,", "(isDue(item) ? now.today + 1 : planned(item), 0,")),
    ("a day that was brought back hides the next one", (AGENDA, "return reached[id].map { planned(item) >= $0 } ?? true", "return true")),
    ("a day that was ticked in one row is to do in another", (PLANNER, "doneElsewhere: try doneElsewhere(), now", "now")),
    ("a day that was skipped in one row is to do in another", (AGENDA, "return day == lastDay ? !isSettled :", "return day == lastDay ? true :")),
    ("a day whose task started to repeat that day is due twice", (PLANNER, "state = isSettled ? .settled : .open", "state = .untouched")),
    ("today's goes when it stops repeating", (PLANNER, "for item in agenda.today where", "for item in agenda.today.prefix(0) where")),
    ("putting back what repeats makes days in the past due", (PLANNER, "{ $0.start(now) }", "{ _ = $0 }")),
    ("an old screen puts back a task that was planned since", (PLANNER, "if var row = try TaskRow.find(gone.id).fetchOne(db), row.deletedAt != nil {", "if var row = try TaskRow.find(gone.id).fetchOne(db) {")),
    ("an old wrap-up moves what was planned since", (PLANNER, "When(stored: row.plannedFor) == item.when", "true")),
    ("something done long ago is on no list once it's put back", (PLANNER, "if let doneAt = new.doneAt, now.day(of: doneAt) != now.today {", "if false {")),
    ("ticking a task loses what a newer Atrium planned",
     (PLANNER_TABLES, "if new.when != old.when { plannedFor", "if true { plannedFor")),
    ("what repeats shows twice", (AGENDA, "self.today = today.filter { !isMissed.contains($0.id) }", "self.today = today")),
    ("only a part of what was typed is planned",
     (READING, "guard named == nil ? !saysAnything : !saysMore else { return nil }", "")),
    ("a rule starts before the owner said, or has no exception", (READING, "guard !saysMore, !limitsRule else", "guard !saysMore else")),
    ("the same text on two devices counts as lost", (MODEL, ".filter { !$0.isStillThere }", "")),
    ("a list that comes late makes every device on it a known one", (SIGN_IN, "$0.signedInAt <= signedInAt", "$0.signedInAt <= max(signedInAt, .distantFuture)")),
]  # fmt: skip

PERSISTENCE_TESTS = (
    "Sending", "Receiving", "Trash", "MirrorEdit", "KeyCopies", "KeyCopySignature", "Settling", "KeyManager", "DeviceLogin", "Backup")
TESTS = rf"^(SyncTests|PlannerTests|PlanningTests|EncryptionTests|ShellTests\.SyncShellTests|PersistenceTests\.({'|'.join(PERSISTENCE_TESTS)})Tests)"
PLANNING_TESTS = r"^(PlannerTests|PlanningTests|SyncTests\.Planner)"
# The tests of one layer, with made-up answers. The other tests in `SyncTests` use the real service.
LAYER_TESTS = [f"PersistenceTests/{name}Tests.swift" for name in ("Sending", "Receiving", "Trash", "MirrorEdit", "KeyCopies", "KeyManager", "DeviceLogin", "Backup")] + [
    "SyncTests/ConversationTests.swift", "SyncTests/RefusalTests.swift", "SyncTests/KeyCopyTests.swift", "SyncTests/SyncModelTests.swift",
    "SyncTests/SignInModelTests.swift", "EncryptionTests/EncryptionModelTests.swift", "EncryptionTests/KeyCopyModelTests.swift", "ShellTests/SyncShellTests.swift",
    "PlannerTests/PlannerStoreTests.swift", "PlanningTests/AgendaTests.swift", "PlanningTests/ReadingTests.swift", "PlanningTests/ReadingMeaningTests.swift"]
HISTORY = "Every device ends with the same items, and nothing the owner typed is lost"
PLANS = "The owner sees the same plan everywhere, and nothing they typed or ticked is lost"


def broken(edits: list[tuple[str, str, str]], sources: dict[str, str]) -> dict[str, str]:
    """The files with these edits made."""
    files: dict[str, str] = {}
    for file, old, new in edits:
        text = files.get(file) or sources[file]
        if text.count(old) != 1:
            raise SystemExit(f"{file} has this {text.count(old)} times, not once:\n{old}")
        files[file] = text.replace(old, new)
    return files


def copy_repo(copy: Path) -> None:
    for folder in [PACKAGE, "server/sync"]:
        (copy / folder).mkdir(parents=True, exist_ok=True)
        subprocess.run(
            ["rsync", "-a", "--delete", "--exclude=.build", "--exclude=.wrangler", f"{REPO / folder}/", copy / folder], check=True)


def run_tests(copy: Path, tests: str = TESTS) -> tuple[list[str], str]:
    """The names of the tests that failed, and everything they printed."""
    environment = os.environ | {"ATRIUM_SYNC_SEEDS": "1-5", "ATRIUM_SYNC_TEST_MINUTES": "10"}
    command = ["pnpm", "--silent", "with-service", "swift", "test", "--skip-build", "--package-path", copy / PACKAGE, "--filter", tests]
    # Each run leaves its databases behind, and there are hundreds of runs.
    subprocess.run([REPO / "scripts/clear-test-databases.sh"], check=True)
    # Tests that run out of time are cut off anywhere, also inside a character.
    done = subprocess.run(command, cwd=copy / "server/sync", env=environment, capture_output=True, text=True, errors="replace")
    output = re.sub(r"\x1b\[[0-9;]*m", "", done.stdout + done.stderr)
    failed = set(re.findall(r'✘ Test "(.+?)" (?:with \d+ test cases? )?failed after', output))
    if done.returncode != 0 and not failed:
        failed.add("(the tests crashed or ran out of time)")
    return sorted(failed), output


def run_planning_tests(copy: Path) -> tuple[list[str], str]:
    """The same for what reaches the code of planning the day."""
    return run_tests(copy, PLANNING_TESTS)


def run_service_tests(copy: Path) -> tuple[list[str], str]:
    """The same for the service's own tests."""
    done = subprocess.run(["pnpm", "--silent", "test"], cwd=copy / "server/sync", capture_output=True, text=True)
    output = re.sub(r"\x1b\[[0-9;]*m", "", done.stdout + done.stderr)
    failed = set(re.findall(r"✖ (.+) \([\d.]+ms\)", output.partition("failing tests:")[2]))
    if done.returncode != 0 and not failed:
        failed.add("(the tests crashed or ran out of time)")
    return sorted(failed), output


def build(copy: Path) -> str | None:
    """Builds the copy. Gives what the compiler says if it can't."""
    command = ["swift", "build", "--build-tests", "--package-path", copy / PACKAGE]
    done = subprocess.run(command, capture_output=True, text=True)
    return None if done.returncode == 0 else done.stdout + done.stderr


def main() -> None:
    chosen = [int(number) for number in sys.argv[1:]] or list(range(1, len(BREAKS) + 1))
    # Read once, so that work in the repo during a run can't reach the copy.
    sources = {file: (REPO / file).read_text() for _, *edits in BREAKS for file, _, _ in edits}
    for _, *edits in BREAKS:
        broken(edits, sources)
    layer_names = {
        name
        for file in LAYER_TESTS
        for name in re.findall(r'@Test\(\s*"([^"]+)"', (REPO / PACKAGE / "Tests" / file).read_text())
    }

    def suites(number: int) -> list:
        files = [file for file, _, _ in BREAKS[number - 1][1:]]
        if OF_PLANNING.issuperset(files):
            return [run_planning_tests]
        needs_engine = any(file not in OF_THE_LOGIN for file in files)
        return [run_tests] * needs_engine + [run_service_tests] * any(file.startswith("server/") for file in files)

    copies: Queue[Path] = Queue()

    def prepare(copy: Path) -> None:
        copy_repo(copy)
        needed = {run for number in chosen for run in suites(number)}
        if needed - {run_service_tests} and (error := build(copy)):
            raise SystemExit(f"The copy doesn't build:\n{error}")
        for run in needed:
            failed, output = run(copy)
            if failed:
                raise SystemExit(f"The tests fail with every safeguard in place: {failed}\n{output[-4000:]}")
        copies.put(copy)

    def is_noticed(number: int) -> bool:
        what, *edits = BREAKS[number - 1]
        files = broken(edits, sources)
        copy = copies.get()
        for file, text in files.items():
            (copy / file).write_text(text)
        error = build(copy) if suites(number) != [run_service_tests] else None
        results = {} if error else {run: run(copy) for run in suites(number)}
        for file in files:
            (copy / file).write_text(sources[file])
        copies.put(copy)
        if error:
            print(f"NOT TRIED {number}. {what}: it doesn't compile\n{error[-4000:]}", flush=True)
            return False

        noticed_by, names = [], []
        for run in results.keys() & {run_tests, run_planning_tests}:
            failed, output = results[run]
            histories = len(set(re.findall(rf'"{HISTORY}" recorded an issue with 1 argument plan → (.+?) at ', output)))
            plans = len(set(re.findall(rf'"{PLANS}" recorded an issue with 1 argument seed → (\d+) at ', output)))
            layer = [name for name in failed if name in layer_names]
            cases = [name for name in failed if name not in layer_names | {HISTORY, PLANS}]
            noticed_by.append(f"{len(layer)} layer tests, {len(cases)} cases, {histories} of 10 histories, {plans} of 5 of planning")
            names += layer + cases
        if run_service_tests in results:
            failed, _ = results[run_service_tests]
            noticed_by.append(f"{len(failed)} of the service's own tests")
            names += failed
        noticed = any(failed for failed, _ in results.values())
        lines = [f"{'noticed' if noticed else 'NOT NOTICED'} {number}. {what}: {', '.join(noticed_by)}", *names]
        print("\n    ".join(lines), flush=True)
        return noticed

    print(f"Working in {COPIES[0].parent}", flush=True)
    # Another run waits, because it would write in the same copies.
    lock = COPIES[0].with_name("atrium-sync-breaks.lock").open("w")
    fcntl.flock(lock, fcntl.LOCK_EX)
    with ThreadPoolExecutor(len(COPIES)) as pool:
        try:
            list(pool.map(prepare, COPIES[:len(chosen)]))
            unnoticed = [number for number, noticed in zip(chosen, pool.map(is_noticed, chosen)) if not noticed]
        except SystemExit:
            pool.shutdown(cancel_futures=True)
            raise

    print(f"{len(chosen) - len(unnoticed)} of {len(chosen)} were noticed")
    if unnoticed:
        raise SystemExit(f"Not noticed: {unnoticed}")


if __name__ == "__main__":
    main()
