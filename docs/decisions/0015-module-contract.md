# 0015: The module contract (spike C7)

- **Status:** Accepted
- **Date:** 2026-12-17
- **Deciders:** Claude, within the plan the owner approved ([PLAN.md §7.3](../PLAN.md#73-the-app-client))

## Context
HQ will have more than a dozen modules, added over six phases. If each new module meant editing the shell (the sidebar, the iPhone tabs, ⌘K and links), every phase could break the ones before it. Spike C7 asks whether a module contract prevents that. It passes when two dummy modules plug in with no shell changes ([PLAN.md §12](../PLAN.md#12-spikes)), which is also a Phase 0 exit criterion.

## Options
1. **A protocol in ModuleKit.** Each module describes itself and builds its own screen. The shell reads only the protocol, and the app lists its modules in one place.
   - Pros: the shell never needs to know a feature, tests can plug in made-up modules, and feature targets can't import each other.
   - Cons: the shell holds modules as `any HQModule`, so a module's screen reaches it as an `AnyView`.
2. **A list of modules inside the shell,** such as an enum the shell switches over. Simplest at first, but every module edits the shell, which fails the spike.
3. **Modules loaded while the app runs** (plug-in bundles). iOS doesn't allow loading code that way, and one owner has no need for it.

## Decision
Option 1.
- **`HQModule`** has three parts today: a `descriptor`, `rootView(context:)` and `paletteCommands(context:)`, which has none by default.
- **`ModuleDescriptor`** holds everything the shell shows:
  - the ID, the titles and the glyph
  - the accent, the sidebar group and the order within it
  - the iPhone placement: its own tab, Inbox, Library or the Assistant button
  - whether it's in the sidebar or only in ⌘K
  - a one-sentence summary, which ⌘K searches
- **`ModuleContext`** is all a module gets from the shell:
  - the latest route request
  - the owner's details and the time of day
  - ways to open a route, open ⌘K and preview a time of day

  Modules never see the shell's models.
- **`AppModules.all`** is the one list of modules in the build. `ModuleRegistry(validating:)` checks it at launch:
  - at least one module
  - valid, unique IDs
  - one Assistant at most
  - palette-only modules only in the iPhone Library

  `AppModulesTests` check the real list, so a mistake fails a test before it can stop the app.
- **Links** (`hq://<module>/<path>`) reach a module as a `RouteRequest` that says where it came from.
- **Command IDs** get the module's ID as a prefix (`plants.water`), so two modules' commands can't collide.

## Result
The spike passed.
- **Test modules plug in.** `ModuleContractTests` plug in three modules that exist only in the test: Home, Plants and Recipes. With no shell change:
  - they get sidebar places in their groups, and Go to commands
  - ⌘K finds them by title and by summary
  - their own commands run with their context, under their prefix
  - links reach them, including on the iPhone's Inbox tab
- **The app's modules plug in.** All 14 use the same contract: Today, the design gallery and 12 placeholder screens.
- **Features can't import each other.** `make test` runs Swift's import check as an error. A deliberately bad import failed the build, as it should.
- **The shell knows one module by name.** Settings has an "Open the design gallery" button, which turns itself off when the gallery isn't registered. The shell finds the Assistant by its iPhone placement and the home screen by sidebar order, not by ID.

## Consequences
- **Adding a module** means a new feature target and one line in `AppModules.all`.
- **The contract grows with the phases,** as PLAN.md §7.3 plans: dashboard cards, a search provider, AI tools, alert sources, a settings pane, and database migrations and synced tables. Each addition has a default that does nothing, so existing modules don't change.
- **`AnyView` sits only at each module's root,** where it costs little. Views inside a module stay concrete. The module-switch budget (≤ 100 ms, PLAN.md §13) is the check.
- **Modules are created at launch,** so their `init`s stay cheap and do nothing else.
- **Not built yet:** keeping each module's place when switching away, and restoring it after a relaunch. Both come with the first module that needs them (Phase 1).
- **Revisit** if a module needs something only the shell can do. It should get it through `ModuleContext` or a new part of the contract, never by importing the shell.
