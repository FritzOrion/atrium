# Design tokens: "Glass & depth" (the default theme)

The `DesignSystem` target in `Packages/AtriumKit` is now the source of truth for Atrium's look (`GlassAndDepthTheme.swift`), and this file documents it. Change both together. The approved mockup ([`dashboard-mockup.html`](dashboard-mockup.html)) shows these tokens in use, and the in-app Design Gallery shows the real components with live contrast ratios.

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
- **Every theme must pass** automated contrast tests (`DesignSystemTests/ThemeContrastTests.swift` checks the luminance and contrast rules below), and gets its own snapshot tests.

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

Each palette also has a `glow` for the Today hero's soft radial light: dawn `#FF9A62`, day `#7FA6FF`, dusk `#FF7FB0`, night `#7C74FF`. It peaks at 10% (`surface.heroGlowOpacity`), not the mockup's 26%: at that strength, secondary text under it fell below 4.5:1. Increase Contrast and Reduce Transparency remove it.

**Rules:**
- **Luminance:** every mesh color must have a relative luminance ≤ 0.017. All of the above pass.
- **Motion:** the mesh is static or drifts very slowly (a loop of 90 s or more). It's static under Reduce Motion and Low Power Mode.
- **Time of day:** the dashboard's hero modes map to the palettes: Morning → dawn, Day → day, Evening → dusk, Night → night. A palette change eases over about 2 s.

### Surfaces, text and lines
| Token | Value | Use |
|---|---|---|
| `surface.card` | white 7.5% → 4.8% (top → bottom gradient) over the canvas (≈ `#16171B` on base) | Dashboard and module cards |
| `surface.hero` | white 10% → 5.2%, plus the palette's `glow` at 10% | The Today hero |
| `surface.raised` | white 9% | Hover, drag, focused card |
| `surface.inset` | black 25% | Wells, inputs |
| `surface.control` | white 8% (the mockup's 10% left accent labels below 4.5:1 on the hero) | Small buttons and pills |
| `surface.chip` | white 7% | Tags and count badges |
| `surface.track` | white 10% (25% under Increase Contrast) | The unfilled part of rings and bars |
| `surface.scrim` | black 35% | Behind the ⌘K palette |
| `surface.opaque` / `opaqueRaised` | `#16171B` / `#1E1F24` | Reduce Transparency fallbacks |
| `stroke.hairline` | white 10% → 4% (top → bottom gradient), 1 pt | Card edges (decorative) |
| `stroke.raised` | white 14% | Raised cards and the hero |
| `stroke.strong` | white 40% (≈ 3.7:1) | Increase Contrast, focus rings |
| `stroke.control` | white 6% | The edge of a small control |
| `stroke.highlight` | white 35%, fading out by the middle | Light catching a primary button's top edge |
| `stroke.rule` | white 28% | Decorative rules, such as either side of "That's all for today." |
| `separator` | white 12% | Dividers |
| `text.primary` | `#F5F5F7` | ≥ 11:1 on all cards |
| `text.secondary` | white 60% (75% under Increase Contrast) | ≥ 5.4:1 |
| `text.secondaryOnFill` | white 75% | Secondary text on anything brighter than a card: chips, badges, controls, and glass, which brightens what's under it |
| `surface.selection` | white 14% (21% under Increase Contrast) | The selected sidebar row, palette row or switch segment, as in the mockup |
| `status.success` / `warning` / `danger` / `info` | `#4ADE80` / `#FBBF24` / `#FF6B6B` / `#60A5FA` | Always paired with an icon shape. `danger` is ≈ 4.5:1 on the worst card, so use it for icons, badges and larger text. |
| `status.dangerText` | `#FF9E9E` | The label of a button that destroys something, such as "Remove". The system draws those on brighter fills than a card, where `danger` measured 3.8:1. |

### Module accents
Each module has three tokens:
- `accent` for text and icons. All are ≥ 5.2:1 on the worst-case card.
- `fill` for filled or prominent buttons.
- `onFill` for the label on that fill. All pairs are ≥ 4.5:1.

From those, a theme derives (and may override):
- `accentHighContrast`: the accent lifted 35% toward white, used under Increase Contrast.
- `tint`: the accent at 15%, a soft fill behind a chip or a module glyph. `tintStroke` (25%) is its edge, or `stroke.strong` under Increase Contrast.
- `onTint`: accent text and icons on anything brighter than a card (a tint, a control or the hero), lifted 35% toward white so it keeps 4.5:1 there. Plain `accent` is for cards only.

The contrast tests check every pair. In the sidebar, apply accents with `listItemTint(.fixed(…))`. The glyphs are suggestions; check them in the SF Symbols app.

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
| Neutral (shell actions with no module) | — | `#C7CBD4` | `#3A3C44` | `#F5F5F7` |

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

## 4. Spacing and layout (4-pt base)
| Token | Value |
|---|---|
| `spacing.xxSmall` · `xSmall` · `small` · `medium` · `large` · `xLarge` · `xxLarge` | 2 · 4 · 8 · 12 · 16 · 24 · 32 pt |
| `spacing.cardPadding` / `cardPaddingTight` | 16 pt / 11 pt (tight groups) |
| `spacing.gutter` | 12 pt (compact width, iPhone), 16 pt (iPad, Mac) |
| `spacing.contentInset` | 16 pt (compact width), 24 pt (iPad, Mac) |

Between bezeled controls leave about 12 pt (`medium`), and around unbezeled controls about 24 pt (`xLarge`).

| Metric | iPhone and iPad | Mac | Use |
|---|---|---|---|
| `minimumHitTarget` | 44 pt | 28 pt | Every tappable control |
| `primaryButtonHeight` / `miniButtonHeight` | 44 / 30 pt | 38 / 24 pt | Buttons |
| `segmentHeight` | 32 pt | 28 pt | The time-of-day switch |
| `dashboardColumnMinWidth` | 150 pt (compact), 230 pt | 160 pt (compact), 230 pt | Dashboard columns; larger text widens them |
| `dashboardRowMinHeight` | 150 pt | 158 pt | Dashboard rows |
| `contentMaxWidth` / `readableMaxWidth` | 1400 / 560 pt | 1400 / 560 pt | A screen's content / a column of text |
| `heroSideColumnWidth` / `heroSideBySideMinWidth` | 300 / 680 pt | 300 / 680 pt | The hero's side column, and the width it needs beside it |

## 5. Typography
Use system text styles. iOS respects Dynamic Type. macOS has no Dynamic Type, so Atrium offers an in-app content scale from 90% to 130%.

| Token | Mac (size/leading) | iOS (default) | Use |
|---|---|---|---|
| `display` | 34 Semibold | Large Title 34/41 Bold | Hero greeting and time |
| `title1` | 22 Bold | 28/34 Bold | Module titles |
| `title2` | 17 Bold | 22/28 Bold | Section headers |
| `cardTitle` | 15 Semibold | 17/22 Semibold (Headline) | Card titles |
| `body` | 14 | 17/22 | Content |
| `callout` | 12 | 16/21 | Secondary rows |
| `footnote` | 11 | 13/18 | Timestamps, "Updated" |
| `caption` | 11 Medium | 12/16 | Labels |
| `journal` | New York 15 | New York 17/26 | Journal entries and reflection prompts |
| `code` | SF Mono 12 | SF Mono 15/20 (Subheadline) | Code, IDs |
| `codeDisplay` | SF Mono 20 Semibold | SF Mono 22/28 Semibold (Title 2) | Codes the owner copies by hand, such as the recovery code |

Nothing is smaller than 11 pt. Big numbers aren't a text role: `AtriumMetric` draws them in SF Pro Rounded Semibold with monospaced digits, 44 pt on iOS (it grows with Dynamic Type) and 40 pt on the Mac.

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
In dark mode, shadows don't show elevation. Lift comes from luminance plus the stroke, so surfaces cast no shadow.

Spike C3 measured it ([ADR 0022](../decisions/0022-legible-and-smooth-glass.md)). On the dark canvas, the cards' shadows changed pixels by at most 6 of 255 steps, with translucent cards and with opaque ones under Reduce Transparency. Yet they nearly doubled the time the system took to draw a scroll's slowest frames.
- **Card:** `surface.card` + hairline.
- **Raised or dragged:** white 9% fill + `stroke.raised` + scale 1.02.
- **Hero:** `surface.hero` + `stroke.raised`.
- **Primary button:** a glow in its own fill color at 38% (radius 11, y 8), only while enabled. (SwiftUI's shadow radius is about half a CSS blur.) The glow is a drop shadow of the capsule's fill alone. The `.shadow` modifier would give the label and every other layer inside the button a shadow too, and that made gallery scrolls late ([ADR 0022](../decisions/0022-legible-and-smooth-glass.md#follow-up-what-slowed-scrolling)).

## 9. Accessibility checklist (every theme, every screen)
- [ ] **Accessibility settings:**
  - Test with Reduce Transparency, Increase Contrast (each alone and both together), Reduce Motion, Bold Text and Button Shapes.
  - Test at both ends of the Liquid Glass slider (Clear and Tinted).
  - Reduce Transparency switches to opaque fills and a solid canvas.
  - Increased contrast switches to strong strokes and increased-contrast accents.
- [ ] **Contrast:**
  - Text meets ≥ 4.5:1, or ≥ 3:1 when it is large (≥ 18 pt, or ≥ 14 pt bold). Aim for 7:1 on small custom text.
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
