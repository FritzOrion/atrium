# 0014: Tests run in Docker where they can

- **Status:** Accepted
- **Date:** 2026-12-17
- **Deciders:** owner, Claude

## Context
The owner asked for testing to happen in Docker. Docker on a Mac runs Linux containers, and Apple's frameworks (SwiftUI, UIKit and AppKit, CloudKit, the iPhone simulator, Xcode itself) run only on macOS. So the app's screens, snapshot tests and builds can't run in a container. The companion server (Phase 3) runs in a container in production anyway.

## Options
1. **Docker where it fits:** the server, and the Swift code that needs no Apple framework, are tested in Docker. Everything else is tested on the Mac with Xcode and the simulator, and clean-room runs come from Xcode Cloud.
   - Pros: reproducible, isolated runs for everything that can have them. The Linux build keeps platform-free code honest.
   - Cons: two places to run tests. Portable targets can't use Apple-only APIs.
2. **Server only:** only the server uses Docker. Simplest, but app logic gets no clean-room run until Xcode Cloud.
3. **A macOS virtual machine** (Tart) for the app's tests. The fullest isolation, but a download of tens of gigabytes and slower runs.

## Decision
Option 1, chosen by the owner.
- **Docker:** the server's tests (from Phase 3) and HQKit's portable targets (today, `Core`). They run in the official Swift image that matches Xcode's toolchain (`swift:6.4.4-noble`), with the source mounted read-only and no network: `make test-docker`.
- **This Mac:** everything that needs Apple frameworks: `make test`, `make snapshots`, `make build` and `make shots`.
- **Xcode Cloud:** clean-room builds and tests on fresh Apple machines, once the Developer Program is set up (spike C10).

`make check` runs every automated lane: lint, the Mac tests, the Docker tests, the snapshots and the three builds.

## Consequences
- `Package.swift` lists the portable targets separately, and on Linux it declares only those.
- Portable targets import only Foundation and cross-platform packages. Apple-only APIs stay behind `#if canImport(...)`, as `Core`'s logging does.
- New logic that needs no Apple framework goes in a portable target, so it gets the Docker run too. The data layer's schema, migrations, search and encryption code are the next candidates; spike C5 decides how they're split. (swift-crypto offers CryptoKit's API on Linux.)
- A green Docker run doesn't replace the Mac and simulator runs.
- Revisit if the Mac lane needs more isolation (then option 3), or if Apple ships containers for macOS.
