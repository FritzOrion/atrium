# Atrium

A private command center for Mac, iPhone and iPad. It's meant to bring one person's tasks, notes, calendar, email and journal into a single app that works offline and encrypts everything before it syncs.

It's a personal project, built for one owner with AI coding agents, and it isn't an App Store product. The app shell, the encryption and the sync engine are built and tested. **The first everyday part, planning the day, has started.** Its rules and its data are done, and its screens come next.

<p align="center">
  <img src="docs/images/today-ipad.jpg" width="56%" alt="The Today dashboard on iPad, in its evening colors, with a sidebar of modules and cards marked with the phase they arrive in">
  <img src="docs/images/today-iphone.jpg" width="33%" alt="The Today dashboard on iPhone in the morning, with a tab bar at the bottom">
</p>

**Contents:** [Screenshots](#screenshots) · [What works today](#what-works-today) · [Architecture](#architecture) · [Testing](#testing) · [Key decisions](#key-decisions) · [How AI is used](#how-ai-is-used-to-build-it) · [Run it](#run-it) · [Privacy](#privacy)

## Screenshots
These come from the iPhone simulator, and everything in them is made up.

| Recovery code | A sync conflict | Design system |
|---|---|---|
| <img src="docs/images/recovery-code-iphone.jpg" width="230" alt="A screen that shows a made-up recovery code in seven groups of four characters, with advice on keeping it safe"> | <img src="docs/images/kept-text-iphone.jpg" width="230" alt="Two versions of a note: the text that was replaced, with Copy and Remove, and the text in the note now"> | <img src="docs/images/design-gallery-iphone.jpg" width="230" alt="The Design Gallery's sample cards: an agenda, three tasks and habit rings, with made-up data"> |
| The way back into the data if the key in iCloud Keychain is lost. | When two devices change the same text, the later edit shows and the other is kept. | Sample cards show how the finished modules will look. |

## What works today
| Area | Built | Still to come |
|---|---|---|
| **App** | Sidebar, iPhone tabs, ⌘K, deep links, Mac menu bar, Settings, and a themeable design system | Real content on the Today dashboard, whose cards are placeholders |
| **Encryption** | On-device encryption, keys in iCloud Keychain, a recovery code, and the screens for all of it | Recovering on a new device with the code alone, which needs the sync service online |
| **Sync** | The engine, the service, its passkey login and all the screens, tested together on one Mac | Putting the service online, and a week on three real devices. Sync stays off in the app until then. |
| **Backup** | An encrypted backup file, and a full restore from it | Daily automatic backups |
| **Planning the day** | The rules and the data: goals, a timeline, things that repeat, and reading "every Tuesday at 9am" | The screens, reminders and appointments |
| **Assistant** | ChatGPT and Claude in tabs, each with its own sign-in | An assistant that knows what's in Atrium (Phase 2) |

**Planned modules**, in the order of the [roadmap](docs/PLAN.md#11-roadmap):
- **Phase 1:** tasks and notes, planner and habits, calendar, journal
- **Phase 2:** the AI assistant
- **Phase 3:** email, important alerts, and the companion server they need
- **Phase 4:** workouts and brain training
- **Phase 5:** booking pages and news
- **Phase 6:** Apple Watch, and more depth in every module

## Architecture
Solid lines are built. Dashed lines are planned.

```mermaid
flowchart TB
    subgraph device["On each device"]
        ui["SwiftUI app"]
        plain[("Readable tables<br/>never leave the device")]
        sealed[("Sealed tables<br/>AES-256-GCM")]
        engine["Sync engine"]
        ui <--> plain
        plain <-->|"SQLite triggers<br/>seal and open"| sealed
        sealed <--> engine
    end
    keychain["iCloud Keychain<br/>shares the key between<br/>the owner's devices"]
    service["Sync service<br/>Cloudflare Worker and D1<br/>can't read the content"]
    backup["Daily encrypted backup<br/>Backblaze B2"]
    companion["Companion server<br/>email, booking, news"]

    keychain -->|"key"| sealed
    ui <-.-> companion
    engine <-->|"sealed, signed changes"| service
    sealed -.-> backup
```

- **Every device holds the whole database,** so Atrium works offline. The app reads and writes ordinary SQLite tables. Triggers keep an encrypted copy of each one, and only that copy syncs.
- **The sync service can't read what it stores.** It sees random IDs, field names, edit times and rough sizes, and it decides which edit is newest. Each change is signed, so a device can tell if the service altered one. The [encryption format](docs/privacy/encryption-format.md) is public.
- **Features are separate modules.** Each implements one [contract](docs/decisions/0015-module-contract.md) and plugs into the shell. They never import each other, and the test build fails if a module uses one it doesn't declare.

| Folder | What's in it |
|---|---|
| [`Packages/AtriumKit`](Packages/AtriumKit) | The app's code, as one Swift package of small targets, and its tests |
| [`App`](App) | The thin app targets |
| [`server/sync`](server/sync) | The sync service, in TypeScript, and its contract with the devices |
| [`scripts`](scripts) | Screenshots, contrast and smoothness measurements, and the privacy check |

**Stack:** Swift 6, SwiftUI, SQLite (GRDB and SQLiteData), CryptoKit, TypeScript, Cloudflare Workers and D1, and Docker.

## Testing
Atrium has more than 1,000 automated tests. `make check` runs them with lint and the Mac, iPhone and iPad builds.

| What's tested | How |
|---|---|
| App logic, encryption and database | Swift Testing on the Mac. Code that needs no Apple framework also runs on Linux, in Docker. |
| Encryption format | Known answers from a [separate Python implementation](scripts/sealing-reference.py), written from the specification |
| Sync service | Tests on Cloudflare's own runtime, locally |
| Sync engine | Written cases and random histories, against the real service on one Mac |
| Screens | Snapshot images, including accessibility settings and large text |

**Random histories.** Syncing breaks in ways that are hard to think of, so a test makes them up. In each history, four simulated devices type, delete and erase at random while connections drop, clocks disagree and syncs overlap. In half of them, the service's database also goes back in time, as it would after a restore. At the end, every device must hold the same items, and every text typed must be on screen, kept, or replaced by someone who had seen it.

In a run of 800 histories on December 27, 2026, the devices made 556,122 edits and typed 214,989 texts. **None of the typed text was lost.** The decision record lists the [limits that remain](docs/decisions/0024-sync-through-cloudflare-d1.md#consequences), such as an erased item that can come back after a restore. `make test-sync` runs 40 of these histories, and `make test-sync SEEDS=1-400` runs all 800.

Planning the day has random histories of its own. Three devices plan, tick, move, repeat and erase while they're apart. Afterwards, nothing typed may be missing, nothing ticked may come back, and nothing that repeats may show twice ([ADR 0026](docs/decisions/0026-planning-the-day.md)).

**Testing the tests.** An early prototype passed all its tests, yet a separate review found that it could lose data and that the tests counted the loss as correct. The conflict rules were [rebuilt](docs/decisions/0024-sync-through-cloudflare-d1.md) after that. Now `make test-sync-breaks` removes safeguards one at a time and fails if any goes unnoticed. When the sync engine was finished, the tests noticed all 260. Planning the day added 33, which are noticed too.

**Speed and contrast.** `make hitches` records scrolling with Instruments, and `make contrast` measures the contrast of every word in the app's screenshots. The first led to a [scrolling fix](docs/decisions/0022-legible-and-smooth-glass.md) on 120 Hz displays: one button's glow was being drawn once for each layer inside it.

## Key decisions
Each significant decision has a short record of the options, the choice and what would change it. There are [25 so far](docs/decisions/README.md). These shaped the project most:

| Decision | Why |
|---|---|
| [Sync through Cloudflare D1, not iCloud](docs/decisions/0024-sync-through-cloudflare-d1.md) | The iCloud sync library had open reports of lost changes, and real sync could only be tested on devices. The cost is writing and maintaining a sync engine. |
| [Nothing destroys work it hadn't seen](docs/decisions/0024-sync-through-cloudflare-d1.md#decision) | "Latest edit wins" alone loses text silently. Atrium shows the latest edit and keeps the one it replaced. |
| [Encrypt on the device, before syncing](docs/decisions/0017-encrypting-synced-data.md) | A sync service that can't read the data can't leak it. |
| [Keys in iCloud Keychain, with a recovery code](docs/decisions/0018-encryption-keys-and-recovery-code.md) | Encryption is only safe to rely on if losing a device, or the keychain, doesn't lose the data. |
| [A web-based editor for notes](docs/decisions/0021-tiptap-for-notes-and-journal.md), still to be built in | A prototype was chosen over a native editor after a blind test and timing on the Mac. The same page also ran on the iPhone simulator. |
| [No shadows on cards](docs/decisions/0022-legible-and-smooth-glass.md) | They barely showed, but nearly doubled the time the system took to draw the slowest frames of a scroll. |

## How AI is used to build it
Atrium's code is written with [Claude Code](https://claude.com/claude-code), an AI coding agent, and every commit credits it. The owner sets the direction and makes the decisions. This is how the work is kept under control:

1. **Plan first.** The owner approves a [written plan](docs/PLAN.md) before each phase, and a mockup before each major new screen.
2. **Prove the risky parts.** Short experiments answer the hard questions before anything depends on them. Each ends in a decision record with its measurements.
3. **Give the agent rules.** [`CLAUDE.md`](CLAUDE.md) holds the architecture, the privacy rules and the lessons learned. It changes in the same commit as the code.
4. **Verify with evidence.** A change is done when `make check` passes and its real screenshots have been checked, and the results are recorded with the change.
5. **Get a second opinion.** A separate review looks for what the tests and their author both missed, as with the sync prototype above. The finished engine gets another before the service goes online.
6. **Guard what gets published.** Git hooks block personal data and secrets from every commit and push.

The app's own AI features follow a similar rule once they arrive: [AI proposes, and the owner confirms](docs/PLAN.md#8-privacy--security-rules).

## Run it
You need macOS 27, Xcode 27.3 or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen). The sync tests also need Node 24 and pnpm.

```sh
make build-mac    # builds the Mac app, with no Apple developer account
make test         # runs the unit tests on the Mac
make test-sync    # runs the sync engine against the real service, on this Mac
make help         # lists everything else
```

## Privacy
This repository is public, so it holds no personal data. The owner's details and research stay in a private folder that Git ignores, and hooks check every commit for personal terms, email addresses, secrets and home-folder paths. If you plan to commit, run `make bootstrap` once to turn the hooks on. See [ADR 0001](docs/decisions/0001-public-repo-private-owner-area.md), and the [data map](docs/privacy/data-map.md) of every place Atrium's data can go.

## Read next
| Doc | What it covers |
|---|---|
| [Plan](docs/PLAN.md) | Modules, architecture, roadmap, costs and risks |
| [Decisions](docs/decisions/README.md) | Every decision record |
| [Sync service](server/sync/README.md) | The contract between the service and the devices |
| [Design tokens](docs/design/tokens.md) | Colors, type, spacing and theming rules |

The app was called HQ until [December 2026](docs/decisions/0023-rename-to-atrium.md), so older commits and records use that name.
