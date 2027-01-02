# Atrium's sync service

It passes sealed changes between the owner's devices, through a Cloudflare Worker and a D1 database ([ADR 0024](../../docs/decisions/0024-sync-through-cloudflare-d1.md)). It decides which edit wins and can't read any of them.

**It answers only the owner's own devices.** A device signs in once with a passkey, and then signs every request with a key of its own. The login keeps its tables in a second D1 database, so putting the owner's data back in time never brings back a removed device. Never put the login's database back in time.

**It isn't online yet.** So far it has only run on this Mac, and the [commands that put it online](#put-it-online) are ready.

## Run it
You need Node 24 and pnpm.

| Command | What it does |
|---|---|
| `make test-sync-service` | Installs what the lockfile lists, then checks the types and runs the tests on Cloudflare's own runtime. |
| `make test-sync` | Runs the sync engine's tests against this service. |
| `make sync-test-app` | Runs this service at `http://localhost:8790` with three copies of the sync test app beside it, to try sync by hand. Its database stays in `build/sync-test-app/`. |
| `make test-sync-app` | Runs three copies of the sync test app against this service, stops it for a while, and checks that they end up the same. |
| `pnpm with-service …` | Runs any command with the service beside it, on a free port, for as long as the command runs (`test/run-with-service.ts`). |
| `pnpm dev` | Runs the service at `http://localhost:8787`, with its databases in `.wrangler/`. Delete that folder to start over. |
| `pnpm wrangler …` | Runs any other Wrangler command. Wrangler is Cloudflare's developer tool. |

Always run Wrangler through these commands. They read `local.env`, which keeps it from sending usage figures, looking for updates, and asking Cloudflare where this Mac is.

**Programs on this Mac don't sign in.** `pnpm dev`, `make sync-test-app` and `make test-sync` run a worker in `test/` that signs each request for them, as a made-up device (`test/stand-in.ts`). It answers only at localhost, and only if `ATRIUM_LOCAL_ONLY` is `yes`. The service itself has no way around its login, so none can be deployed by mistake.

| File | What it holds |
|---|---|
| `schema.sql` | The owner's data: the tables, and what each is for |
| `schema-login.sql` | The same for the login's database |
| `src/service.ts` | The routes and who may use each, errors and the log |
| `src/request.ts` | Every rule for what a device may send, and the limits |
| `src/login.ts` | Setup codes, sign-ins, signed requests and the list of devices |
| `src/passkey.ts` | The check of a passkey, with [SimpleWebAuthn](https://simplewebauthn.dev) |
| `src/keyCopy.ts` | The locked copies of the owner's keys |
| `src/sync.ts` | Edits, erases, pages and rewinds |
| `src/kept.ts` | Text that lost a conflict, and the daily job that clears it |
| `tools/` | The commands for the service that's online: the deploy, the check from outside and setup codes |

**Two settings** say who the login is for. Without both, the service answers everything with 503 `notReady`. `make sync-deploy` takes them from the app's build settings.

| Setting | What it is | Example |
|---|---|---|
| `ATRIUM_SYNC_HOST` | The host that devices reach. The passkey belongs to it. | `sync.example.com` |
| `ATRIUM_APP_ID` | The app that may use the passkey: a team ID and a bundle ID. | `ABCDE12345.com.example.atrium` |

## The contract
Every route but Apple's takes a `POST` with `content-type: application/json`, and answers with JSON.

| Route | Who may ask |
|---|---|
| `GET /.well-known/apple-app-site-association` | Anyone. Apple reads it to learn which app may use the host's passkeys. |
| `POST /v1/challenge`, `/v1/set-up`, `/v1/sign-in` | Anyone. This is how a device gets in. |
| `POST /v1/sync`, `/v1/kept`, `/v1/devices`, `/v1/key-copy` | Only a device that's signed in, which signs each request. |

In this section, base64url has no padding, hex is lowercase, and texts "on a line each" are joined by one line feed, with none at the end.

### Getting in
1. **A setup code** is 16 random characters, the letters and digits of a [recovery code](../../docs/privacy/encryption-format.md), sent in capitals with no spaces or hyphens. It's made by adding its SHA-256, in hex, and the time it ends to `setupCodes`, which takes the owner's Cloudflare login. One device can use it, until it ends.
2. **The first device** sends it to `/v1/set-up` with a new passkey.
3. **Every other device** signs in at `/v1/sign-in` with that passkey, which iCloud Keychain brings to it.

Each device first makes a P-256 key of its own, which never leaves it. It keeps that key until the service says that it was removed, so a device is listed once, whatever answers get lost.

**`POST /v1/challenge`** comes first, with the device's ID: `{ "device": "<ID>" }`, and with the setup code before a set-up: `{ "device": "<ID>", "code": "…" }`. It uses nothing up. The answer is one of these:

| Answer | When | What the device does |
|---|---|---|
| `{ "challenge": "…", "passkey": "…" }` | It isn't in yet | Has the passkey with that ID sign, within 5 minutes |
| `{ "challenge": "…" }` | It sent a good code, and that hasn't done its work there yet | Makes a passkey, which signs within 5 minutes |
| `{ "done": true }` | It's in already, and never heard so. With a code, only if that code did its work there. | Nothing more. It's in. |
| 403 `wrongCode` | The code isn't good | Says so, and shows no sheet, so the owner makes no passkey for nothing |
| 409 `notSetUp` | It sent no code, and there's no passkey yet | Offers the setup code |
| 401 `signedOut` | Its key was removed | Makes a new key, and asks again |

**A code did its work** if it made the passkey that counts, on this device. The service keeps that code until another one replaces the passkey.

**The passkey signs the device's key.** The challenge to give Apple's sheet is the SHA-256 of these, on a line each: `atrium-sign-in-v1`, the service's challenge, the device's public key as sent, and its kind. So what the passkey signed is only good for that device. Ask the sheet for the host as the relying party, the algorithm ES256, no attestation, and user verification.

**`POST /v1/set-up`** makes the owner's passkey and signs the device in:
```json
{ "challenge": "…", "code": "…", "device": { "key": "…", "kind": "mac" },
  "passkey": { "id": "…", "clientData": "…", "attestation": "…" } }
```
**`POST /v1/sign-in`** signs in a device with that passkey:
```json
{ "challenge": "…", "device": { "key": "…", "kind": "iphone" },
  "passkey": { "id": "…", "clientData": "…", "authenticatorData": "…", "signature": "…" } }
```
- `key` is the public key: base64url of the 65 bytes that CryptoKit calls `x963Representation`. `kind` is `mac`, `iphone` or `ipad`. The device's name isn't sent, because it often holds its owner's.
- The parts of `passkey` are what Apple's sheet gave, in base64url.
- Both answer `{ "device": "<ID>" }`. The ID is the SHA-256 of the key's 65 bytes, in hex.
- **If the answer never came, send the same request again.** It gets the same answer, and changes nothing.
- **One passkey counts at a time.** Another setup code replaces it, for an owner who lost it or fears that someone has it. Devices that are signed in stay so.
- **Give every new passkey a random user ID.** iCloud Keychain keeps one passkey for each user ID at a host, so it then keeps them all. Whichever set-up arrives last makes the passkey that counts, and the owner has it.
- **The same device can use its code again** until the code ends or the device is removed, such as when Apple's sheet made a passkey but the request never arrived. No other device can.
- **A removed device's key never works again.** To sign in again, the device makes a new one.

### Signing a request
```
Authorization: Atrium <device ID>.<time>.<signature>
```
- `time` is the device's clock, in 13 digits of milliseconds since 1970.
- `signature` is ECDSA with SHA-256, as base64url of the 64 bytes that CryptoKit calls `rawRepresentation`. It signs these, on a line each: `atrium-request-v1`, the service's host, the path, the time, and the SHA-256 of the body's bytes in hex.
- **A request is good until its time is 10 minutes from the service's clock.** Until then it can be sent again. Everything a device can ask is safe to repeat, so the service keeps no list of what it has seen.
- **The service checks in this order:** the header, the device, the size, the signature, the time, and then what the request says. It never reads the body of a device it doesn't know.
- **The time that counts is when the whole request has arrived,** for a setup code and a challenge too. If the body took over a tenth of a second, the service looks the device up again. So nobody gains anything by holding a request open, such as a device that's removed meanwhile.

### `POST /v1/devices`
`{}` lists the devices that are signed in, in the order they signed in. `{ "remove": "<ID>" }` removes one before that. A device can remove itself, to sign out. The service remembers which device removed it. The answer to a sign-out can be lost, and the device then hears later that it was itself.
```json
{ "devices": [{ "id": "…", "kind": "mac", "signedInAt": 1798000000000, "seenAt": 1798000000000, "isThis": true }] }
```
`seenAt` can be up to 10 minutes behind, so that most requests write nothing.

### `POST /v1/key-copy`
The copies of the owner's keys that only a recovery code opens. There's usually one. `{}` asks for them, and this changes them first:
```json
{ "put": [{ "text": "hqr1.…", "madeAt": 1798000000000, "replaces": "", "signature": "as1.…" }],
  "remove": [{ "text": "hqr1.…", "madeAt": 1797000000000, "replaces": "", "signature": "as1.…" }] }
```
- **A copy is here once for each key that signed it.** Each of these rows stands for itself: one that differs in any of the four parts is another row.
- `madeAt` is when the recovery code was made, in milliseconds since 1970.
- `replaces` names the copies that the code was made to replace. It's `""` for the first code, and one space parts two names. A copy's name is the first 32 hex digits of its text's SHA-256.
- `signature` shows that the copy, its date and `replaces` come from a device with one of the owner's keys ([how it's made](../../docs/privacy/encryption-format.md#signing-the-locked-copy)). The service can't check it. It keeps it for the devices that can.
- `put` adds rows, up to 64 at once. One that's here already stays as it is. `remove` takes rows away, exactly as the service gave them, also up to 64. One that's in both stays.
- Each part can be left out. All of a request happens, or none.

The answer is what it holds after that, the last row put first:
```json
{ "copies": [{ "text": "hqr1.…", "madeAt": 1798000000000, "replaces": "", "signature": "as1.…" }], "isFirst": false }
```
- **A copy stays until a device removes it.** One that arrives never pushes another one out, because any of them may be the last way to a key. The one exception is a flood: 64 rows stay at most, always with the ones just put. Chance decides which of the others go, or a flood could push out the same row each time that its device puts it back. That's room for four copies with 16 keys each, and an owner has one or two keys.
- **64 planted rows can hide the owner's,** until one of the owner's devices puts it here again. Whoever can plant them could also delete it.
- **It leaves out what no device could have put here,** and the next put clears that away. Otherwise one damaged row could break every answer.
- `isFirst` says that nobody used Atrium with this service before the device that asks. It's the only device that ever signed in, there's no copy, and there are no items. Removed devices count as others.

**One rule decides what becomes of a copy: it goes only once another copy names it in `replaces` and lists all of its keys.** That needs no clock, and it doesn't matter who asks first or whose answer is lost. Two codes made without knowing of each other both work, on every device, until the owner makes another one.

A device with a key keeps every copy that still counts, and checks each row here:

| A row here | What the device does |
|---|---|
| Its signature is wrong | Never saves it, counts it among the changes that Atrium refused, and removes it |
| Its signature needs a key or a version that the device doesn't have | Leaves it, because it may be the last copy of that key. It goes only if a copy on the device replaces it by that rule, and its signature doesn't name a key inside it. A device that has that key can still learn from it what the copy replaced, and then removes it. |
| One of the device's keys signed it, and no copy replaces it | Saves the copy |
| One of the device's keys signed it, and another copy replaces it | Removes it, here and on the device |

**Then it looks after the rows of its own keys.** For each copy that it has, it puts a row here for each key inside that it has too, with the date and the names as it knows them. It removes what those keys signed that says something else, such as an earlier date. So if someone changes or deletes the owner's copy here, the next of the owner's devices puts it back.

Rows of other keys belong to devices that have those keys, which may know something else about the same copy. Leaving them alone keeps two devices from undoing each other's work for ever. A device that has both keys learns what either knew: the later date and all of the names.

After a change, the device goes through the answer in the same way, because another device may have changed something too. After four changes it gives up until the next look.

**A copy that goes leaves its list behind.** Each copy that replaces another takes over all the names in that one's list, as far as 100 fit. So the service and the devices can forget a copy, and its code stays replaced when a device that was off all along brings it back.

**A new code replaces every copy that its device could check:** those on the device, those it saw here, and all that these had replaced. The list holds 100 at most. A copy that it couldn't check isn't in the list, because anyone may have written it. A device looks here before it saves a new code. If it can't, the code is made without knowing of what's here, and both codes work.

**A device without a key** can't check the signatures. It tries the owner's code on every copy, the latest first. It keeps the copy that the code opens, whatever stands beside it. If no key inside signed that, it counts as from now and replaces nothing. If the device has a locked copy of its own, or `isFirst` is false, it waits for the key and offers the recovery code. Otherwise, or if it can't ask the service, it asks the owner whether they've used Atrium on another device. The service can't know: that may have been before Atrium could sync. If the owner says that this is their first, it asks the service once more before it makes a key.

**A device looks** after a sync that went well, if it hasn't since Atrium opened, since its keys or its recovery code changed, or for an hour. It also looks before it tries a code that the owner typed, and before it saves a new one. A look that failed is tried again a minute later at the soonest, and never makes the sync a failed one.

### `POST /v1/sync`
Every request has an `epoch` and a `mark`, both `""` on a new device. It also has exactly one of `edits`, `erases` and `since`.

**Edits** come as whole items. Send all of an item's unsent fields in one push, or another device may read half an item.
```json
{ "epoch": "…", "mark": "…",
  "edits": [{ "table": "sealedNotes", "id": "…",
    "fields": [{ "column": "title", "time": "…", "value": "hq1.…", "signature": "…", "base": "…" }] }] }
```
- `base` is the edit time of what the edit replaced on screen, or `""` if there was nothing or the device couldn't show it.
- To bring back an erased item, send all its fields. The `base` of at least one must be the time of the erase. Other edits to an erased item don't count.
- **If the eraser had seen something later in every field that such a push holds,** or the edit itself, the item stays erased. The service keeps the ones that lost, as it would have if they had come before the erase. So the device counts them as sent.

**Erases** name what their author had seen.
```json
{ "epoch": "…", "mark": "…",
  "erases": [{ "table": "sealedNotes", "id": "…", "time": "…", "seen": "{\"title\":\"…\"}", "signature": "…" }] }
```
- `seen` is the exact text the device signed: a JSON object from column to edit time, or to `""` for a value the device couldn't show.

**A page** holds the items that changed after a cursor. An item also counts as changed when an edit to it lost, so every device hears that a text was kept. Start at 0. `limit` is 1 to 1,000 items, or 200 if you leave it out.
```json
{ "epoch": "…", "mark": "…", "since": 0, "limit": 200 }
```

**The reply** has a `status`, the `epoch`, and `now`, the service's clock in milliseconds.

| Status | What it means | What the device does |
|---|---|---|
| `ok` | The push was judged, or here is the page. | Takes the `items` and remembers the `mark`. |
| `startAgain` | The device is new, or the database went back in time. Nothing was written. | Keeps the new `epoch`, forgets its mark and cursor, offers everything it has and reads everything. |
| `ahead` | An edit or erase is dated over 10 minutes ahead of `now`. Nothing was written. | Checks its clock against `now`. |

An `ok` reply also has `mark` and `items`, and a page has `cursor` and `more`:
```json
{ "status": "ok", "epoch": "…", "now": 1798000000000, "mark": "12:…",
  "items": [
    { "table": "sealedNotes", "id": "…", "fields": [{ "column": "title", "time": "…", "value": "hq1.…", "signature": "…" }] },
    { "table": "sealedNotes", "id": "…", "erased": { "time": "…", "seen": "{…}", "signature": "…" } }
  ],
  "cursor": 57, "more": false }
```
- **An item is live or erased.** It has `fields` or `erased`, never both.
- **A push is answered only with what the service decided differently,** as whole items. An empty list means everything counted. An erased item answers edits that didn't name its erase. A live item answers an erase that was refused.
- **Of two erases, the one that had seen more stays.** The other isn't answered, because the item is erased either way.
- **If each erase had seen something that the other hadn't,** the first one stays, and it's the answer to the second. Then send an erase that lists what either had seen. Without it, a third device could bring the item back with something that the owner had erased.
- **Marks:** remember the one with the highest number before the colon. It can be `""` while the database is empty.
- **Sending a push again is safe,** for when the reply never came.

### `POST /v1/kept`
Values that lost to an edit or erase whose author hadn't seen them. A kept value can also be null or an item's ID, so show only the ones that open as text.

- **List:** `{ "since": null, "limit": 200 }` answers `{ "kept": [{ "table", "id", "column", "time", "value", "signature" }], "cursor": …, "more": … }`. For the next page, send the cursor back as `since`.
- **Remove:** `{ "remove": [{ "table", "id", "column", "time" }] }` answers `{}`. Removing one that's gone already is fine.

Each day, a job removes what was kept for items whose erase came over 30 days ago, and the setup codes that ended unused. The 30 days start when the service takes the erase, even if a device made it long before.

### What each part must look like
| Part | Rule |
|---|---|
| Table and column | ASCII letters, digits and underscores, not starting with a digit, up to 64 |
| ID | A UUID in lowercase, with hyphens |
| Edit time | 13 digits (milliseconds), `-`, 6 digits (a counter), `-`, 16 lowercase hex digits (random, and new for every change) |
| Value | `null`, an item's ID, or sealed text: `hq` or `hqr`, a version number, `.`, then ASCII with no spaces |
| Signature | 1 to 200 ASCII characters with no spaces |
| `seen` | JSON with no spaces outside its strings and no column twice |
| Setup code | 16 of `0` to `9` and `A` to `Z` without `I`, `L`, `O` and `U` |
| Device ID | 64 lowercase hex digits |
| Locked copy | `hqr`, a version number, `.`, then 1 to 5,000 ASCII characters with no spaces |
| `madeAt` | A whole number from 0 to 9999999999999 |
| `replaces` | Up to 100 names of 32 lowercase hex digits, with one space between two, or `""` |
| `remove` in `/v1/key-copy` | Up to 64 rows, with any texts and whole numbers in them. They're only compared, so whatever someone wrote here can be removed. |

A push can't hold the same item twice, or an item the same field twice. One mistake refuses the whole request.

### Errors
Anything but 200 comes with `{ "error": "<code>" }`, which never quotes the request.

| Status | Code | What it means | What the device does |
|---|---|---|---|
| 400 | `badJSON`, `badRequest` (not exactly one thing asked), `repeatedItem`, `repeatedField`, or the part that broke a rule | A bug in the app | Stops |
| 401 | `signedOut`, with `removedBy` if the device was removed: `itself` or `another` | The service doesn't know the device, or it was removed | Asks the owner to sign in, with a new key. If another device removed it, it says so. |
| 401 | `wrongSignature` | It knows the device, but the signature is wrong | Stops: a bug, or someone changed the request |
| 401 | `badClock`, with `now` | The request was signed over 10 minutes from `now`, the service's clock | Tells the owner that its clock is off |
| 403 | `wrongCode` | The setup code is unknown, too old, or another device used it. It's one answer for all three, so it tells a guesser nothing. | Says so |
| 403 | `wrongPasskey` | It isn't the owner's passkey, or what it signed doesn't hold | Says so |
| 404, 405, 415 | `notFound` (with `host`, the one that the service was set for), `postOnly`, `getOnly`, `jsonOnly` | The app asked in a way that no route takes | Stops |
| 409 | `notSetUp` | There's no passkey yet | Offers the setup code |
| 410 | `tooLate` | The challenge ended or isn't this service's | Starts again by itself, once |
| 413 | `tooLarge` | The request is over the [limit](#sizes) | Stops |
| 500 | `failed` | Nothing was written | Tries again later |
| 503 | `notReady` | A setting is missing | Tries again later |

The parts are `badEpoch`, `badMark`, `badSince`, `badLimit`, `badEdits`, `badErases`, `badFields`, `badRemove`, `badTable`, `badID`, `badColumn`, `badTime`, `badValue`, `badBase`, `badSeen`, `badSignature`, `badChallenge`, `badCode`, `badDevice`, `badKey`, `badKind`, `badPasskey` and `badCopy`.

### Sizes
- **Before a device is signed in,** a request holds at most 10,000 bytes, because anyone can send one. A real one is under 2,000.
- **A signed request** holds at most 1,900,000 bytes. A push goes to D1 as one value, and D1 takes up to 2,000,000 bytes in one. The local runtime doesn't enforce D1's limit, so the tests can't show it.
- **Aim for pushes of about 1 MB.** An item isn't split, so its unsent fields must fit in one request together. A sealed value is at most about 700 KB, so an item can hold two of the longest at once, and not three.
- **A page** stops once it holds about 2 MB. An item larger than that comes alone. Kept values are paged the same way.
- **The answer to a push has no pages.** It holds every item decided differently, whole.

## For the edit times and signatures (S4)
- The rules above for times, `seen` and signatures are what this service accepts. A change to one starts in `src/request.ts`.
- SQLite's `json_group_object` already writes `seen` the way it must be.

## How the sync engine is tested
The engine (`Sources/Persistence` and `Sources/Sync` in `Packages/AtriumKit`) is tested against this service as it is, on Cloudflare's own runtime.

- **`test/worker.ts` wraps the service for those tests,** and signs their requests. The service itself has no test routes.
  - It has 8 databases, so that tests can run side by side. The first part of a path picks one.
  - The time comes from the path, because `answer(request, env, clock)` takes its clock from its caller.
  - It can empty a database, copy it and put it back in time, store forged rows, write or remove the locked copies as someone who broke in could, show what's stored, run the daily job, and answer with things that aren't the service's.
  - It's in no `wrangler.toml`, so deploying the service never deploys it, and it answers only on this Mac.
- **`make test-sync`** runs written cases and 60 random histories. In 40, four devices write made-up notes, with lost requests and answers, overlapping syncs and, in half of them, a rewind. In the other 20, three devices plan the day. A history that fails names its seed, and `make test-sync SEEDS=37` runs that one again.
- **`make test-sync-breaks`** takes one safeguard at a time out of the engine or this service, in a copy, and fails if no test notices. Run it when either changes. It takes about two and a half hours. The safeguards of the login and of the locked copy's route are at the end of its list, and only need this service's own tests.
- **`make sync-speed`** times 5,000 notes and counts the rows D1 reads and writes.

**A lost reply can leave a spare copy.** If another device replaces a text before its push is sent again, the text is kept, though the owner had seen it. The service can't tell the two apart.

## Put it online
It runs in your own Cloudflare account, at a host in a domain that the account holds. Three settings in `Config/Private.xcconfig` come first (see `Private.xcconfig.example`): your team, its entitlements, and the host as `ATRIUM_SYNC_HOST`. The commands read them from the app's build settings, so the service is always for the app that this Mac builds.

| Command | What it does |
|---|---|
| `make cloudflare-login` | Logs this Mac in to your Cloudflare account, in the browser. The login stays on this Mac, in a file whose key is in the keychain. It has few permissions beyond Workers and D1. |
| `make sync-deploy FIRST=yes` | The first time: tests the service, makes both databases and their tables, puts the service online, and checks it from outside. |
| `make sync-deploy` | The same for a new version. If a database is missing, it stops, because a new one would sign out every device. |
| `make sync-setup-code` | Makes a setup code for the first device, and ends the earlier ones that nobody used. Cloudflare gets only its hash. |
| `make sync-check` | Checks from outside that every route refuses strangers, that the service is set for its own host, and that Apple finds the app. Nothing it sends changes anything. A stranger can't see whether the owner's data is all right, so the first device that syncs shows that. |

- **Deploy from a terminal.** Anywhere else, Wrangler answers its own questions with yes, also whether to take over an address that's in use. So the command refuses to run there. It does the same in a terminal where `CI` is set, so the command turns that off.
- **If Wrangler stops halfway,** the new version may be online already, because its address comes last. Run the command again, or go back to the version before.
- **Only what's in git goes online.** The command stops if `server/sync` has uncommitted changes, and names the commit in Cloudflare's list of versions.
- **It answers only at its own host.** Cloudflare's own addresses for it, at `workers.dev`, are off.
- **Cloudflare keeps the service's log lines for a few days.** Its own line for each request, with the headers and the device's internet address, is off.
- **The host and your team ID are public from then on.** Certificates are listed publicly, and Apple's file names the team.
- **To go back to the version before,** run `pnpm wrangler rollback --config ../../build/sync-service/wrangler.toml` in this folder. That changes the code and the host it's set for, never the databases or the address. So once a new host works, going back means setting the old one and deploying again.
- **A new host is a new start for every device.** Passkeys and devices' logins belong to the host, so it takes a new setup code, and each device signs in again. Nothing typed is lost.
- **A flood of requests can pause sync, and nothing worse.** Cloudflare's free plan answers 100,000 requests a day, whoever sends them. After that, devices keep what's typed and send it once the day is over (midnight UTC). The free plan has one rate-limiting rule for each domain, which stops a flood from one internet address but not from many.

**What only the live service can show:**
- A device's key in the Secure Enclave, Apple's passkey sheet with two passkeys side by side, and how soon iCloud Keychain brings the owner's key to a new device.
- Whether a 1 MB push fits in the 10 ms of processor time that Cloudflare's free plan allows each request. The login's own work, a hash and a signature, took 0.6 ms of it for a 1 MB push on this Mac, and 0.08 ms for a check. Cloudflare's processors may differ. `pnpm wrangler tail atrium-sync --format json` shows the time of each request.
- How long one more trip to D1 takes. Each request first looks its device up in the login's database.
- D1's own limit of 2,000,000 bytes in a value, which the local runtime doesn't enforce.
