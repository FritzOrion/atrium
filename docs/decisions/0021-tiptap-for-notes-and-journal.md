# 0021: Tiptap for notes and the journal (spike C2)

- **Status:** Accepted (chosen on the Mac and checked on the iPhone simulator; the owner's feel test on iPhone and iPad waits for a test app there)
- **Date:** 2026-12-21
- **Deciders:** owner, Claude

## Context
Notes and the journal need a rich-text editor ([PLAN.md §5.3](../PLAN.md#53-tasks--notes) and [§5.12](../PLAN.md#512-journal)). It handles headings, lists, checklists, quotes, code, tables, photos, voice notes and links to other HQ items. A `/` menu adds blocks, and a `[[` menu adds links. Talk writes what the owner says as they speak (D23). The editor runs on the Mac, iPhone and iPad. Short fields, such as a task's title, use the system's own text fields and aren't part of this decision.

The plan names the editor as the hardest UI component ([PLAN.md §15](../PLAN.md#15-risks)). So spike C2 built both candidates to the same standard and let the owner choose ([PLAN.md §12](../PLAN.md#12-spikes)). Whichever editor won, notes are stored in HQ's database as portable blocks plus plain text ([ADR 0009](0009-notes-in-hq-database.md)).

## Options
1. **Tiptap 3 in a web view.** Tiptap is an editor built on ProseMirror, an open-source editing engine. HQ ships the editor's page inside the app and shows it in a `WKWebView`.
   - For: one editor for the Mac, iPhone and iPad. ProseMirror's editing rules are mature, and the page can be tested in Node.
   - Against: text input goes through WebKit, not the system's own text views. The page and Swift talk through a bridge. WebKit runs the page in a separate process, which costs memory and a first load. The repo gains a JavaScript build.
2. **TextKit 2 in a native text view.** TextKit 2 is Apple's own text system.
   - For: the system's own text input on every device. There's no separate process and no JavaScript.
   - Against: the Mac's text view (`NSTextView`) differs from the iPhone's and iPad's (`UITextView`). So the view, keyboard handling, table editing and menus are written twice. Tables, photos, voice notes and note links need custom layout and drawing. On the Mac alone, the spike needed eight workarounds, listed at the end.

## Decision
Option 1. Notes and the journal use Tiptap in a web view, on the Mac, iPhone and iPad.

The owner wrote in both editors on the Mac without knowing which was which, and found that both looked right. They asked for the one that performs best across the Mac and the iPhone:
- On the Mac, both editors kept up with typing. Each keystroke's work took about 5 ms at most, well inside one frame. Tiptap did less work per keystroke, opened long notes in about half the time, and read them back about a millisecond sooner. TextKit 2 opened short notes slightly sooner. Both read short notes back in under a millisecond.
- Tiptap is the only one of the two that runs on the iPhone. The same page passes the same 81 behaviors on the iPhone simulator. TextKit 2's editor would have to be written again for the iPhone before it could be measured there, because 19 of its 20 source files use the Mac's AppKit.

## Result

### How the test was run
- The test app showed the editors as A and B, assigned at random. The owner learned which was which only after the choice was made.
- Both editors shared one document model and one set of controls: the toolbar, the menus, and the `/` and `[[` menus. Their fonts, sizes, colors and spacing matched to within half a point.
- Both passed one list of 81 behaviors: Markdown shortcuts, Enter, Tab and Backspace in lists, quotes and code, links to notes, the menus, and Talk.
- Both stored the same document, `EditorDocument`, as ProseMirror-style JSON, with Markdown and plain text as exports. Every sample note came back unchanged from both.
- Talk ran in both, on the device, with Apple's `SpeechAnalyzer`. No audio was kept.
- The owner's first preference, Tiptap, came from a build in which TextKit 2 didn't yet draw photos, tables and other attachments. The owner tried both again in the fixed build, and found that both looked right.

### Speed on the Mac
These figures come from the test app's Release build on a Mac, with made-up notes. Tiptap's ranges cover 6 runs and TextKit 2's cover 3. Figures are in milliseconds. One frame on a 120 Hz display is 8.3 ms.

| | Tiptap | TextKit 2 |
|---|---|---|
| Open a 1,000-word note | 3.7–8.6 | 4.2–5.0 |
| Open a 10,000-word note | 7.1–9.1 | 15.7–17.5 |
| Read a 1,000-word note back, as saving does | 0.3–0.9 | 0.3–0.4 |
| Read a 10,000-word note back | 1.5–3.0 | 3.0–3.2 |
| Type a character, through layout | 0.1 on average, 5 at most | 0.8–1.6 median, 2.8 at most |
| Scroll, time per frame | 17, steady (no slow frames in 32) | 8.3, steady (3 slow frames in 436) |

- **Each note's first open is left out,** because it warms caches. Every read is counted.
- **A slow frame** took more than one and a half times the median frame of its scroll. Both editors count them the same way, here and on the iPhone.
- **Tiptap's clock counts whole milliseconds,** so almost every typing sample reads 0 or 1. Its average is the useful figure.
- **The typing figures cover the editor's own work up to layout.** They leave out key delivery and drawing, for both editors.
- **The two scrolling figures measure different paths.** TextKit 2's figure steps its scroll view once per display frame. Tiptap's figure steps the page from its script, and WebKit ran the page's frames close to 60 times a second (every 16–17 ms), even though the display ran faster. In WebKit, scrolling with the trackpad or a finger runs apart from the page's script, and neither figure covers it. Tiptap's scrolling of the 10,000-word note wasn't measured on the Mac, because the window left the screen during the run.
- **Three runs are left out.** One ran while the Mac was compiling, one ran under a profiler, and one ran before the test app kept macOS's App Nap from slowing it in the background.

### Speed on the iPhone simulator (Tiptap only)
These figures come from the same steps on the iPhone 18 Pro simulator, iOS 27.3, in 3 runs, with the page laid out at the phone's width. The simulator runs on the Mac's processor, so they show how iOS's WebKit handles the page, not how fast an iPhone is. The Swift side was a debug build, which may make the open and read figures slightly high.

| | Tiptap |
|---|---|
| The first open, while WebKit starts the page | 337–363 |
| Open a 1,000-word note | 3.7–5.8 |
| Open a 10,000-word note | 10.1–13.1 |
| Read a 1,000-word note back | 0.4–2.1 |
| Read a 10,000-word note back | 2.0–3.7 |
| Type a character, through layout | 0.1 on average, 4 at most |
| Scroll, time per frame | 16–17, steady (no slow frames in 1,139) |

### Not tested yet
- **Typing on the iPhone and iPad themselves:** the on-screen keyboard, autocorrect, selection handles and dictation. That's the owner's feel test on their own devices, which needs a test app installed there, through the Apple Developer Program or Xcode's free 7-day signing.
- **The memory that WebKit's process uses for the page.**

## Consequences
- **One editor on every device.** Phase 1B builds the page, and its Swift host for the Mac, iPhone and iPad, in HQKit's `Editor` target. The page's TypeScript source goes in `web/` with its lockfile. `make check` builds and tests the page in Docker (`node:24-slim`, with no network).
- **HQ's own page is the one exception to "never script".** Vendor pages stay unscripted ([ADR 0020](0020-chatgpt-and-claude-tabs.md)). The editor's page is HQ's own code, so Swift calls it, and it sends messages back through one message handler. In return, the page:
  - ships inside the app, and loads only from the app's bundle and HQ's file store, through two custom URL schemes
  - has a content security policy that allows nothing else, so it can't reach the network
  - can't go anywhere, because HQ refuses every navigation
  - keeps no website data on disk
  - opens in Safari's Web Inspector only in debug builds
- **Notes don't depend on the editor.** The stored format is `EditorDocument`: blocks in ProseMirror-style JSON, with Markdown and plain text made from them ([ADR 0009](0009-notes-in-hq-database.md)). A different editor on one device later wouldn't change any stored note.
- **The 81 behaviors become the `Editor` target's tests,** and run on the Mac and the iPhone simulator.
- **Dependencies.** Tiptap 3.35 and ProseMirror bring 48 packages at run time, all under the MIT license. A lockfile pins them, and the build bundles them into one file of about 500 KB inside the app. Nothing loads from the network while HQ runs.
- **Xcode Cloud can't run Docker.** So Phase 1B either commits the built page, with a check in `make check` that it matches its source, or builds the page in `ci_post_clone.sh`.
- **Talk writes into the page through the bridge,** as it did in the spike.
- **Costs to manage:**
  - The first open after launch waits about a third of a second on the iPhone simulator, while WebKit starts the page. HQ keeps one editor page loaded, so opening a note takes milliseconds.
  - iOS can end WebKit's process to free memory. The editor saves as the owner types, and reloads the page when WebKit reports that its process ended.
  - A page needs a `viewport` tag. Without one, iOS lays the page out 980 pixels wide and shrinks it to fit.
- **Revisit** if the feel test on iPhone or iPad finds typing or selection problems that the page can't fix. The fallback is a native TextKit 2 editor on that device, which the stored format allows. Revisit too if WebKit's text input gets worse.

### What we learned about TextKit 2 (macOS 27)
These are the workarounds that the spike's TextKit 2 editor needed, kept for anyone who revisits this decision:
- An attachment draws only if its class overrides `viewProvider(for:location:textContainer:)`, even with an override that returns nil.
- With a fixed line height L and a positive `.baselineOffset` o, each line becomes L − o tall. A negative offset is ignored.
- A paragraph's `lineSpacing` goes above each of its lines, except the document's first line.
- An inline attachment that reaches more than about (|descender| − 1.9 pt) below the baseline makes its line taller.
- An `NSTextView` subclass that overrides `draw(_:)` silently gets TextKit 1 from `init(frame:)`. Use `init(usingTextLayoutManager: true)`.
- With a fixed line height and a baseline offset, TextKit 2 sets wrapped lines about 2.4 pt closer together than TextKit 1.
- `NSAttributedString.draw(with:options:)` sets San Francisco 1 pt higher than either text system lays out the same text.
- AppKit smooths fonts unless told not to, which makes text look heavier than WebKit's.
