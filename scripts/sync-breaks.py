#!/usr/bin/env python3
"""Takes one safeguard of the sync engine or the sync service out at a time, and checks that the tests notice.

    make test-sync-breaks               all of them, in about 40 minutes
    make test-sync-breaks BREAKS="3 7"  only these

It works in a copy in the system's temporary folder, so the repo never holds a broken line. The copy stays there, about
2 GB with its build, so that the next run starts sooner. Delete it when you're done.

It fails if a safeguard can go without a test failing, or if what it looks for isn't in the source any more. Then find the
safeguard's new place, or take it off the list if the design no longer needs it.
"""

import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
COPY = Path(tempfile.gettempdir()) / "atrium-sync-breaks"
PACKAGE = "Packages/AtriumKit"
SENDING = f"{PACKAGE}/Sources/Persistence/Sending.swift"
RECEIVING = f"{PACKAGE}/Sources/Persistence/Receiving.swift"
STATE = f"{PACKAGE}/Sources/Persistence/SyncState.swift"
ITEM = f"{PACKAGE}/Sources/Persistence/ServiceItem.swift"
LOG = f"{PACKAGE}/Sources/Persistence/ChangeLog.swift"
TRIGGERS = f"{PACKAGE}/Sources/Persistence/MirroredTable+SQL.swift"
BACKUP = f"{PACKAGE}/Sources/Persistence/Backup.swift"
CONVERSATION = f"{PACKAGE}/Sources/Sync/Conversation.swift"
MESSAGES = f"{PACKAGE}/Sources/Sync/Messages.swift"
HTTP = f"{PACKAGE}/Sources/Sync/SyncService.swift"
SYNCHRONIZER = f"{PACKAGE}/Sources/Sync/Synchronizer.swift"
KEPT = f"{PACKAGE}/Sources/Sync/KeptTexts.swift"
SERVICE = "server/sync/src/sync.ts"

DEVICE_IGNORES_UNSEEN = (RECEIVING, "if edits.contains(where: {", "if false, edits.contains(where: {")
HEALS_NOTHING = (RECEIVING, "for edit in edits where edit.state == .sent &&", "for edit in edits where false && edit.state == .sent &&")

# What goes, then each place to change: the file, what's there once, and what takes its place.
BREAKS = [
    # Edits and erases
    ("neither the service nor the device protects unseen edits from an erase",
     (SERVICE, "const ALL_SEEN = `NOT EXISTS", "const ALL_SEEN = `1 OR NOT EXISTS"), DEVICE_IGNORES_UNSEEN),
    ("the device doesn't bring back what an erase missed", DEVICE_IGNORES_UNSEEN),
    ("the service takes edits to an erased item from a device that hadn't heard",
     (SERVICE, "const ITEM_IS_OPEN = `(", "const ITEM_IS_OPEN = `(1 OR ")),
    ("the service keeps no text that lost a conflict", (SERVICE, "WHERE e.time < f.time ON CONFLICT", "WHERE 0 ON CONFLICT")),
    ("the service keeps no text that was replaced unseen", (SERVICE, "WHERE e.time > f.time AND e.base <> f.time", "WHERE 0")),
    ("nobody hears of a text that was kept when its edit came late",
     (SERVICE, "WHERE f.time IS NOT e.time AND ${ITEM_IS_OPEN}", "WHERE (f.time IS NULL OR e.time > f.time) AND ${ITEM_IS_OPEN}")),
    ("the service drops values the eraser never had", (SERVICE, "WHERE f.time IS NOT (", "WHERE 0 AND f.time IS NOT (")),
    ("every unsent edit undoes an erase, as in the prototype",
     (RECEIVING, "return edit.time == seen", "return edit.state == .offeredAgain && edit.time == seen")),
    ("an unsent edit counts as seen if the eraser saw a later one",
     (RECEIVING, "return edit.time == seen", "return edit.time == seen || edit.state == .unsent && edit.time < seen")),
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
    ("an edit can be dated before what it replaces", (LOG, "random: random, replacing: replaced", "random: random, replacing: nil")),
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
    ("a rewound database isn't noticed", (SERVICE, "mark === '' || meta.hasMark", "true")),
    ("after a rewind, an earlier edit counts as seen",
     (RECEIVING, "return edit.time == seen", "return edit.time == seen || edit.state == .offeredAgain && edit.time < seen")),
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
    ("a redirect is followed", (HTTP, ") async -> URLRequest? {\n        nil", ") async -> URLRequest? {\n        request")),
    ("an error counts as an answer", (HTTP, "guard status == 200 else", "guard status > 0 else")),
    ("dates and colors are listed as kept texts",
     (KEPT, "let label = table.label(for: kept.field.column),", 'let label = table.label(for: kept.field.column) ?? Optional(""),')),
    ("a kept text that the owner didn't sign is listed", (KEPT, ") == .signedByOwner,", ") != .cannotTellYet,")),
]  # fmt: skip

TESTS = r"^(SyncTests|PersistenceTests\.(Sending|Receiving)Tests)"
# The tests of one layer, with made-up answers. The other tests in `SyncTests` use the real service.
LAYER_TESTS = ["PersistenceTests/SendingTests.swift", "PersistenceTests/ReceivingTests.swift", "SyncTests/ConversationTests.swift"]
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


def copy_repo() -> None:
    for folder in [PACKAGE, "server/sync"]:
        (COPY / folder).mkdir(parents=True, exist_ok=True)
        subprocess.run(
            ["rsync", "-a", "--delete", "--exclude=.build", "--exclude=.wrangler", f"{REPO / folder}/", COPY / folder], check=True)


def run_tests() -> tuple[list[str], str]:
    """The names of the tests that failed, and everything they printed."""
    environment = os.environ | {"ATRIUM_SYNC_SEEDS": "1-5", "ATRIUM_SYNC_TEST_MINUTES": "10"}
    command = ["pnpm", "--silent", "with-service", "swift", "test", "--skip-build", "--package-path", COPY / PACKAGE, "--filter", TESTS]
    done = subprocess.run(command, cwd=COPY / "server/sync", env=environment, capture_output=True, text=True)
    output = re.sub(r"\x1b\[[0-9;]*m", "", done.stdout + done.stderr)
    failed = set(re.findall(r'✘ Test "(.+?)" (?:with \d+ test cases? )?failed after', output))
    if done.returncode != 0 and not failed:
        failed.add("(the tests crashed or ran out of time)")
    return sorted(failed), output


def build() -> str | None:
    """Builds the copy. Gives what the compiler says if it can't."""
    command = ["swift", "build", "--build-tests", "--package-path", COPY / PACKAGE]
    done = subprocess.run(command, capture_output=True, text=True)
    return None if done.returncode == 0 else done.stdout + done.stderr


def main() -> None:
    chosen = [int(number) for number in sys.argv[1:]] or range(1, len(BREAKS) + 1)
    # Read once, so that work in the repo during a run can't reach the copy.
    sources = {file: (REPO / file).read_text() for _, *edits in BREAKS for file, _, _ in edits}
    for _, *edits in BREAKS:
        broken(edits, sources)
    layer_names = {
        name
        for file in LAYER_TESTS
        for name in re.findall(r'@Test\(\s*"([^"]+)"', (REPO / PACKAGE / "Tests" / file).read_text())
    }

    print(f"Working in {COPY}", flush=True)
    copy_repo()
    if error := build():
        raise SystemExit(f"The copy doesn't build:\n{error}")
    failed, output = run_tests()
    if failed:
        raise SystemExit(f"The tests fail with every safeguard in place: {failed}\n{output[-4000:]}")

    unnoticed: list[int] = []
    for number in chosen:
        what, *edits = BREAKS[number - 1]
        files = broken(edits, sources)
        for file, text in files.items():
            (COPY / file).write_text(text)
        if error := build():
            raise SystemExit(f"{number}. {what}: it doesn't compile\n{error[-4000:]}")
        failed, output = run_tests()
        for file in files:
            (COPY / file).write_text(sources[file])

        histories = len(set(re.findall(rf'"{HISTORY}" recorded an issue with 1 argument plan → (.+?) at ', output)))
        layer = [name for name in failed if name in layer_names]
        cases = [name for name in failed if name not in layer_names and name != HISTORY]
        if not failed:
            unnoticed.append(number)
        print(f"{'noticed' if failed else 'NOT NOTICED'} {number}. {what}: {len(layer)} layer tests, {len(cases)} cases, "
              f"{histories} of 10 histories", flush=True)
        for name in layer + cases:
            print(f"    {name}", flush=True)

    print(f"{len(chosen) - len(unnoticed)} of {len(chosen)} were noticed")
    if unnoticed:
        raise SystemExit(f"Not noticed: {unnoticed}")


if __name__ == "__main__":
    main()
