# 0020: ChatGPT and Claude tabs (spike C1)

- **Status:** Accepted (built; the 30-day sign-in test starts when the owner signs in)
- **Date:** 2026-12-20
- **Deciders:** owner, Claude

## Context
The Assistant's first layer puts the owner's own ChatGPT and Claude accounts in HQ as tabs, each with its own saved sign-in ([PLAN.md §5.2](../PLAN.md#52-assistant-ai-hub)). Spike C1 asks whether they stay signed in, with file uploads and the microphone working. It passes when at least one way of signing in lasts 30 days for each service. The fallback is the vendors' own apps ([PLAN.md §12](../PLAN.md#12-spikes)).

What bounds the design:
- **HQ never scripts the vendors' pages** (CLAUDE.md, "Web views"). Their terms forbid automating them, and reading a page would put chat content within HQ's reach. HQ only shows them.
- **Google refuses to sign anyone in inside an app's web view** (`disallowed_useragent`, since 2021). An account that signs in with Google needs another way in: email with the same address, or Apple where the site offers it. Disguising the web view as a browser to get past this would break Google's rules, so HQ doesn't. Passkeys and the sites' notifications are also limited inside an app ([PLAN.md §15](../PLAN.md#15-risks)).
- **A saved sign-in opens the account,** so it must stay on the device, out of iCloud and device backups, and be easy to forget.
- **Chat addresses hold conversation IDs,** so HQ never logs or stores a tab's address.

## Options
1. **SwiftUI's `WebView` and `WebPage`.** The newest API, and observable. But it has no hook for a window a page opens, which Sign in with Apple uses, or for downloads, so a sign-in could fail without HQ being able to explain why.
2. **`WKWebView` in a small representable,** with HQ as its navigation and UI delegate. It has every hook the tabs need: windows a page opens, the Mac's file picker, the microphone's permission, page dialogs, downloads, and a persistent store for each site (`WKWebsiteDataStore(forIdentifier:)`). The cost is some AppKit and UIKit bridging.
3. **Only open the vendors' apps or the browser** (the spike's fallback). Everything works there, Google sign-in and passkeys included, but the chats leave HQ.
4. **`SFSafariViewController` or `ASWebAuthenticationSession`.** iPhone and iPad only, and neither can sit in a tab: both show a page briefly over the app.

## Decision
Option 2, with option 3 one click away: **Open in Browser** is always in the tab's menu.
- **Three targets:**
  - `EmbeddedSites` is portable, so Docker tests it too. It holds each site's description (its home page, own domains, sign-in pages and store ID), the rules for where a navigation goes (`decide`), which pages may use the microphone, and the sign-in record.
  - `WebEmbedding` holds `WebTab`, which runs a `WKWebView` by those rules, and the view that hosts it.
  - `AIHub` holds the Assistant module: the ChatGPT | Claude switch, the toolbar, the notices and the Sign-in Test screen.
- **HQ only shows the pages.** There are no user scripts, no `evaluateJavaScript`, no message handlers and no changed user agent. HQ decides where a navigation goes from its address and kind alone.
- **Each site has a store of its own,** with a fixed ID, so the two sign-ins never mix and each can be forgotten alone. A store's ID never changes, or its tab would start signed out.
- **Where navigations go:**
  - The site's own pages and sign-in pages (its own, Apple's or Microsoft's) stay in the tab.
  - A link the owner clicks to another website opens in their browser, and a `mailto:` link in their mail app.
  - Redirects stay in the tab wherever they lead, because signing in passes through several sites. While the tab shows another website, an address bar names it.
  - A sign-in window a page opens, such as Sign in with Apple's, shows as a sheet over the tab, with its address.
  - Google's sign-in page is refused with an explanation: sign in with the same email address, or with Apple.
  - Downloads are refused for now, with an offer to open the page in the browser.
- **Uploads** use the system's picker. On the Mac, the sandbox lets HQ read only the files the owner picks. The picker on iPhone and iPad offers to take a photo, so HQ has a camera usage description, but pages never get the camera itself.
- **The microphone** is granted only to the site's own secure pages, in the tab itself: never to a sign-in window or another site's frame. The system asks the owner the first time. The camera is always refused, because nothing planned needs it.
- **A page's alert or question** shows as HQ's own alert, naming the site that asked. A page that asks again while one shows gets "no".
- **A question from ⌘K** shows above the page with a Copy button. HQ never types it into the chat. A link from outside HQ can choose a tab but can't bring a question (rule 5).
- **A page that stops working** reloads once. If it stops again within a minute, the tab waits for the owner to reload it.
- **Forget Sign-in…** deletes the tab's whole store (cookies, storage and caches) and its part of the sign-in record, then reloads.

### Where the tabs' data lives
- WebKit keeps each store in `Library/WebKit/<bundle ID>/WebsiteDataStore/<store ID>`, inside HQ's container. WebKit's other caches are in `Library/Caches`, which backups skip.
- On iPhone and iPad, each tab keeps `Library/WebKit` out of device backups before it loads anything, as HQ does for its database's folder ([ADR 0018](0018-encryption-keys-and-recovery-code.md#where-hqs-database-lives)). A restored device signs in again.
- **The sign-in record** is `sign-in-record.json`, next to HQ's database and out of device backups with it.
  - Each event is a site ID, what happened (a sign-in page appeared, the owner signed in, or the tab was used that day) and its date. It never holds an address, page content or anything typed.
  - It keeps at most 2,000 events, which is years of daily use.
  - More › Sign-in Test shows each site's longest sign-in against the 30-day goal.
- **The record has limits,** so the owner's own account of the 30 days settles any doubt:
  - ChatGPT works signed out, so it shows a sign-in page only when the owner asks for one.
  - An abandoned sign-in that returns to the site looks like one that finished.
  - Signing out on purpose counts as a sign-in needed.

### The test copy on the Mac
`make signin-test-app` builds a Release copy named "HQ Sign-in Test" into `~/Applications`. It has its own bundle ID suffix and link scheme, so its sign-ins live in a container of its own, and rebuilding HQ during the 30 days can't touch them. Until the Apple Developer Program, every build is signed ad hoc, so macOS may treat a rebuilt copy as a different app and ask before it opens the old copy's data. The test copy is rebuilt only to fix the test itself.

## Result
Built and checked on 2026-12-20:
- **Unit tests** cover the navigation rules, page kinds, the microphone rule, the sign-in record and its file, and the Assistant's links, commands and Sign-in Test wording. The portable ones also run in Docker.
- **WebKit tests** run real web views on the Mac and on the iPhone simulator, with pages loaded from strings and no network. They cover loading, links that leave the site, a refused download, a refused Google sign-in window, a sign-in window opening and closing, alerts and questions, and the record noting pages a script shows.
- **Snapshot tests** cover the Sign-in Test screen at each stage and the notices above a tab, with made-up records, in dark mode, Increase Contrast, Reduce Transparency and a large text size.
- **On the iPhone simulator,** both tabs load. Each store sits in its own folder under `Library/WebKit`, which carries the backup-exclusion attribute, as does HQ's folder with the sign-in record. The record held only site IDs, kinds and dates.
- **Waiting on the owner:** signing in to each tab in the test copy, trying an upload and the microphone in each, then 30 days of normal use. The result updates this section.
- **Not tested automatically:** WebKit drops a `mailto:` link that a script clicks before it asks HQ, so only the rule's unit tests cover mail links. One needs a check by hand.

## Consequences
- **Both chats are in one place,** inside HQ's design. The tabs look plain until Phase 1B's mockup.
- **Rules for every embedded site:**
  - A new site gets an `EmbeddedSite` with a new random store ID. Tests pin the existing IDs.
  - No scripting, and no user-agent change to get past Google.
  - A tab's address is never logged or stored. `Log.web` logs only error domains and codes.
  - A new place data can go updates the data map and the in-app list (rule 10). This spike moved the tabs to "in use".
- **Switching modules on the Mac and iPad reloads the tabs,** because the shell rebuilds a module's view. The iPhone's Assistant tab keeps its pages.
- **iPhone and iPad testing waits for the Apple Developer Program,** which installing HQ on them for 30 days needs.
- **Phase 1B** builds the tabs properly: the design mockup, tabs that stay alive across module switches, downloads, "Send to ChatGPT/Claude" and keyboard shortcuts.
- **Revisit** if neither email nor Apple sign-in lasts 30 days for a service: that service then opens in its own app or the browser, the spike's fallback. Revisit too if Google allows sign-in inside apps, or a vendor offers a supported way to embed its chat.
