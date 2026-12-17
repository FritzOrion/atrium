# CLAUDE.md: HQ

Living guide for Claude (and any agent) working in this repo. **Keep it current.** See [Maintaining this file](#maintaining-this-file).

## What this is
HQ is a personal, single-user command center for **Mac, iPhone and iPad** (Apple Watch later). It brings these into one sleek dark "glass & depth" app:
- AI chats
- journal
- tasks & notes
- planner & habits
- calendar
- booking links
- email
- news
- important notifications
- workouts
- brain training

Each module is a tab in the left sidebar, and a **Today** dashboard is home. It is built for one owner and is not an App Store product.

## ⚠️ This repo is public
Nothing personal may be committed, pushed, or written in a commit message, PR, issue or any other public place ([ADR 0001](docs/decisions/0001-public-repo-private-owner-area.md)).
- **Owner context lives in `private/`.** It's gitignored and exists only on the owner's Mac:
  - `private/OWNER.md`: the owner's accounts, plans, budget, devices, goals, decisions and to-dos. **Read it before planning or making product decisions.**
  - `private/research/`: the 11 research reports and their index. Cite them; don't re-research without reason.
  - `private/gym/` and any other samples: the owner's real data, for building importers. Never copy it into fixtures.
  - `private/denylist.txt`: the terms the hooks block. Add new identifying terms here.
  - If `private/` is missing (a fresh clone or a cloud session), ask the owner instead of guessing.
- **In public files, write "the owner"** and keep details generic. Never write:
  - the owner's name, email, accounts, employer or subscriptions
  - budget figures
  - their location or time zone, or their schedule
  - health, fitness, mood or brain-training data
  - device details
  - absolute paths containing a username
- **The public app name is "HQ".** The owner's personal display name will come from gitignored config.
- **Fixtures, screenshots and snapshot images use made-up data only.** The check can't read images, so review them before committing.
- **Hooks:**
  - Run `make bootstrap` once per clone.
  - The pre-commit, commit-msg and pre-push hooks run `scripts/privacy-check.sh`.
  - **Never use `--no-verify`.** Fix a false positive in the script, in a reviewed commit.
- **Commit identity:** the repo's local git config uses the owner's GitHub login and GitHub no-reply email. Don't change it.
- **Outside services** (web searches, APIs, issue trackers) never get the owner's details.

## Status (update at every milestone)
- **Phase:** Plan approved 2026-12-17 ([`docs/PLAN.md`](docs/PLAN.md) v1.1). Decisions are in [`docs/decisions/`](docs/decisions/README.md). The public repo and privacy hooks are set up. **Phase 0 (Foundations) is next.** There's no app code yet.
- **Next:**
  1. The owner's setup steps in PLAN.md §18.
  2. Phase 0 on a feature branch, once the owner says go:
     - toolchain
     - themeable design system v1
     - app shell
     - data layer
     - spikes

## Working agreement with the owner
- **Quality over speed.** Thorough research is welcome.
- **Plan before building.**
  - Ask clarifying questions and present a plan.
  - Get approval before each phase.
  - Mock up major new screens and get sign-off before building them.
- **Questions.** Every question comes with a recommendation. Explain trade-offs in plain language.
- **Scope.**
  - Apple-only, single user.
  - Running costs stay within the owner's monthly budget (`private/OWNER.md`). The $99/yr Apple Developer Program is separate.
- **Git.**
  - Commit or push only when asked.
  - Work on feature branches; `main` holds reviewed work.
  - Never commit secrets (`.env`, keys, `.p8`, `credentials*.json`, `.claude/settings.local.json`) or anything from `private/`.

## Key documents
| Path | What |
|---|---|
| `docs/PLAN.md` | The plan: modules, architecture, roadmap, costs, risks, decisions |
| `docs/decisions/` | ADRs, one per accepted decision (template in its README) |
| `docs/design/` | The approved mockup (`dashboard-mockup.html`) and `tokens.md` (design tokens and theming rules) |
| `private/` | Owner context, research and samples. Local only (see above). |

## Architecture (accepted; see ADRs 0002–0006)
- **Client:**
  - **Platform:** SwiftUI multiplatform for iOS/iPadOS/macOS 27 (watchOS 27 later), in **Swift 6** language mode.
  - **Code layout:**
    - One local SwiftPM package, `Packages/HQKit`, with platform targets: `Core`, `ModuleKit`, `DesignSystem`, `Persistence`, `Sync`, `Integrations`, `AI`, `WebEmbedding` and `Editor`.
    - Feature targets live under `Features/` (Dashboard, AIHub, Journal, TasksNotes, Planner, Calendar, Booking, Email, News, NotificationCenter, Gym, BrainTraining, Settings).
    - Thin app targets: HQ, HQWidgets, HQShare (HQWatch later).
  - **Module contract:**
    - Each feature implements `HQModule`, which covers the descriptor, root view, URL routes (`hq://<module>/<route>`), dashboard tiles, search provider, palette commands, AI tools, notification sources, settings pane, namespaced migrations and synced tables.
    - **Feature modules never import each other.** They communicate only through ModuleKit and the link graph.
  - **State:** `@Observable @MainActor` models plus pointfreeco/swift-dependencies. Not TCA.
  - **Navigation:** NavigationSplitView on Mac and iPad; `TabView` with `.sidebarAdaptable` on iPhone.
  - **Mac extras:** a `MenuBarExtra`, a ⌘K panel, and a global hotkey (sindresorhus/KeyboardShortcuts).
- **Persistence and sync** ([ADR 0003](docs/decisions/0003-hybrid-sync.md)):
  - **Personal data** lives in Point-Free **SQLiteData**: GRDB, synced to the CloudKit **private** DB via `CKSyncEngine`.
  - **Search:** FTS5. A content-addressed blob store lives in the App Group container.
  - **Revisions:** an append-only `revisions` table for long text.
- **Server** (in `server/`, built in Phase 3; [ADR 0004](docs/decisions/0004-companion-server.md)):
  - **Stack:** TypeScript on Node LTS with **Hono**, SQLite, and Litestream backups to R2/B2. It runs on one Fly.io machine behind Cloudflare.
  - **Modules:** api, booking, watchers (Gmail, Graph, IMAP), triage, push (APNs), scheduler, vault (KMS), relay, and later mcp.
  - **Holds only integration data:** OAuth tokens, email metadata/triage (30-day TTL), bookings and news.
  - **API contract:** OpenAPI generates both the Swift client and the TS types.
- **AI** ([ADR 0005](docs/decisions/0005-ai-models-and-spending.md)):
  - **On device:** FoundationModels `LanguageModelSession` over interchangeable models: on-device `SystemLanguageModel`, Private Cloud Compute, Claude via **anthropics/ClaudeForFoundationModels** (beta; `.appAttest` in release builds, `.apiKey` in development), and OpenAI.
  - **Server jobs:** the official `@anthropic-ai/sdk` with the Messages API. Batch is only for public news.
- **Tooling:**
  - XcodeGen `project.yml`; the generated `.xcodeproj` is gitignored.
  - `make` targets, swift-snapshot-testing, and Xcode MCP (`xcrun mcpbridge`).
  - Xcode Cloud → TestFlight (internal), with a **weekly scheduled build** because builds expire after 90 days.

## Non-negotiable rules

### Privacy & security
1. **Journal bodies:**
   - Encrypted on the device (CryptoKit AES-GCM) before sync, with the key in iCloud Keychain plus a recovery key.
   - Notifications never show journal text.
2. **Health data:**
   - Never store HealthKit data, or values derived from it (HRV, sleep, readiness), in CloudKit or iCloud (App Store Guideline 5.1.3(ii)).
   - The Mac gets aggregates only, through the E2E-encrypted relay.
   - HealthKit is iPhone/Watch only.
3. **The server never stores** journal, tasks, notes, habits, workouts or health data.
4. **Cloud AI never receives journal text** without a per-request opt-in ([ADR 0006](docs/decisions/0006-journal-cloud-ai-opt-in.md)). Default to the on-device model for personal text.
5. **AI proposes, the owner confirms:**
   - Every write or outbound action from AI is a **proposal** with an exact preview, undo and an audit-log entry.
   - Untrusted content (email, booking notes, web, news) is read only by a quarantined call with **no tools** and schema-constrained output.
   - Once a session has read untrusted content, outbound tools need fresh confirmation.
6. **No analytics or telemetry SDKs.** Logs never contain email bodies, subjects or tokens.
7. **No secrets in the repo or the app binary:**
   - Claude uses App Attest.
   - User-entered keys go in the Keychain.
   - Server secrets live in the platform secret store.
   - Refresh tokens never leave the server vault.
8. **Everything is exportable.** Disconnecting an account revokes its tokens and deletes its server data.
9. **The owner's details stay private.** Keep them out of every public file and every request to an outside service (see "This repo is public").

### Claude API
- **Before writing Claude API code,** load the `claude-api` skill and read its TypeScript README. Use the official SDKs only: `@anthropic-ai/sdk` on the server, and Anthropic's Claude for Foundation Models package in Swift. Never use OpenAI-compatible shims for Claude.
- **Default model:** `claude-opus-5-5` for every cloud AI job (the "Max" preset, ADR 0005), unless the owner has chosen otherwise for that feature. Record changes in an ADR. **Never downgrade a model for cost on your own.**
- **Required request patterns:**
  - Adaptive thinking (Opus 5.5 thinking can't be disabled; control depth with `output_config.effort` and set it explicitly, because the default is `medium`).
  - `output_config.format` for structured output. No forced `tool_choice`, which returns 400 on 5.5 models.
  - Server-side `fallbacks: "default"` (beta `server-side-fallback-2026-07-01`).
  - Prompt caching with stable prefixes.
- **Cost logging:** log `usage` on every call and price it locally. Enforce the monthly hard cap (its value lives in private config).

### Design
- **Liquid Glass on chrome only:** the sidebar, toolbars, tab bar, ⌘K palette and inspector.
- **Content surfaces are "smoked" cards:** a white 6–9% fill, a hairline stroke and a shadow, over a dark MeshGradient canvas (`canvas.base #07080C`) whose palette follows time of day.
- **Use semantic tokens from `DesignSystem`, never literals.** The source of truth is [`docs/design/tokens.md`](docs/design/tokens.md) until the package exists.
- **Themeable** ([ADR 0012](docs/decisions/0012-themeable-design-system.md)): values come from the current `Theme`, and "Glass & depth" is the default. A theme can't weaken contrast or accessibility behavior.
- **Accent colors:** each module has one. Color is never the only signal.
- **Text contrast:** ≥ 4.5:1 (aim for 7:1 on small text).
- **Accessibility settings must work:** Reduce Transparency (opaque fills, solid canvas), Increase Contrast and Reduce Motion (crossfades only).
- **The dashboard is finite** and its numbers are computed in code. The AI only phrases facts it is given.

### Swift conventions and gotchas
- **Swift 6 mode:** set `SWIFT_VERSION = 6` explicitly; Xcode's template defaults to 5.0. Use `@concurrent` for heavy work and keep UI models on `@MainActor`.
- **SDK 27 changes:** `@State` is a macro in SDK 27, and `@ContentBuilder` replaces some older builders. Check current docs before assuming older SwiftUI APIs.
- **SQLiteData schema rules:**
  - UUID primary keys, no UNIQUE constraints.
  - **Additive migrations only.**
  - Last-writer-wins per column.
  - Long text goes in `revisions`.
- **Web views (`WKWebView`):**
  - Google sign-in is blocked inside them, so ChatGPT and Claude tabs need email or Apple sign-in.
  - Never script vendor pages.
  - HTML email uses a non-persistent data store, JS off, remote content blocked via `WKContentRuleList`, and sanitized HTML.
- **On-device model limits:** about a 4K-token context. Keep its prompts small.

## Commands
| Command | What it does |
|---|---|
| `make help` | Lists the commands. |
| `make bootstrap` | Turns on the privacy git hooks. Run once per clone. |
| `make privacy-check` | Checks staged files and the git identity for personal data and secrets (the pre-commit hook runs this too). |

Planned: `gen`, `build-ios`, `build-mac`, `test`, `snapshots`, `shots`, `lint`, `release`. **When a command starts working, add it here with a one-line description.**

## Environment
- **Requirements:** macOS 27, Xcode 27.3+ (Swift 6.4), iOS 27 simulators. Node 24 LTS + pnpm for the server (later). Install a watchOS runtime before any Watch work. The owner's machine specifics are in `private/OWNER.md`.
- ⚠️ **If `xcodebuild` complains that it needs Xcode,** `xcode-select` points at the Command Line Tools. Either run `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`, or prefix the command with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`, which needs no sudo.
- **Sudo:** ask for the owner's password through a secure prompt, never in chat.

## Workflow for every change
1. **Confirm scope** against PLAN.md and the current phase. If scope changes, update PLAN.md (with the owner's OK).
2. **Implement** in small vertical slices inside module boundaries.
3. **Verify before saying "done":**
   - Build for Mac, iPhone and iPad.
   - Run unit and snapshot tests.
   - Look at real screenshots in dark mode, Increase Contrast and Reduce Transparency.
   - Check the performance budgets in PLAN.md §13.
4. **Keep it public-safe.** The hooks must pass. Review any new image for personal data.
5. **Report honestly.** If tests fail or a step was skipped, say so.
6. **Record decisions** as ADRs in `docs/decisions/NNNN-title.md`.
7. **Update this file:** status, commands, gotchas and conventions.

## Maintaining this file
- **Update CLAUDE.md in the same change** whenever a decision is accepted, a convention or command is added, a gotcha is discovered, or the phase changes.
- **Keep it short and high-signal.** Move detail into PLAN.md, ADRs or `private/OWNER.md` (for anything personal), and link to them.
- **Delete anything that stops being true.** Stale guidance is worse than none.
