# 0012: A themeable design system, with "Glass & depth" as the default theme

- **Status:** Accepted
- **Date:** 2026-12-17
- **Deciders:** owner, Claude

## Context
The owner approved the "Glass & depth" dashboard mockup ([`dashboard-mockup.html`](../design/dashboard-mockup.html)), but expects to adjust the theming later.

## Options
1. **Hard-code the approved look.** The fastest start, but any theme change becomes a sweep through every view.
2. **A single set of tokens.** Better, but values and meanings are fused, so a new palette risks breaking contrast.
3. **Semantic tokens supplied by a theme.** Views name roles; themes supply values within guardrails.

## Decision
Option 3.
- **`DesignSystem` exposes semantic tokens:**
  - canvas, surface, stroke, text and status
  - module accents
  - materials, radii, spacing, type, motion, haptics and elevation
- **Values come from a `Theme`**, provided through the SwiftUI environment. "Glass & depth" is the default theme; its values are in [`tokens.md`](../design/tokens.md).
- **A theme may change:**
  - the canvas palettes, including the time-of-day set
  - surface and stroke opacities
  - module accents
  - glass tint and intensity
  - corner radii and motion curves
  - display and journal type families
- **A theme may not change:**
  - semantic roles
  - contrast minimums (≥ 4.5:1 for text; aim for 7:1 on small text)
  - the Reduce Transparency, Increase Contrast and Reduce Motion behaviors
  - the rule that color is never the only signal
  - the rule that Liquid Glass stays on chrome
- **Every theme gets checked:** automated contrast tests plus snapshot tests.

## Consequences
- Views never use literal colors, sizes or durations. This is already a rule in `CLAUDE.md`.
- A little more work in Phase 0, to set up the theme plumbing and the contrast tests.
- Theme changes later become a values change, not a refactor.
