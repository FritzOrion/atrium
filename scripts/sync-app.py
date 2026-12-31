#!/usr/bin/env python3
"""Runs the sync test app on this Mac, an iPhone simulator and an iPad simulator, with the real sync service beside them.

    make sync-test-app    opens the three copies, to try sync by hand with made-up notes
    make test-sync-app    drives three copies with throwaway data, and proves that they end up the same

Everything stays on this Mac. By hand, the service's database stays in build/sync-test-app/ and each copy keeps its own notes,
so the next run goes on with the same data.

The proof writes commands in a folder that each copy reads (Driver.swift), and compares what the copies say they hold. It
exits with 0 if they pass and 1 if they don't. It exits with 2 if it can't tell, because another app came in front of the Mac
copy, which then checks for changes every 30 seconds instead of 5.
"""

import argparse
import contextlib
import fcntl
import json
import os
import re
import select
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
import urllib.request
import uuid
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
SERVICE = REPO / "server/sync"
BUILD = REPO / "build/SyncTest"
DATA = REPO / "build/sync-test-app"
APP = "Atrium Sync Test"
# The copies look for the service here when a person opens them (SyncTestCopy.swift).
PORT = 8790

# The pass marks of the sync plan's step S6.
MOST_SECONDS_TO_MATCH = 10
# What it takes at worst (SyncSchedule.swift), if all three are in front: a copy that just failed tries again after 2 seconds,
# and one that checked just before that hears of its changes 5 seconds later. Each sync takes about a quarter of a second here.
WORST_SECONDS_TO_MATCH = 2 + 5 + 2 * 0.25
MOST_MILLISECONDS_STALLED = 250
ARRIVING = 5_000


class Failure(Exception):
    """A copy didn't do what it must."""


class CannotTell(Exception):
    """The Mac copy wasn't in front, so its slowness says nothing."""


def run(*command, cwd=REPO, limit=180):
    name = f"“{' '.join(str(part) for part in command[:4])} …”"
    try:
        result = subprocess.run(
            [str(part) for part in command], cwd=cwd, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=limit)
    except subprocess.TimeoutExpired:
        raise Failure(f"{name} took more than {limit} seconds") from None
    if result.returncode:
        raise Failure(f"{name} failed:\n{(result.stdout + result.stderr)[-2000:]}")
    return result.stdout


def wait(seconds, until, otherwise, every=0.05, error=Failure):
    """Waits until `until()` gives something true, and returns that."""
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        if answer := until():
            return answer
        time.sleep(every)
    raise error(otherwise)


class Service:
    """The sync service, on Cloudflare's own runtime on this Mac. Only `pnpm wrangler` runs it (server/sync/README.md)."""

    def __init__(self, folder, port):
        self.folder, self.port, self.process = folder, port, None
        self.log = folder / "service.log"
        folder.mkdir(parents=True, exist_ok=True)
        for database, schema in (("DB", "schema.sql"), ("LOGIN", "schema-login.sql")):
            run("pnpm", "wrangler", "d1", "execute", database, "--local", "--persist-to", folder, "--file", schema, cwd=SERVICE)

    def start(self):
        with self.log.open("a") as log:
            self.process = subprocess.Popen(
                # The copies don't sign in, so this isn't what `wrangler.toml` deploys but a worker that signs for them.
                ["pnpm", "wrangler", "dev", "test/local.ts", "--port", str(self.port), "--persist-to", str(self.folder),
                 "--var", "ATRIUM_LOCAL_ONLY:yes"],
                cwd=SERVICE, stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
        wait(60, self.answers, f"The service didn't start. Its log is {self.log}")

    def answers(self):
        if self.process.poll() is not None:
            raise Failure(f"The service ended by itself. Its log is {self.log}")
        body = json.dumps({"epoch": "", "mark": "", "since": 0}).encode()
        request = urllib.request.Request(
            f"http://localhost:{self.port}/v1/sync", body, {"content-type": "application/json"})
        with contextlib.suppress(OSError):
            return urllib.request.urlopen(request, timeout=5).status == 200

    def stop(self):
        """Ends Wrangler and what it started, which have a process group of their own."""
        if not self.process:
            return
        for sign in (signal.SIGTERM, signal.SIGKILL):
            with contextlib.suppress(ProcessLookupError, PermissionError):
                os.killpg(self.process.pid, sign)
            with contextlib.suppress(subprocess.TimeoutExpired):
                self.process.wait(10)
        self.process = None


class Copy:
    """One copy of the app. With a folder, the script drives it. Without one, a person does."""

    def __init__(self, name):
        self.name, self.pid, self.folder, self.number = name, None, None, 0

    def start(self, folder=None, port=None):
        self.folder = folder
        # macOS would otherwise put back the windows of a copy that didn't quit by itself.
        arguments = ["-ApplePersistenceIgnoreState", "YES"]
        if folder:
            folder.mkdir()
            arguments += ["-SyncTestFolder", str(folder), "-SyncTestPort", str(port)]
        self.pid = self.launch(arguments)

    def is_running(self):
        try:
            # Signal 0 only asks whether the process is there.
            os.kill(self.pid, 0)
            return True
        except ProcessLookupError:
            return False

    def begin(self, command, **values):
        """Gives the copy a command, and returns its number."""
        self.number += 1
        file = self.folder / f"{self.number}.command.json"
        file.with_suffix(".part").write_text(json.dumps({command: values}))
        file.with_suffix(".part").rename(file)
        return self.number, command

    def end(self, begun, limit=20):
        """Waits for what a command came to."""
        number, command = begun
        file = self.folder / f"{number}.answer.json"

        def answer():
            if file.exists():
                return file.read_text()
            if not self.is_running():
                raise Failure(f"{self.name}: the copy quit during “{command}”")

        answer = json.loads(wait(limit, answer, f"{self.name}: no answer to “{command}” in {limit} seconds", every=0.02))
        if "error" in answer:
            raise Failure(f"{self.name}: “{command}” failed: {answer['error']}")
        return answer

    def do(self, command, **values):
        return self.end(self.begin(command, **values))

    def look(self):
        return self.do("look")["report"]


class Mac(Copy):
    def __init__(self):
        super().__init__("Mac")
        self.process = None

    def launch(self, arguments):
        binary = BUILD / f"mac/Build/Products/Release/{APP}.app/Contents/MacOS/{APP}"
        self.process = subprocess.Popen(
            [binary, *arguments], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            start_new_session=True)
        return self.process.pid

    def is_running(self):
        return self.process.poll() is None

    def stop(self):
        if not self.process:
            return
        for end in (self.process.terminate, self.process.kill):
            end()
            with contextlib.suppress(subprocess.TimeoutExpired):
                self.process.wait(10)
        self.process = None


class Simulator(Copy):
    def __init__(self, name, model):
        super().__init__(name)
        self.app = BUILD / f"simulator/Build/Products/Release-iphonesimulator/{APP}.app"
        self.bundle = run("plutil", "-extract", "CFBundleIdentifier", "raw", self.app / "Info.plist").strip()
        found = [
            ([int(part) for part in re.findall(r"\d+", runtime)], device)
            for runtime, devices in json.loads(run("xcrun", "simctl", "list", "devices", "available", "-j"))["devices"].items()
            if "iOS" in runtime for device in devices if device["name"] == model
        ]
        if not found:
            raise Failure(f"There's no {model} simulator. Add one in Xcode › Window › Devices and Simulators.")
        device = max(found, key=lambda one: one[0])[1]
        self.udid, self.was_booted = device["udid"], device["state"] == "Booted"

    def launch(self, arguments):
        run("xcrun", "simctl", "bootstatus", self.udid, "-b", limit=300)
        run("xcrun", "simctl", "install", self.udid, self.app)
        launched = run("xcrun", "simctl", "launch", "--terminate-running-process", self.udid, self.bundle, *arguments)
        return int(launched.rsplit(":", 1)[1])

    def stop(self):
        # Even with no process ID yet, because Ctrl-C may have come between the launch and its answer.
        with contextlib.suppress(Failure):
            run("xcrun", "simctl", "terminate", self.udid, self.bundle, limit=30)

    def shut_down(self):
        """Leaves the simulator as it was."""
        if not self.was_booted:
            with contextlib.suppress(Failure):
                run("xcrun", "simctl", "shutdown", self.udid, limit=60)


class Proof:
    """Does things on the copies, and knows what all of them must hold after that."""

    def __init__(self, copies, service):
        self.copies, self.service = copies, service
        self.mac, self.iphone, self.ipad = copies
        # What each item must hold, by ID, and the texts that lost to another device's.
        self.items, self.lost = {}, []

    # What a person could do

    def add_list(self, copy, title):
        id = str(uuid.uuid4()).upper()
        copy.do("addList", id=id, title=title)
        self.items[id] = dict(table="lists", title=title, text="", list=None, trashed=False)
        return id

    def add_note(self, copy, title, list=None):
        id = str(uuid.uuid4()).upper()
        text = f"Written on the {copy.name}"
        copy.do("addNote", id=id, title=title, text=text, **({"list": list} if list else {}))
        self.items[id] = dict(table="notes", title=title, text=text, list=list, trashed=False)
        return id

    def write(self, copy, id, text, column="text"):
        copy.do("type", item=self.address(id), column={"text": "body"}.get(column, column), text=text)
        self.items[id][column] = text

    def trash(self, copy, id):
        copy.do("trash", item=self.address(id))
        self.items[id]["trashed"] = True

    def put_back(self, copy, id):
        copy.do("putBack", item=self.address(id))
        self.items[id]["trashed"] = False

    def erase(self, copy, id):
        """Moves an item to the trash and erases it there."""
        self.trash(copy, id)
        copy.do("erase", item=self.address(id))
        del self.items[id]

    def address(self, id):
        return {"table": self.items[id]["table"], "id": id}

    # What the copies hold

    def differences(self, copy, report):
        """What keeps a copy from being done, in words."""
        name = copy.name
        if report["unsent"]:
            yield f"{name}: {report['unsent']} items have changes to send ({report['status']})"
        if report["waiting"]:
            yield f"{name}: {report['waiting']} items wait to be opened"
        held = {item["id"]: item for item in report["items"]}
        for id in held.keys() - self.items.keys():
            yield f"{name}: still has “{held[id]['title']}”, which was erased"
        for id, expected in self.items.items():
            if id not in held:
                yield f"{name}: doesn't have “{expected['title']}”"
                continue
            of_list = self.items.get(expected["list"])
            is_hidden = expected["trashed"] or of_list is not None and of_list["trashed"]
            item = held[id]
            actual = {key: item.get(key) for key in expected} | {"trashed": "trashed" in item, "isVisible": item["isVisible"]}
            for key, value in (expected | {"isVisible": not is_hidden}).items():
                if actual[key] != value:
                    yield f"{name}: “{expected['title']}” has {key} {actual[key]!r}, not {value!r}"
        for text in self.lost:
            if text not in report.get("kept", []):
                yield f"{name}: “{text}” isn't among the kept texts"

    def time_to_match(self, limit=100, times_behind=None):
        """Waits until all copies hold what they must, and says how long that took.

        With `times_behind`, the Mac copy must stay in front meanwhile. Otherwise there's time for it to check every 30 seconds.
        """
        since, took = time.monotonic(), {}
        while True:
            left = []
            for copy in self.copies:
                report = copy.look()
                now = time.monotonic() - since
                if different := list(self.differences(copy, report)):
                    took[copy] = None
                    left += different
                elif took.get(copy) is None:
                    took[copy] = now
                if copy is self.mac:
                    front = (report["timesBehind"], report["isInFront"])
            each = ", ".join(f"{copy.name} {seconds:.1f}" for copy, seconds in took.items() if seconds is not None)
            if not left and max(took.values()) <= limit:
                return f"{max(took.values()):.1f} s ({each})"
            if now > limit:
                if times_behind is not None and front != (times_behind, True):
                    raise CannotTell("The copies didn't match in time, but another app was in front of the Mac copy.")
                raise Failure(
                    f"After {limit} seconds, the copies weren't the same. Done so far, in seconds: {each or 'none'}.\n  "
                    + "\n  ".join(left[:20]))
            time.sleep(0.1)

    def bring_mac_to_front(self):
        """Shows the Mac copy in front of other apps, and gives how often it has gone behind one so far."""
        self.mac.do("comeToFront")
        seen = wait(
            10, lambda: (report := self.mac.look())["isInFront"] and report, "The Mac copy's window doesn't come to the front.",
            error=CannotTell)
        return seen["timesBehind"]

    # The proof

    def online(self):
        """Everything a person can do, with the service there. Each copy works on what the one before it made."""
        self.lists = [self.add_list(copy, f"List of the {copy.name}") for copy in self.copies]
        self.edited, self.trashed, self.returned, self.erased, self.erased_later = (
            [self.add_note(copy, f"{title} ({copy.name})", list) for copy, list in zip(self.copies, self.lists)]
            for title in ("Edit me", "Trash me", "Put me back", "Erase me", "Erase me later"))
        self.contested, self.shared, self.edited_then_erased, self.erased_then_edited, self.erased_twice = (
            self.add_note(self.mac, title)
            for title in ("One text on all three", "A title and a text", "Edited, then erased", "Erased, then edited",
                          "Erased on two"))
        print(f"Made on each copy. All three were the same after {self.time_to_match()}.")
        for copy, edited, returned, erased, erased_later in zip(
                self.copies, turned(self.edited), turned(self.returned), turned(self.erased), turned(self.erased_later)):
            self.write(copy, edited, f"Edited on the {copy.name}")
            self.trash(copy, returned)
            self.trash(copy, erased_later)
            self.erase(copy, erased)
        print(f"Edited, trashed and erased on each. The same after {self.time_to_match()}.")

    def offline(self):
        """The same without the service, with changes that get in each other's way."""
        mac, iphone, ipad = self.copies
        self.service.stop()
        failures = [copy.look()["failedConnections"] for copy in self.copies]
        for copy, edited, trashed, returned, erased in zip(
                self.copies, turned(self.edited), turned(self.trashed), self.returned, self.erased_later):
            self.add_note(copy, f"New without a connection ({copy.name})", self.lists[0])
            self.write(copy, edited, f"Edited without a connection on the {copy.name}")
            self.trash(copy, trashed)
            self.put_back(copy, returned)
            self.erase(copy, erased)

        # One text on all three devices: the last one shows, and the others are kept.
        for copy in (ipad, mac, iphone):
            self.write(copy, self.contested, f"The same text, written on the {copy.name}")
            self.lost.append(self.items[self.contested]["text"])
        self.lost.pop()
        # A title and a text of one note: both show.
        self.write(mac, self.shared, "The Mac's title", column="title")
        self.write(iphone, self.shared, "The iPhone's text")
        # An erase takes nothing that its author hadn't seen, whichever came first.
        self.write(ipad, self.edited_then_erased, "Written before the erase")
        self.erase_unseen(iphone, self.edited_then_erased)
        self.erase_unseen(mac, self.erased_then_edited)
        self.write(ipad, self.erased_then_edited, "Written after the erase")
        # Erased on two devices.
        self.erase_unseen(mac, self.erased_twice)
        self.erase(ipad, self.erased_twice)
        # A note added to a list that another device moves to the trash is hidden with it.
        self.trash(iphone, self.lists[1])
        self.add_note(ipad, "Added to a list in the trash", self.lists[1])

        for copy, before in zip(self.copies, failures):
            wait(120, lambda: copy.look()["failedConnections"] >= before + 3,
                 f"{copy.name}: it didn't try to reach the service three times in two minutes", every=0.5)
        print("Then the service stopped. Each copy made changes, and failed to reach it at least three times.")
        times_behind = self.bring_mac_to_front()
        self.service.start()
        took = self.time_to_match(MOST_SECONDS_TO_MATCH, times_behind)
        print(f"The service came back. All three were the same after {took}, with every text that lost kept on each.\n"
              f"  It should take {WORST_SECONDS_TO_MATCH} s at worst, and may take {MOST_SECONDS_TO_MATCH}.")

    def erase_unseen(self, copy, id):
        """Erases an item that another copy goes on changing."""
        item = dict(self.items[id])
        self.erase(copy, id)
        self.items[id] = item

    def arriving(self):
        """5,000 notes arrive while the list of notes shows."""
        watched = self.mac, self.ipad
        for copy in watched:
            seen = copy.do("calibrate", milliseconds=300)["waits"]["longest"]
            if not 290 <= seen <= 400:
                raise Failure(f"{copy.name}: the meter made {seen:.0f} ms of a stall of 300 ms, so it can't measure")
        self.bring_mac_to_front()
        now = sum(item["isVisible"] and item["table"] == "notes" for item in self.mac.look()["items"])
        for copy in watched:
            waits = copy.end(copy.begin("measure", rows=now, seconds=20), limit=30)["waits"]
            print(f"{copy.name}: at rest, its main thread answered within {waits['longest']:.0f} ms.")
        measuring = [(copy, copy.begin("measure", rows=now + ARRIVING, seconds=240)) for copy in watched]
        self.iphone.do("addNotes", count=ARRIVING)
        longest = {}
        for copy, begun in measuring:
            answer = copy.end(begun, limit=260)
            waits, shown = answer["waits"], answer["list"]
            longest[copy] = waits["longest"]
            print(
                f"{copy.name}: while {ARRIVING:,} notes arrived, its main thread took {waits['longest']:.0f} ms at most to"
                f" answer. Of {waits['count']:,} answers, {waits['over50']} took over 50 ms and {waits['over100']} over 100 ms.\n"
                f"  Its list went from {shown['counts'][0]:,} to {shown['counts'][-1]:,} notes in {len(shown['counts']) - 1}"
                f" updates, and drew {shown['rowsDrawn']} rows.")
            if not shown["wasOnScreen"]:
                raise CannotTell(f"{copy.name}: its list wasn't in front all the time, so this measured too little.")
        # Whatever the iPhone sent must be on the others.
        self.items = {
            item["id"]: dict(
                table=item["table"], title=item["title"], text=item["text"], list=item.get("list"), trashed="trashed" in item)
            for item in self.iphone.look()["items"]
        }
        print(f"All three held the same {len(self.items):,} items after {self.time_to_match()} more.")
        if longest[self.mac] > MOST_MILLISECONDS_STALLED:
            raise Failure(f"Mac: its main thread stalled for more than {MOST_MILLISECONDS_STALLED} ms")


def turned(ids):
    """For each copy, what the one before it made."""
    return ids[-1:] + ids[:-1]


def prove(copies):
    if re.search(r"CGSSessionScreenIsLocked</key>\s*<true/>", run("ioreg", "-n", "Root", "-d1", "-a")):
        raise CannotTell("The Mac is locked, so no window shows.")
    folder = Path(tempfile.mkdtemp(prefix="atrium-sync-app-"))
    with socket.socket() as free:
        free.bind(("localhost", 0))
        port = free.getsockname()[1]
    keeps_folder = False
    service = Service(folder / "service", port)
    try:
        service.start()
        # The Mac last, so it ends up in front.
        for copy in reversed(copies):
            copy.start(folder / copy.name, port)
        for copy in copies:
            wait(60, lambda: copy.look()["status"] == "upToDate", f"{copy.name}: it didn't reach the service in a minute")
        proof = Proof(copies, service)
        proof.online()
        proof.offline()
        proof.arriving()
    except (Failure, CannotTell):
        print(f"\nThe commands, the answers and the databases stay in {folder}", file=sys.stderr)
        keeps_folder = True
        raise
    finally:
        leave(service, copies)
        for copy in copies[1:]:
            copy.shut_down()
        if not keeps_folder:
            shutil.rmtree(folder, ignore_errors=True)
    print("Passed.")


BY_HAND = f"""
“{APP}” is open on this Mac, an iPhone simulator and an iPad simulator. Xcode's Device Hub shows the simulators.
Everything in the app is made up.

  1. Add a note on one of them, and write something. It shows on the other two within seconds.
     The Mac copy looks every 5 seconds while it's in front, and every 30 behind another app, so click it.
  2. Press Return here. The service stops, as if the connection were gone. Change, trash and erase notes on all three, and
     write in the same note on two of them. Press Return again, and all three end up the same.
  3. Settings › Sync shows how sync stands, and the texts that another device replaced.

Press Ctrl-C here to stop. The three copies close, and keep their notes for the next time.
"""


def try_by_hand(copies):
    with socket.socket() as other:
        if other.connect_ex(("localhost", PORT)) == 0:
            raise Failure(f"Something else uses port {PORT} on this Mac. Stop it first.")
    service = Service(DATA / "service", PORT)
    try:
        service.start()
        run("open", "-a", Path(os.environ["DEVELOPER_DIR"]).parent / "Applications/DeviceHub.app")
        for copy in reversed(copies):
            copy.start()
        print(BY_HAND)
        listens = sys.stdin.isatty()
        while True:
            if listens and select.select([sys.stdin], [], [], 1)[0]:
                listens = bool(sys.stdin.readline())
                if service.process:
                    service.stop()
                    print("The service stopped, as if the connection were gone. Press Return to start it again.")
                else:
                    service.start()
                    print("The service is back. Press Return to stop it again.")
            elif not listens:
                time.sleep(1)
            if service.process and service.process.poll() is not None:
                raise Failure(f"The service ended by itself. Its log is {service.log}")
    except KeyboardInterrupt:
        print("\nStopped. The notes stay for the next time.")
    finally:
        leave(service, copies)


def leave(service, copies):
    """Ends everything that this script started, and nothing interrupts that."""
    for sign in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(sign, signal.SIG_IGN)
    for copy in copies:
        copy.stop()
    service.stop()


def interrupt(*_):
    raise KeyboardInterrupt


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("what", choices=("try", "prove"))
    parser.add_argument("--iphone", default="iPhone 18 Pro")
    parser.add_argument("--ipad", default="iPad Pro 13-inch (M5)")
    options = parser.parse_args()
    os.environ.setdefault("DEVELOPER_DIR", "/Applications/Xcode.app/Contents/Developer")
    sys.stdout.reconfigure(line_buffering=True)
    # SIGINT too: a script started in the background would otherwise ignore Ctrl-C.
    for sign in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(sign, interrupt)
    DATA.mkdir(parents=True, exist_ok=True)
    with (DATA / "lock").open("w") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise Failure("The test app already runs from another terminal. Stop that first.") from None
        copies = [Mac(), Simulator("iPhone", options.iphone), Simulator("iPad", options.ipad)]
        (try_by_hand if options.what == "try" else prove)(copies)


if __name__ == "__main__":
    try:
        main()
    except Failure as failure:
        print(f"\nFailed. {failure}", file=sys.stderr)
        sys.exit(1)
    except CannotTell as reason:
        print(f"\nCan't tell. {reason} Leave the Mac alone while this runs, and try again.", file=sys.stderr)
        sys.exit(2)
    except KeyboardInterrupt:
        sys.exit("\nStopped.")
