# Design tokens: "Glass & depth" (the default theme)

Until the `DesignSystem` package exists, this file is the source of truth for HQ's look. After that, the package is the source, and this file documents it. The approved mockup ([`dashboard-mockup.html`](dashboard-mockup.html)) shows these tokens in use.

## How theming works
See [ADR 0012](../decisions/0012-themeable-design-system.md).
- **Views use semantic tokens** (`surface.card`, `text.secondary`, the Journal accent), never raw values.
- **A theme supplies the values.** "Glass & depth" is the default, and for now the only theme.
- **A theme may change:**
  - the canvas palettes
  - surface and stroke opacities
  - module accents
  - glass tint and intensity
  - corner radii and motion curves
  - the display and journal type families
- **A theme may not change:**
  - the semantic roles
  - the contrast minimums
  - the accessibility behaviors (§9)
  - the rule that color is never the only signal
  - the rule that Liquid Glass stays on chrome
- **Every theme must pass** automated contrast tests, and gets its own snapshot tests.

## 1. Color

### Canvas
The canvas is dark-only. Still define light variants so system glass can adapt.

| Token | Value |
|---|---|
| `canvas.base` | `#07080C` |
| `canvas.mesh.dawn` | `#0B0A10` · `#241226` · `#2A140F` · `#1E1030` · `#121826` |
| `canvas.mesh.day` | `#080B10` · `#10213A` · `#0B232C` · `#141833` · `#0A2633` |
| `canvas.mesh.dusk` | `#09080D` · `#2A140F` · `#1E1030` · `#2A0F24` · `#141833` |
| `canvas.mesh.night` | `#07080C` · `#141833` · `#1E1030` · `#0B232C` · `#0A0F1E` |

**Rules:**
- **Luminance:** every mesh color must have a relative luminance ≤ 0.017. All of the above pass.
- **Motion:** the mesh is static or drifts very slowly (a loop of 90 s or more). It's static under Reduce Motion and Low Power Mode.
- **Time of day:** the dashboard's hero modes map to the palettes: Morning → dawn, Day → day, Evening → dusk, Night → night. A palette change eases over about 2 s.

### Surfaces, text and lines
| Token | Value | Use |
|---|---|---|
| `surface.card` | white 6% over the canvas (≈ `#16171B` on base) | Dashboard and module cards |
| `surface.raised` | white 9% | Hover, drag, focused card |
| `surface.inset` | black 25% | Wells, inputs |
| `surface.opaque` | `#16171B` | Reduce Transparency fallback |
| `stroke.hairline` | white 10% → 4% (top → bottom gradient), 1 pt | Card edges (decorative) |
| `stroke.strong` | white 40% (≈ 3.7:1) | Increase Contrast, focus rings |
| `separator` | white 12% | Dividers |
| `text.primary` | `#F5F5F7` | ≥ 11:1 on all cards |
| `text.secondary` | white 60% (75% under Increase Contrast) | ≥ 5.4:1 |
| `text.tertiary` | white 45% | Large or non-essential text only |
| `status.success` / `warning` / `danger` / `info` | `#4ADE80` / `#FBBF24` / `#FF6B6B` / `#60A5FA` | Always paired with an icon shape. `danger` is ≈ 4.5:1 on the worst card, so use it for icons, badges and larger text. |

### Module accents
Each module has three tokens:
- `accent` for text and icons. All are ≥ 5.2:1 on the worst-case card.
- `fill` for filled or prominent buttons.
- `onFill` for the label on that fill. All pairs are ≥ 4.5:1.

Store each as an asset-catalog color with an increased-contrast variant. In the sidebar, apply them with `listItemTint(.fixed(…))`. The glyphs are suggestions; check them in the SF Symbols app.

| Module | Glyph | `accent` | `fill` | `onFill` |
|---|---|---|---|---|
| Today | `sun.horizon` | `#93AEFF` | `#3A6BF5` | white |
| Assistant | `sparkles` | `#BFA3FF` | `#7C4DEB` | white |
| Planner & Habits | `calendar.day.timeline.left` | `#5EDB9A` | `#5EDB9A` | `#0A0B10` |
| Tasks & Notes | `checkmark.circle` | `#64B5FF` | `#0A72D9` | white |
| Calendar | `calendar` | `#FF8A80` | `#D93A30` | white |
| Booking | `link.badge.plus` | `#3FD3C6` | `#3FD3C6` | `#0A0B10` |
| Important | `bell.badge` | `#FFD15C` | `#FFD15C` | `#0A0B10` |
| Email | `envelope` | `#6FCDF7` | `#6FCDF7` | `#0A0B10` |
| News | `newspaper` | `#FFA66B` | `#FFA66B` | `#0A0B10` |
| Workouts | `figure.strengthtraining.traditional` | `#C6F45A` | `#C6F45A` | `#0A0B10` |
| Brain Training | `brain.head.profile` | `#FF8AC6` | `#D0347F` | white |
| Journal | `book.closed` | `#E3AEFF` | `#9B45D6` | white |
| Insights & Reviews | `chart.line.uptrend.xyaxis` | `#F2C48D` | `#F2C48D` | `#0A0B10` |

**Where accents go:**
- the module's glyph, in the sidebar and on its dashboard cards
- key data marks (rings, bars)
- the selection highlight
- the module's single primary action, as a glass tint or fill
- a subtle canvas hue shift

**Where they never go:** large glass surfaces, or several controls on the same screen.

## 2. Materials
| Tier | What | Implementation |
|---|---|---|
| **Chrome** | Sidebar, toolbars, tab bar, inspector | System Liquid Glass (standard components, no custom backgrounds) |
| **Floating controls** | ⌘K palette, floating action clusters, capture panel | `glassEffect(.regular…)` in a `GlassEffectContainer`, with at most one tinted primary action |
| **Content** | Cards, lists, widgets | Smoked fills (`surface.card`/`surface.raised`), not glass. Standard `Material` blur only where content actually scrolls behind. |
| **Media overlays** | Controls over photos or news images | `Glass.clear` plus a 35% dim when the media is bright |
| **Modal** | Sheets, popovers | System presentation (glass), with no custom backgrounds |

## 3. Corner radii (concentric)
| Token | Value | Use |
|---|---|---|
| `radius.window` | system | macOS 27 uses a uniform radius |
| `radius.card` | 20 pt (iPhone/iPad) · 18 pt (Mac) | Dashboard cards; `ConcentricRectangle` where nested |
| `radius.inner` | `radius.card − padding` (e.g. 20 − 12 = 8) | Tiles and images inside cards |
| `radius.control` | capsule | Buttons and pills (the system default) |
| `radius.field` | 10 pt | Inputs, list rows |
| `radius.chip` | 6 pt | Tags, small badges |
| `radius.panel` | 24 pt | ⌘K palette, hero |

## 4. Spacing (4-pt base)
`2 · 4 · 6 · 8 · 12 · 16 · 20 · 24 · 32 · 40 · 48 · 64`

| Where | Spacing |
|---|---|
| Card padding | 16 pt (11 pt for tight groups) |
| Grid gutter | 12 pt (iPhone), 16 pt (iPad/Mac) |
| Window content inset | 24 pt (Mac), 16 pt (iPhone) |
| Between bezeled controls | about 12 pt |
| Around unbezeled controls | about 24 pt |

## 5. Typography
Use system text styles. iOS respects Dynamic Type. macOS has no Dynamic Type, so HQ offers an in-app content scale from 90% to 130%.

| Token | Mac (size/leading) | iOS (default) | Use |
|---|---|---|---|
| `display` | 34/40 Semibold | Large Title 34/41 Bold | Hero greeting and time |
| `metric.xl` | 40 Rounded Semibold, monospaced digits | 44 Rounded Semibold | Readiness, streaks |
| `title1` | 22/26 Bold | 28/34 Bold | Module titles |
| `title2` | 17/22 Bold | 22/28 Bold | Section headers |
| `cardTitle` | 15/20 Semibold (Title 3) | 17/22 Semibold (Headline) | Card titles |
| `body` | 13/16 (consider 14 in dashboards) | 17/22 | Content |
| `callout` | 12/15 | 16/21 | Secondary rows |
| `footnote` | 10/13 | 13/18 | Timestamps, "Updated" |
| `caption` | 10/13 Medium | 12/16 | Labels; never below 11 pt on iOS |
| `journal.body` | New York 15/22 | New York 17/26 | Journal entries |
| `code` | SF Mono 12/16 | SF Mono 15/20 | Code, IDs |

Families: SF Pro for the interface, SF Pro Rounded for numbers, New York for the journal and reflection prompts, and SF Mono for code. Weights stay between Regular and Bold.

## 6. Motion
| Token | SwiftUI | Use |
|---|---|---|
| `motion.micro` | `.snappy(duration: 0.18)` | Checks, toggles |
| `motion.standard` | `.smooth(duration: 0.32)` | Expand/collapse, in-module navigation |
| `motion.emphasized` | `.spring(duration: 0.45, bounce: 0.15)` | Hero swap, entering edit mode |
| `motion.celebrate` | `.bouncy(duration: 0.5)` | Milestones only (7/30/100-day streaks, PRs) |
| `motion.value` | `.contentTransition(.numericText())` | Changing numbers |
| `motion.canvas` | about 2 s palette ease; mesh drift ≥ 90 s | Time-of-day changes |
| Reduce Motion | Crossfade (0.2 s): no drift, scale or blur animation | Always |

## 7. Haptics
There's an in-app "Full / Minimal / Off" setting.

| Event | iOS / watchOS | Mac (Force Touch trackpad) |
|---|---|---|
| Task or habit done | `.success` | — |
| Segmented control or time scrub | `.selection` | — |
| Drag pick-up / drop in edit mode | `.impact(weight: .light)` / `.impact(weight: .medium)` | `.alignment` on snap |
| Over-planned day, destructive confirm | `.warning` / `.error` | — |
| Streak milestone or PR | One short Core Haptics "rise" (≤ 0.6 s) | — |
| Watch focus or workout start/stop | `.start` / `.stop` | — |

Never use haptics for passive data changes.

## 8. Elevation
In dark mode, shadows alone don't show elevation. Lift comes from luminance plus the stroke.
- **Card:** white 6% fill + hairline + shadow (black 40%, blur 24, y 8).
- **Raised or dragged:** white 9% fill + white 14% stroke + shadow (black 50%, blur 32, y 16) + scale 1.02.

## 9. Accessibility checklist (every theme, every screen)
- [ ] **Accessibility settings:**
  - Test with Reduce Transparency, Increase Contrast (each alone and both together), Reduce Motion, Bold Text and Button Shapes.
  - Test at both ends of the Liquid Glass slider (Clear and Tinted).
  - Reduce Transparency switches to opaque fills and a solid canvas.
  - Increased contrast switches to strong strokes and increased-contrast accents.
- [ ] **Contrast:**
  - Text meets ≥ 4.5:1 at ≤ 17 pt, and ≥ 3:1 at ≥ 18 pt or bold. Aim for 7:1 on small custom text.
  - Interactive boundaries meet ≥ 3:1 under Increase Contrast.
- [ ] **Glass:**
  - No text sits directly on glass over unpredictable imagery without a scroll-edge effect or dimming.
  - Clear glass appears only over media.
- [ ] **Signals:** color is never the only signal. Pair the module glyph with a label, and status colors with icon shapes.
- [ ] **Hit targets:** ≥ 44×44 pt on iOS, ≥ 28×28 pt on Mac (minimum 20).
- [ ] **Motion:**
  - Animations can be cancelled.
  - Nothing loops behind text.
  - Meaning never depends on motion.
- [ ] **Haptics** are optional and duplicate visual feedback.
- [ ] **Dashboard VoiceOver:**
  - one summarized label per card and a heading per card
  - custom actions for reordering
  - accessibility descriptions on charts
- [ ] **Text size:**
  - Dynamic Type works up to AX5 on iOS, and widgets reflow.
  - The Mac content scale works.
- [ ] **Inactive windows** dim their accents (`appearsActive`).
- [ ] **Real-world check** in bright sunlight and at low brightness.
