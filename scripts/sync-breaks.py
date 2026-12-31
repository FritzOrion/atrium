#!/usr/bin/env python3
"""Takes one safeguard of the sync engine or the sync service out at a time, and checks that the tests notice.

    make test-sync-breaks               all of them, in about 40 minutes
    make test-sync-breaks BREAKS="3 7"  only these

A safeguard of the service is checked with the service's own tests too. Those of its login, at the end of the list, need only
them, which takes seconds.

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
TRASH = f"{PACKAGE}/Sources/Persistence/Trash.swift"
CONVERSATION = f"{PACKAGE}/Sources/Sync/Conversation.swift"
MESSAGES = f"{PACKAGE}/Sources/Sync/Messages.swift"
CONNECTION = f"{PACKAGE}/Sources/Sync/ServiceConnection.swift"
SIGNING = f"{PACKAGE}/Sources/Sync/SyncService.swift"
ACCESS = f"{PACKAGE}/Sources/Sync/DeviceAccess.swift"
DEVICE_LOGIN = f"{PACKAGE}/Sources/Persistence/DeviceLogin.swift"
MODEL = f"{PACKAGE}/Sources/Sync/SyncModel.swift"
SCHEDULE = f"{PACKAGE}/Sources/Sync/SyncSchedule.swift"
SYNCHRONIZER = f"{PACKAGE}/Sources/Sync/Synchronizer.swift"
KEPT = f"{PACKAGE}/Sources/Sync/KeptTexts.swift"
SERVICE = "server/sync/src/sync.ts"
DAILY = "server/sync/src/kept.ts"
LOGIN = "server/sync/src/login.ts"
PASSKEY = "server/sync/src/passkey.ts"
KEY_COPY = "server/sync/src/keyCopy.ts"
ROUTES = "server/sync/src/service.ts"
STAND_IN = "server/sync/test/stand-in.ts"
# What only the service's own tests cover.
OF_THE_LOGIN = {LOGIN, PASSKEY, KEY_COPY, ROUTES, STAND_IN}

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
    ("an edit can be dated before what it replaces", (LOG, "random: random(), replacing: replaced", "random: random(), replacing: nil")),
    ("a device gives all its edits the same random digits", (LOG, "random: random(), replacing", "random: 7, replacing")),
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
     (LOG, "random: random(), replacing", "random: 7, replacing"),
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
     (DEVICE_LOGIN, "guard state.login == .signedIn(key) else", "guard case .signedIn = state.login else")),
    ("a sign-out is forgotten at the next start",
     (DEVICE_LOGIN, "try store.save(login)\n                return nil", "if false { try store.save(login) }\n                return nil")),
    ("a sign-out whose answer was lost looks like a removal",
     (DEVICE_LOGIN, "state.leaving == key ? .byOwner : .removed", "false ? .byOwner : .removed")),
    ("a login that can't be read looks like a sign-out",
     (SIGNING, "throw .failed", "throw .signedOut")),
    ("a request that took minutes to arrive blames the clock",
     (CONNECTION, "abs(difference) > ServiceConnection.clockAllowance ?", "abs(difference) >= 0 ?")),
    ("a sign-in whose answer was lost isn't sent again",
     (ACCESS, "catch Refusal.cantConnect {\n            reply = try await connection.post(path, body)",
      "catch Refusal.cantConnect {\n            throw Refusal.cantConnect")),
    ("a challenge that ended isn't replaced", (ACCESS, "for _ in 1...2 where", "for _ in 1...1 where")),
    ("a device forgets which key it tried", (ACCESS, "try login.willTry(key)\n", "")),
    ("a device that got in unheard asks for the passkey again", (ACCESS, "try await isIn(tried) {", "try await isIn(tried), false {")),
    ("a wrong clock hides that a device got in", (ACCESS, "case .clockWrong: return true", "case .clockWrong: return false")),
    ("an answer about another device lets this one in", (ACCESS, ".device == key.id else", '.device != "" else')),
    ("whoever answers for the service can say that a device got in", (ACCESS, "{ $0.id == key.id && $0.isThis }", "{ _ in true }")),
    ("a signed-out device keeps trying to sync", (SCHEDULE, "{ hasKey && !isSignedOut }", "{ hasKey }")),
    ("signing out leaves iOS waiting for a sync that never ends",
     (MODEL, "plan()\n        endWaiting()\n    }\n", "plan()\n    }\n")),
    ("signing in waits for the next check",
     (MODEL, "if !isSignedOut { schedule.ask(at: clock.uptime()) }\n", "")),
    # The login: requests that a device signs
    ("a request's signature isn't checked", (LOGIN, "if (!(await crypto.subtle.verify(ECDSA,", "if (false && !(await crypto.subtle.verify(ECDSA,")),
    ("a signed request is good forever", (LOGIN, "if (Math.abs(now - Number(claim.time)) > CLOCK_ALLOWANCE)", "if (false)")),
    ("a removed device is answered",
     (LOGIN, "SELECT publicKey, seenAt FROM devices WHERE id = ?1 AND removedAt IS NULL", "SELECT publicKey, seenAt FROM devices WHERE id = ?1")),
    ("a stranger's body is read",
     (LOGIN, "  if (!device) throw new Refusal(401, 'signedOut')\n  const body = await readBody(request, MAX_BODY)\n",
      "  const body = await readBody(request, MAX_BODY)\n  if (!device) throw new Refusal(401, 'signedOut')\n")),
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
    # The login: setup codes, removed devices and the locked copy
    ("a setup code works twice", (LOGIN, "usedBy IS NULL AND until", "until")),
    ("a setup code never ends", (LOGIN, " AND until >= ?2", "")),
    ("an old setup still counts once its passkey was replaced",
     (LOGIN, "EXISTS (SELECT 1 FROM passkey WHERE id = ?3 AND publicKey = ?4)", "?3 <> ?4")),
    ("a removed device comes back by signing in again",
     (LOGIN, "AND publicKey = ?6 ON CONFLICT DO NOTHING", "AND publicKey = ?6 ON CONFLICT DO UPDATE SET removedAt = NULL")),
    ("a removed device uses up a setup code",
     (LOGIN, "\n  AND NOT EXISTS (SELECT 1 FROM devices WHERE id = ?3 AND removedAt IS NOT NULL)`", "`")),
    ("a key that can't check a signature is stored",
     (LOGIN, "await publicKey(key).catch(() => { throw new Refusal(400, 'badKey') })", "")),
    ("a device replaces a locked copy it hadn't seen", (KEY_COPY, "WHERE (SELECT text FROM keyCopy) IS ?3", "WHERE ?3 IS ?3")),
    ("setup codes that ended stay", (ROUTES, "await tidyCodes(login, now)", "")),
    # The login: what's online
    ("a stranger can send as much as a device", (ROUTES, "readBody(request, MAX_OPEN_BODY)", "readBody(request, 1_900_000)")),
    ("the service answers without knowing its host and app",
     (ROUTES, "throw new Refusal(503, 'notReady')", "return { host: 'sync.example.com', app: 'ABCDE12345.com.example.atrium' }")),
    ("what runs without a sign-in would answer online",
     (STAND_IN, " && ['localhost', '127.0.0.1'].includes(new URL(request.url).hostname)", "")),
]  # fmt: skip

TESTS = r"^(SyncTests|PersistenceTests\.(Sending|Receiving|Trash|MirrorEdit)Tests)"
# The tests of one layer, with made-up answers. The other tests in `SyncTests` use the real service.
LAYER_TESTS = [f"PersistenceTests/{name}Tests.swift" for name in ("Sending", "Receiving", "Trash", "MirrorEdit")] + [
    "SyncTests/ConversationTests.swift", "SyncTests/RefusalTests.swift"]
HISTORY = "Every device ends with the same items, and nothing the owner typed is lost"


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


def run_tests(copy: Path) -> tuple[list[str], str]:
    """The names of the tests that failed, and everything they printed."""
    environment = os.environ | {"ATRIUM_SYNC_SEEDS": "1-5", "ATRIUM_SYNC_TEST_MINUTES": "10"}
    command = ["pnpm", "--silent", "with-service", "swift", "test", "--skip-build", "--package-path", copy / PACKAGE, "--filter", TESTS]
    done = subprocess.run(command, cwd=copy / "server/sync", env=environment, capture_output=True, text=True)
    output = re.sub(r"\x1b\[[0-9;]*m", "", done.stdout + done.stderr)
    failed = set(re.findall(r'✘ Test "(.+?)" (?:with \d+ test cases? )?failed after', output))
    if done.returncode != 0 and not failed:
        failed.add("(the tests crashed or ran out of time)")
    return sorted(failed), output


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
        needs_engine = any(file not in OF_THE_LOGIN for file in files)
        return [run_tests] * needs_engine + [run_service_tests] * any(file.startswith("server/") for file in files)

    copies: Queue[Path] = Queue()

    def prepare(copy: Path) -> None:
        copy_repo(copy)
        needed = {run for number in chosen for run in suites(number)}
        if run_tests in needed and (error := build(copy)):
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
        if run_tests in suites(number) and (error := build(copy)):
            raise SystemExit(f"{number}. {what}: it doesn't compile\n{error[-4000:]}")
        results = {run: run(copy) for run in suites(number)}
        for file in files:
            (copy / file).write_text(sources[file])
        copies.put(copy)

        noticed_by, names = [], []
        if run_tests in results:
            failed, output = results[run_tests]
            histories = len(set(re.findall(rf'"{HISTORY}" recorded an issue with 1 argument plan → (.+?) at ', output)))
            layer = [name for name in failed if name in layer_names]
            cases = [name for name in failed if name not in layer_names and name != HISTORY]
            noticed_by.append(f"{len(layer)} layer tests, {len(cases)} cases, {histories} of 10 histories")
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
