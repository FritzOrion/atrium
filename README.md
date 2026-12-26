# Atrium

A personal command center for Mac, iPhone and iPad. It brings these into one dark "glass & depth" app, with a **Today** dashboard as home:
- AI chats
- journal
- tasks and notes
- planner and habits
- calendar
- booking links
- email
- news
- important notifications
- workouts
- brain training

Atrium is built for a single owner. It isn't an App Store product.

## Status
The plan was approved in December 2026, and Phase 0 (Foundations) is in progress. So far there's the app shell, the design system, the encrypted database layer, and an Assistant that shows ChatGPT and Claude in tabs. Most modules are still placeholders.

The app was called HQ until [ADR 0023](docs/decisions/0023-rename-to-atrium.md), so older commits and decision records use that name.

## Read next
| Doc | What |
|---|---|
| [`docs/PLAN.md`](docs/PLAN.md) | The product and build plan: modules, architecture, roadmap, costs, risks |
| [`docs/decisions/`](docs/decisions/README.md) | Architecture decision records |
| [`docs/design/dashboard-mockup.html`](docs/design/dashboard-mockup.html) | Interactive mockup of the Today dashboard (download it and open it in a browser) |
| [`docs/design/tokens.md`](docs/design/tokens.md) | Design tokens and theming rules |
| [`CLAUDE.md`](CLAUDE.md) | The working guide for AI coding agents (and humans) |

## Planned stack
- **App:** SwiftUI for iOS, iPadOS and macOS 27, in Swift 6.
- **Data:** SQLite on each device, encrypted there and synced through a small Cloudflare service with a D1 database.
- **Server:** a small TypeScript (Hono) companion server.
- **AI:** Apple Foundation Models and Claude.

## Privacy
This repository is public, so it contains no personal data:
- The owner's details and research notes live in a gitignored `private/` folder.
- Git hooks block personal terms, email addresses, home-directory paths, secrets and forbidden files. Run `make bootstrap` once after cloning to turn them on.

See [ADR 0001](docs/decisions/0001-public-repo-private-owner-area.md).
