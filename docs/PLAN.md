# Atrium: Product & Build Plan

**v1.5 · approved 17 Dec 2026, with voice added on 20 Dec 2026, the name Atrium on 22 Dec 2026, sync through Cloudflare on 25 Dec 2026 and the first version of planning the day on 31 Dec 2026.** The owner approved this plan and accepted every recommended decision ([§16](#16-decisions)). Each architectural decision is recorded as an ADR in [`decisions/`](decisions/README.md). Scope changes need the owner's OK and get recorded here. v1.2 adds voice (D23): Talk in the first Notes and Journal release, and a spoken news brief that learns, in the first News release.

This plan is built from 11 research reports, about 95,000 words with several hundred cited sources. The reports quote the owner's personal context, so they stay in the gitignored `private/research/` folder and aren't published ([ADR 0001](decisions/0001-public-repo-private-owner-area.md)). Report names below (e.g. `tech-client.md`) refer to that folder. Where the reports disagreed, this plan settles it and says so.

---

## Contents
1. [Summary](#1-summary)
2. [Requirements](#2-requirements)
3. [Principles](#3-principles)
4. [The shape of the app](#4-the-shape-of-the-app)
5. [Modules](#5-modules)
6. [Suggested extra modules](#6-suggested-extra-modules)
7. [Architecture](#7-architecture)
8. [Privacy & security rules](#8-privacy--security-rules)
9. [AI: models and monthly cost](#9-ai-models-and-monthly-cost)
10. [Design system: Glass & depth](#10-design-system-glass--depth)
11. [Roadmap](#11-roadmap)
12. [Spikes (experiments that de-risk the build)](#12-spikes)
13. [How we'll build: the quality bar](#13-how-well-build-the-quality-bar)
14. [Costs](#14-costs)
15. [Risks](#15-risks)
16. [Decisions](#16-decisions)
17. [Questions for later phases](#17-questions-for-later-phases)
18. [Owner to-dos](#18-owner-to-dos)
19. [Out of scope](#19-out-of-scope)
20. [Research index](#20-research-index)

---

## 1. Summary

**What Atrium is.** One native app for your Mac, iPhone and iPad that brings together your AI chats, journal, tasks and notes, planner and habits, calendar, booking links, email, news, important alerts, workouts and brain training. It has a dark "glass & depth" interface. Each area is a tab in the left sidebar, and a **Today** dashboard is home.

**My key recommendations**
1. **Build a native SwiftUI app** for Mac, iPhone and iPad, with Apple Watch later. Only a native app gets real Liquid Glass, widgets, Siri and Shortcuts, Apple Health and Apple's free on-device AI.
2. **Keep your personal data on your devices, and sync it sealed.** Tasks, notes, habits, journal, workouts and AI chats are encrypted on the device, then synced through a small service in your own Cloudflare account, which can't read them ([ADR 0024](decisions/0024-sync-through-cloudflare-d1.md)). Apple Health readings never go there or to iCloud.
3. **Add a small companion server (≈ $3–8/month) for what devices can't do.** It watches your mailboxes around the clock, hosts your booking page, builds the news brief and sends push alerts. It never stores your journal, tasks, notes or health data.
4. **AI proposes, you decide.** The Atrium Assistant can read your Atrium data and act on it, but every change appears as a card you approve, with undo. Dashboard numbers are always computed by code; the AI only writes the sentences around them.
5. **Show ChatGPT and Claude as logged-in tabs, and run Atrium's own assistant on pay-as-you-go API access.** Anthropic doesn't let third-party apps use a Claude subscription login. But **Claude Max includes $100 and Ultra $200 a month of API credits**, which can pay for Atrium's assistant. On those plans, top-quality AI costs nothing extra.
6. **Build our own booking pages.** It's the only option that checks all your calendars and matches Atrium's look. The ready-made tools each fall short ([§5.6](#56-booking)).
7. **Ship in phases.** Each phase ends with a TestFlight build you use every day. Phase 1 is built around the Today dashboard.

**Cost.** Infrastructure is about $8–13 a month. AI runs from about $2 a month (the cheapest models) to about $60 (Opus 5.5 everywhere, the chosen preset), and a monthly hard cap bounds it ([§9](#9-ai-models-and-monthly-cost)). The Apple Developer Program ($99 a year) is separate.

**Phases.** 0 Foundations → 1 Today → 2 Assistant → 3 Inbox → 4 Body & Mind → 5 Booking & News → 6 Depth.

**Next:** Phase 0 (Foundations). The owner's setup steps are in [§18](#18-owner-to-dos), and the approved dashboard mockup is [`design/dashboard-mockup.html`](design/dashboard-mockup.html).

---

## 2. Requirements

The owner's own answers, accounts and plans are recorded privately in `private/OWNER.md`. This is the generic version.

| Topic | Requirement | What it means for the plan |
|---|---|---|
| Devices | Mac, iPhone and iPad; Apple Watch later | A native Apple app. No Windows, Android or web version for now ([ADR 0002](decisions/0002-native-swiftui-app.md)). |
| Users | One owner | No sign-up system or multi-user features. Integrations use "personal" modes that skip app-review processes. |
| AI | Subscriptions as tabs plus a built-in assistant | A two-layer AI hub ([§5.2](#52-assistant-ai-hub)) |
| AI services | ChatGPT and Claude | Both appear as tabs. The assistant supports Claude, OpenAI and Apple's on-device model. |
| Accounts | Google (Gmail and Calendar), Microsoft 365 (personal or work/school), iCloud Mail and Calendar | Three adapters. Work or school Microsoft accounts often need IT approval ([§15](#15-risks), [ADR 0011](decisions/0011-microsoft-365-work-accounts.md)). |
| Booking | Other people book time with the owner | Calendly-style pages hosted by Atrium ([ADR 0010](decisions/0010-in-house-booking.md)) |
| Alerts | Important emails, plus calendar, tasks and bookings | No news alerts and no mirroring of other apps' notifications |
| Running cost | Low and predictable, with a hard monthly cap | Server ≈ $3–8, and sync $5. The AI preset and cap are in [§9](#9-ai-models-and-monthly-cost). The $99/yr Apple fee is separate. |
| Fitness | Apple Watch and Apple Health; existing workout history lives in spreadsheets | Apple Health integration, plus a spreadsheet importer built first |
| Brain | Log sessions from an outside brain-training program, and track chosen skills over time | A training log that works with any program, plus honest measurement |
| Dashboard | A Today dashboard as home | The Today dashboard is the center of Phase 1 |
| Style | Glass & depth, adjustable later | Liquid Glass chrome over a dark, slowly shifting gradient. The mockup is approved, and the design system is themeable ([ADR 0012](decisions/0012-themeable-design-system.md)). |

---

## 3. Principles

1. **One calm home.** Today shows what matters now and ends with "That's all for today." No endless feeds and no badge spam.
2. **Capture in two seconds, anywhere.** One box that understands plain English, on every device, by keyboard, voice, widget or share sheet.
3. **AI proposes, you decide.** Every AI action that changes something or sends something is shown as a preview you approve. Everything has undo and an audit trail. Code computes the numbers; AI phrases them.
4. **Private by default.** Personal data is readable only on your devices, and is encrypted there before it syncs. Apple Health data never goes to iCloud or the sync service. Sending journal text to a cloud AI needs your opt-in each time.
5. **You own your data.** Everything exports (Markdown, JSON, CSV, ICS, OPML). Every outside service sits behind a swappable adapter. Vendors churn: in 2026 Cal.com went closed-source and Clockwise shut down, and Pocket, Omnivore and ChatGPT Pulse have all disappeared since 2024.
6. **Native, fast, accessible.** First paint from local data in ≤150 ms. Works offline. Readable at every accessibility setting, including Reduce Transparency.
7. **Honest.** Brain-game transfer, readiness scores and "insights" are labeled with what the evidence actually supports. Correlation is called correlation.
8. **Built to grow.** Every module plugs into one contract: sidebar entry, dashboard cards, search, commands, AI tools, alerts, settings and data. That makes "more to come" cheap.

---

## 4. The shape of the app

### 4.1 Mac and iPad: the sidebar

| Group | Tabs (open in the center) | Shortcut |
|---|---|---|
| — | **Today** (dashboard) · **Assistant** | ⌘1 · ⌘2 |
| **Plan** | Planner & Habits · Tasks & Notes · Calendar · Booking | ⌘3–⌘6 |
| **Inbox** | Important · Email · News | ⌘7–⌘9 |
| **Body & Mind** | Workouts · Brain Training | ⌘K → "Go to…" |
| **Reflect** | Journal · Insights & Reviews | ⌘K → "Go to…" |

- **Daily tasks** live in **Planner & Habits**: the day plan, time blocks and recurring habits. The **to-do list and notes** live in **Tasks & Notes**.
- **Badges only where you must act:** overdue tasks, important unread mail, new bookings. News never gets a badge.
- An optional **inspector** on the right shows details, links and "Ask the Assistant about this."

### 4.2 iPhone
- **Tab bar:** **Today · Planner · Inbox · Library**, plus a prominent **✦ Assistant** button.
- **Library** holds every other module. Two slots are pinnable, for example Workouts during a training block.
- **Bottom accessory:** appears only while something is live ("Deep work 18:42", "Workout · Set 3").

### 4.3 The Today dashboard
- **An adaptive hero that changes through the day:**

  | When | Hero |
  |---|---|
  | Morning | **Plan my day**: a guided plan of about 3 minutes |
  | Day | **Now / Next** |
  | Evening | **Shut down** |
  | Night | **Rest** |
  | Sunday | **Weekly review** |

  The background palette follows the time of day: dawn, day, dusk and night.
- **A stable grid of cards.** Positions never shuffle. Each card is the same view used for the Home Screen, Lock Screen and Mac desktop widgets.
- **18 card types:**
  - Now/Next, Agenda, Top 3, Tasks due, Habits, Important, New bookings, Workout & readiness, Mood check-in
  - Journal prompt, Brain training, News briefing, Weather, Insight, Goals, Day timeline, Quick capture, AI Brief
- **AI Brief.** Three bullets written by Apple's on-device model from facts computed in code. It can't invent numbers, and each bullet links to its source. It refreshes when something material changes, such as a cancellation or a new booking.
- **Finite.** It ends with "That's all for today." At night, news and email cards are hidden.
- **Edit mode.** Resize, reorder and add cards from a gallery. Each device keeps its own layout. Weekday, Weekend and Travel profiles come later.

### 4.4 Everywhere
- **⌘K command palette:** go anywhere, run any action, search everything or ask the assistant.
- **Capture anywhere:** a global capture hotkey and a Mac menu-bar item. On iPhone: the Action button, Control Center, widgets and the share sheet.
- **One action layer (App Intents).** Each action is written once and works in the palette, Spotlight, Siri, Shortcuts and widgets.
- **Universal search** across every module, from an index on the device.
- **Link anything to anything** (task ↔ email ↔ event ↔ note ↔ journal entry), with backlinks.

---

## 5. Modules

Each module lists the apps it borrows from and what ships in its **MVP** (first usable version), **V2** and **Later**. The details, evidence and sources are in each research report.

### 5.1 Today (dashboard)
*Research: `atrium-ux-design.md` §3* · **Borrows from:** Apple's Smart Stack (one adaptive slot), ChatGPT Pulse ("That's all for today"), Sunsama (morning and shutdown rituals).
- **MVP (Phase 1):**
  - The adaptive hero and the stable grid.
  - Cards: Now/Next, Agenda, Top 3, Tasks due, Habits, Mood check-in, Journal prompt, Weather, Quick capture, Important, and the on-device AI Brief.
  - Edit mode and "Updated 7:42" freshness stamps.
  - Cards for other modules arrive with those modules.
- **V2:** dashboard profiles switched by Focus mode, an Insight card and a Goals card.

### 5.2 Assistant (AI hub)
*Research: `ai-hub.md`*

**Layer A: your subscriptions**
- **MVP:**
  - **ChatGPT and Claude as tabs**, each with its own saved login.
    - Google sign-in doesn't work inside apps, so use email or Apple sign-in, or "Open in app."
    - We never script these pages; that would break both vendors' terms.
  - **"Send to ChatGPT/Claude"** from any Atrium item.
  - **A Claude Desktop extension** that lets your Claude subscription read Atrium and draft changes. Drafts appear in Atrium as proposals.
  - **One searchable archive** built from your ChatGPT and Claude history exports.
- **V2:**
  - A remote connector, so Claude on the web and phone can see Atrium.
  - "Sign in with ChatGPT" plan usage inside Atrium, if OpenAI accepts a private app (unverified).
  - Linking API credits to the cost meter.

**Layer B: the Atrium Assistant**
- **MVP:**
  - **One chat across three providers:** Claude (Opus, Sonnet or Haiku 5.5), OpenAI and Apple's free on-device model. Streaming, images, edit and regenerate.
  - **About 20 Atrium tools** with risk levels. **Changes arrive as proposal cards**, with an audit log and undo.
  - **Memory:** explicit and editable, plus a "today" context block.
  - **Proactive loop:** a morning briefing and an evening review prompt.
  - **Quick-ask:** a hotkey panel on the Mac; an App Intent and the share sheet on iOS.
  - **Search** across Atrium and the imported chats.
  - **Cost control:** cost per message, a monthly meter and a **hard spending cap**.
  - **Free dictation** on the device.
- **V2:** branching and compare-two-models, projects and a prompt library, a guided weekly review, web search with citations, voice mode, and long-thread compaction.
- **Later:** background deep-research jobs, artifacts or canvas, and a sandboxed web agent.

### 5.3 Tasks & Notes
*Research: `tasks-notes-habits.md`*

**The first version of planning the day** (Phase 1A) was designed with the owner on 31 Dec 2026, and it comes before the lists below and in §5.4 and §5.5. They approved [the mockup](design/planning-mockup.html), and [ADR 0026](decisions/0026-planning-the-day.md) says how a plan is kept.
- **Three places, no projects or folders:** today, a later day, and Later. Up to three things a day are goals.
- **Today** shows the goals, a timeline and what can happen any time. Plain English adds to it: "call the bank tomorrow at 3pm", "take out the trash every Tuesday".
- **Morning:** empty your head, pick the goals, fit them into the day. **Evening:** see what got done, and decide about the rest. Whatever the owner decides nothing about is on the next day's list.
- **Planner** lists what isn't on today: coming up, repeating, later, and what was let go.
- **Reminders** only for things with a time, plus one to plan and one to wrap up, which can be changed or turned off.
- **A safe copy** in a folder the owner picks, so real use can start on one device before sync is online.
- **Then** Talk, and appointments from Apple's calendar store, to read only.

Habits, the focus timer, widgets, the Mac's capture hotkey, the AI Brief and the weekly review come after two weeks of real use. The owner picks the order then.

- **Borrows from:**
  - **Things 3:** calm UX and its When / This Evening / Deadline dates.
  - **OmniFocus:** perspectives and reviews.
  - **Todoist:** natural-language and voice capture.
  - **Bear and Obsidian:** a clean editor, `[[links]]`, backlinks and a daily note.

**Tasks**
- **MVP:**
  - Lists: Inbox, Today (+ This Evening), Upcoming, Anytime, Someday and Logbook. Areas contain projects, and projects contain headings.
  - **Quick capture** that understands plain English, using a rules parser plus the free on-device model for "brain dumps."
  - Planned and deadline dates, and recurrence you can trust ("after completion", "this one or all").
  - Checklists, one level of subtasks, tags, actionable notifications, Spotlight, and an importer for your current app.
- **V2:** saved views described in plain English, board and week views, weekly review, templates, email → task, AI task breakdown, and a bridge so Siri and Apple Reminders capture into Atrium.
- **Later:** AI auto-scheduling suggestions and dependencies.

**Notes**
- **MVP:**
  - A rich editor backed by Markdown: headings, lists, checklists, code, tables, images and slash commands.
  - **Talk:** speak a note in. Your words appear as you speak, transcribed on the device (D23).
  - Folders and nested tags.
  - `[[links]]` to any Atrium item, with backlinks, and a daily note.
  - Version history, Markdown export, and import from Apple Notes and Obsidian.
- **V2:** OCR search inside images and PDFs, Apple Pencil, document scanning, a web clipper, and voice memo → summary → tasks.
- **Later:** database views, and a graph or canvas view.

### 5.4 Planner & Habits (with Focus)
*Research: `tasks-notes-habits.md`*
- **Borrows from:**
  - **Sunsama:** rituals.
  - **Structured and Tiimo:** the visual timeline.
  - **Loop:** its habit-strength formula.
  - **Streaks:** one-tap logging and Health auto-complete.
  - **Session:** focus sessions.
- **MVP:**
  - **Planner:** one Today view that combines events, tasks, time blocks and habits. Drag to timebox, with a capacity bar.
  - **Rituals:** a morning plan and an evening shutdown that hands off to the Journal.
  - **Habit types:** yes/no, count and duration, on flexible schedules. One-tap logging everywhere.
  - **Habit auto-complete** from Apple Health and from Workouts, Brain and Focus.
  - **Habit progress:** a strength score, plus streaks with allowed skips ("never miss twice") and a history grid. Missing one day doesn't reset progress; the research shows forgiveness works better.
  - **Focus timer:** Pomodoro, custom or open-ended sessions attached to a task, with a Live Activity on iPhone, Watch and the Mac menu bar.
- **V2:** weekly planning with objectives, AI plan suggestions, an iPhone visual timeline, routines with step timers, habit stacking, Focus filters and a Watch app.
- **Later:** calendar-protected focus time, planned-vs-actual analytics, and optional app or website blocking.

### 5.5 Calendar
*Research: `calendar-booking.md`*
- **Borrows from:**
  - **Fantastical:** natural language and calendar sets.
  - **Notion Calendar:** keyboard-first use, time zones and a menu-bar join button.
  - **Vimcal:** copy availability.
  - **Morgen:** it never moves anything without asking.
- **MVP:**
  - **All your calendars in one view:**
    - **Phase 1:** read through Apple's calendar store. That covers iCloud, plus any Google or Exchange accounts added to your Mac or iPhone.
    - **Phase 3:** direct Google and Microsoft connections add invites, RSVP and Meet or Teams links. From then on, AI reads Google calendars only through Google's MCP server, even ones that Apple's calendar store syncs ([ADR 0019](decisions/0019-google-rules-for-ai-tools.md)).
  - Day, week, multi-day, month and agenda views.
  - Drag and resize, with correct edits to recurring events.
  - Natural-language quick add, Join buttons and duplicate merging.
  - A menu-bar next meeting, widgets and actionable alerts.
- **V2:**
  - Calendar sets tied to Focus, time zones, copy availability and "find a time."
  - Time-blocking, leave-by alerts, weather and event templates.
  - AI scheduling with confirm-diffs, meeting-prep cards and a Live Activity for the current meeting.
- **Later:** a suggest-only AI planner, and mirroring personal busy time into a work calendar.

### 5.6 Booking
*Research: `calendar-booking.md`, `tech-backend.md` §4.1*
- **Why custom:**
  - Calendly Free and Google's appointment schedules each check only one calendar.
  - Removing branding or using your own domain costs $10–20+ a month.
  - Cal.com went closed-source in April 2026.
  - Building our own also makes bookings first-class Atrium data the assistant can use.
  - **Settled:** booking runs on the Atrium server, not on Cloudflare Workers as one report suggested, because the server already holds the calendar connections.
- **MVP:**
  - **Event types:** 1–3 of them, with weekly hours and overrides, buffers, minimum notice, a booking window and a daily cap.
  - **Conflict checks across all three calendars.**
  - **Booking details:** a destination calendar, a location (Meet, phone or in person) and custom questions.
  - **Emails and changes:** a confirmation email with a calendar file and links to reschedule or cancel.
  - **Access control:** approval mode and single-use links.
  - **Protection:** bot checks (Turnstile) and rate limits.
  - **Your alert:** a push notification for each new booking.
  - **Look:** pages styled like Atrium, on your own domain.
- **V2:** reminder emails, Zoom and Teams, and polls.
- **Later:** ranked slots and a guest-calendar overlay (SavvyCal-style).

### 5.7 Important (the notification center)
*Research: `email-notifications.md`*
- **MVP:**
  - **One place for everything that needs you, across modules.**
    - Four tiers: Interrupt, Notify, Digest and Log.
    - A daily alert budget, quiet hours and 2–3 digests a day.
    - Each alert explains why you're seeing it. You can snooze or dismiss it, and history is kept.
  - **Local alerts** for calendar, tasks, habits and workouts.
  - **Push alerts** for important email and bookings.
    - Routed to the device you're using, so the Mac and iPhone don't both buzz.
    - At most four actions each.
    - "Time Sensitive" only for things happening within the hour.
    - Encrypted, so Apple's push service never sees subject lines.
- **V2:** a next-meeting Live Activity, Focus filters and escalation rules.

### 5.8 Email
*Research: `email-notifications.md`*
- **Borrows from:**
  - **HEY:** Screener, Feed and Paper Trail.
  - **Superhuman:** keyboard speed, snooze and reminders.
  - **Gmail Priority Inbox:** learned importance with feedback.
- **MVP:**
  - **Accounts:**
    - Gmail, Outlook.com and iCloud, synced by the server.
    - A Microsoft **work or school** account is attempted. If IT blocks it, Atrium shows a clear "blocked by your organization" state and a way to request admin approval.
  - **Reading:** a unified inbox and one per account, threads, labels and folders, and search.
  - **Safe rendering:** scripts off and remote images blocked, so there are no tracking pixels.
  - **Actions:** archive, snooze, reply and undo, with swipes and shortcuts. Send later, undo send and "remind me if no reply" are run by the server.
  - **Triage v1:**
    - Mail is sorted into **Important / Other / Feed / Paper Trail / Screener**, with a reason and feedback buttons.
    - Rules run first and Claude classifies the rest. For Gmail, Claude gets each message through Google's own MCP server ([ADR 0019](decisions/0019-google-rules-for-ai-tools.md)).
    - The classifier is quarantined: it has no tools, and it can't be talked into marking something urgent.
  - **Important-email push** with Archive, Snooze 1h, Mark read, Reply and Not important.
  - **Cleanup and hand-off:** one-click unsubscribe and email → task.
- **V2:** AI summaries and a daily digest, AI drafts in your voice (you review them), receipt extraction, contact context, inline invites and RSVP, natural-language search, and plain-English rules.
- **Later:** Apple Mail and Siri integration, and analytics.
- **Never:** read tracking.

### 5.9 News
*Research: `news.md`*
- **Borrows from:**
  - **Kagi News:** one finite daily edition with cited summaries.
  - **NewsBlur:** a thumbs-up/down trainer.
  - **Google Discover:** "tell us in your own words."
  - **Ground News:** a Blindspot view.
- **MVP:**
  - **Sources, all free:** publisher RSS, Google News searches per interest, Hacker News, Techmeme, and the Guardian and NYT APIs. They're seeded from Kagi's open source list.
  - **A server pipeline** that collects articles, removes duplicates, groups them into stories and scores them.
  - **Your controls:** interest setup, plus more/less, mute with expiry and follow.
  - **Transparency:** "Why you're seeing this," and 10–20% of slots reserved for stories outside your bubble.
  - **Story cards:** a neutral headline, cited key points, "why it matters" and the source stack.
  - **A finite morning brief on the dashboard.**
  - **A spoken brief** (D23):
    - A natural voice reads the brief and names its sources.
    - While you listen: more like this, less like this, and skip. Skipping with headphones counts too.
    - It learns from what you read and hear: what you finish, skip, replay or open. Your own choices always outrank what it learns, and learned weights halve about every 30 days.
    - A "What Atrium has learned" page shows the whole taste profile. You can edit any of it or switch learning off.
    - Apple's built-in voices first. A cloud voice (about $2–4 a month) is decided in Phase 5, after the owner hears both.
  - **Reading:** reader mode, save, and highlights → Notes.
  - **Assistant and spending:** assistant news tools and a spending cap.
  - **Export** to OPML and JSON.
- **V2:** newsletters, a perspectives/Blindspot view, story timelines, YouTube and podcasts, news before meetings, and an evening edition.
- **Later:** interactive audio Q&A, local news, sports and stocks, and translation.

### 5.10 Workouts (gym and health)
*Research: `gym-health.md`*
- **Borrows from:**
  - **Strong and Hevy:** the logging loop, the rest timer and an import you can undo.
  - **Liftosaur and MacroFactor Workouts:** progression by transparent rules, not AI.
  - **RP:** feedback-driven training volume.
- **MVP:**
  - **The spreadsheet importer comes first.**
    - The AI proposes how to read your sheet, and code applies it.
    - You review a dry run, and every import can be undone.
  - **Exercise library:** a free public exercise database, plus your own exercises and aliases, and a muscle map.
  - **Setup:** a gym profile (units, bar, plates), routines and a rolling schedule.
  - **Fast logger:**
    - Last time's numbers prefilled, one tap per set, supersets, notes and swaps.
    - A rest timer that starts itself, with a Live Activity.
  - **Progression and calculators:** rule-based progression with plain explanations, plus warm-up and plate calculators.
  - **Analytics:** PRs, estimated 1RM, weekly hard sets per muscle and a consistency heatmap.
  - **Apple Health:** read and write.
  - **Readiness v1:** HRV, resting heart rate and sleep compared with *your* baseline. It's advisory only: it can suggest easing off and never pushes harder.
  - **On the Mac:** planning and analytics, plus export.
- **V2:** an Apple Watch app (standalone, Double Tap to complete a set), program templates and training blocks, measurements and progress photos, an AI coach, cardio heart-rate zones and Siri.
- **Later:** a recovery map, readiness weights fitted to your data, and self-experiments.

### 5.11 Brain Training
*Research: `brain-mind.md`*
- **Outside programs.** The MVP logs sessions from *any* brain-training program. A dedicated importer comes only if a program offers an export.
- **Honest framing.** Games reliably improve the games themselves. Transfer to everyday attention and memory is small. Sleep, exercise and mindfulness move those more. Atrium shows those factors next to your scores.
- **MVP:**
  - **External training log.** For any program: manual entry, a screenshot → numbers via on-device text recognition, Shortcuts, and a widget.
  - **A short measurement battery you never train on:**
    - a 3-minute alertness test most mornings (PVT-B)
    - sustained-attention (SART) and visual-memory (change detection) tests weekly
    - a spatial-memory test (Corsi) every two weeks
  - **Precise timing,** with a separate baseline per device.
  - **Compared only with yourself.** Your own baselines, with "real change" markers. No "brain age" and no population percentiles.
  - **Resilience view:**
    - Built from your Journal mood check-ins: dips below your usual, days to recover, and a "bounce-back half-life."
    - Plus two short questionnaires each month (BRS and PSS-10).
  - **Two guided practices:** 5-minute paced breathing with Watch heart rate, and a reappraisal thought record saved to your Journal.
  - **Progress per focus area** (chosen in Settings, e.g. memory, attention or mood recovery), with sleep and exercise overlays.
- **V2:** in-app training games (speed of processing, dual n-back, visual memory), the insights engine, a weekly AI digest, a "what helped me bounce back" playbook shown during dips, and the Watch.
- **Later:** real-world goals such as focus-session length, and importers for programs that offer an export.

### 5.12 Journal
*Research: `journal.md`*
- **Borrows from:**
  - **Day One:** the editor and encryption design.
  - **Apple Journal:** suggestions and State of Mind.
  - **How We Feel:** the pleasantness × energy check-in and strategies.
  - **Rosebud and Reflection:** AI that asks questions.
  - **Daylio and Bearable:** Year in Pixels and correlations.
- **MVP:**
  - **Capture anywhere,** with autosave and offline support.
  - **A rich editor** with photos, audio, location and weather.
  - **Talk:** talk out loud to journal (D23).
    - Your words appear as you speak, transcribed on the device.
    - The on-device model can tidy them (paragraphs, punctuation, filler words), and shows the changes before anything is replaced.
    - Keeping the recording is optional. A kept recording is encrypted with the entry.
  - **A 10-second check-in:** pleasantness × energy → a precise emotion word → context. It's mirrored to Apple Health's State of Mind, so Apple Watch mood logs flow in too.
  - **Templates:** morning and evening, an evening review fed by the planner's shutdown, a CBT thought record, a weekly reflection and free writing.
  - **Organization:** multiple journals, tags, people and places, search, a calendar view and On This Day.
  - **Privacy:**
    - Encrypted on the device, with a Face ID lock.
    - A per-journal "never leaves this device" setting.
    - Notifications that never show your text.
  - **Export and import:** Markdown, JSON and PDF, plus Day One import.
  - **Safety basics:** a safety plan you write, local helplines and on-device risk detection. It is never framed as therapy.
  - **Opt-in AI:**
    - Follow-up questions when you ask.
    - On-device titles, tags and emotion suggestions.
    - A weekly review through Claude, with your consent each time.
  - **Mood visuals:** Year in Pixels and trends.
- **V2:** Apple's Journaling Suggestions, prompts drawn from your day, correlations (sleep, HRV, workouts, brain scores), resilience metrics plus the bounce-back playbook, a spoken evening review, "ask my journal", and monthly and annual reviews.
- **Later:** a printed book, self-experiments, and emotion-vocabulary training.

### 5.13 Insights & Reviews
*Research: `atrium-ux-design.md` §5, §7, `brain-mind.md`*
- **Phase 1:** the Sunday weekly review ritual (Clear → Current → Creative), plus a reviews archive.
- **Phase 6:** the insights engine, once 3–4 weeks of data exist. It follows strict rules so it doesn't produce false alarms:
  - hypotheses declared in advance
  - at least 21–30 paired days
  - statistics that account for streaky data
  - false-discovery control
  - effect sizes with ranges
  - "associated with" wording, and self-experiments for questions about cause

### 5.14 Settings & Status
- **Settings:** accounts, AI models and spending cap, privacy, notifications, appearance (glass intensity and the background), and export and backup.
- **Status page:** for each account, when it last synced; job history; backup freshness; and this month's AI spend.

---

## 6. Suggested extra modules

These are the extra modules the research supports, in priority order. The owner ranks them before Phase 6 ([§17](#17-questions-for-later-phases)).

| Priority | Module | Why |
|---|---|---|
| **P1** | **Health & Sleep** | Apple Watch already collects this. It feeds readiness, the AI Brief and insights. |
| **P1** | **Goals** | Quarterly objectives whose key results are measured automatically from other modules |
| **P1** | **People** (personal CRM) | Birthdays, last contact, notes and gift ideas, built from email, calendar and journal mentions |
| **P1** | **Finance & subscriptions** | Renewals, trials and bills in Important. Manual entry plus receipt parsing; Apple's FinanceKit isn't practical for a personal build. |
| P2 | Reading & books | Barcode scan, reading log, highlights → Notes |
| P2 | Travel | Trips assembled from email, calendar, documents and weather |
| P2 | Documents vault | Passport and insurance expiry alerts, scanned and encrypted |
| P3 | Nutrition (read-only) | Shown from Apple Health if another app logs it |

Two suggestions are already folded into the plan: **Focus** lives in Planner, and **Breathwork** lives in Brain Training. Weather is a dashboard card rather than a module.

---

## 7. Architecture

### 7.1 The big picture

```
┌──────────── Your devices ────────────┐  sealed changes   ┌── Sync service (Cloudflare · D1) ───┐
│ Atrium: Mac · iPhone · iPad (SwiftUI) │◀─── (passkey) ───▶│ tasks, notes, habits, planner,      │
│ local SQLite: a full copy on each     │                   │ journal, workouts, brain, AI chats, │
│ on-device AI · widgets · App Intents  │                   │ settings: all as ciphertext         │
│ Apple Health (iPhone only)            │──▶ daily sealed   └─────────────────────────────────────┘
│                                       │    backup (Backblaze B2)
└───────┬───────────────────────┬───────┘
        │ HTTPS (passkey login, │ Claude API (App Attest: no key in the app)
        │ device-bound session) ▼
        │                ┌──────────────┐
        │                │  Anthropic   │  (+ OpenAI if you use GPT in the assistant)
        ▼                └──────────────┘
┌──────────── Atrium companion server (Fly.io · TypeScript) ──────────┐
│ token vault (Cloud KMS) · mail watchers · email triage · booking    │
│ news pipeline · scheduler · push (APNs) · encrypted health relay    │
│ (later) remote MCP connector                                        │
└──┬────────────┬──────────────┬──────────────┬──────────────────────┘
   ▼            ▼              ▼              ▼
 Google       Microsoft      iCloud Mail     Resend (booking email) · Cloudflare (DNS, bot
 Gmail +      Graph          (IMAP IDLE)     protection) · R2 backups · Apple Push
 Calendar     Mail + Cal     + CalDAV
```

### 7.2 What lives where

| Data | Lives in | Can a server read it? |
|---|---|---|
| Tasks, notes, habits, planner, AI chats, settings | Devices (SQLite) + the sync service and its backups, **encrypted on the device first** (AES-GCM; key in iCloud Keychain, plus a recovery code) | No |
| Journal | The same | No |
| Gym logs, brain scores | The same | No |
| Apple Health readings and anything derived from them (HRV, sleep, readiness) | iPhone only. The Mac gets summaries through an **end-to-end-encrypted relay**. Never in iCloud (App Store guideline 5.1.3) or the sync service. | Only ciphertext it can't decrypt |
| Google and Microsoft sign-ins, iCloud app-specific password | Server vault, encrypted with keys held in Google Cloud KMS | Yes (needed to watch mail) |
| Email metadata and triage results | Server (deleted after 30 days) + device cache | Yes |
| Bookings | Server (12 months) + devices | Yes |
| News pool and briefings | Server (30 days) + devices | Yes (public data) |

### 7.3 The app (client)
*Research: `tech-client.md`*
- **Platform:**
  - **SwiftUI multiplatform** targeting iOS/iPadOS/macOS 27, with watchOS 27 later.
  - **Swift 6** language mode, set explicitly; Xcode's template defaults to 5.
- **Code layout:**
  - **One local Swift package, `AtriumKit`.**
    - Platform targets: Core, Sealing, Planning, ModuleKit, DesignSystem, Persistence, Sync, Integrations, AI, WebEmbedding, Editor, Voice.
    - One target per feature module.
    - **Feature modules never import each other.** They talk through the module contract and the link graph.
  - **Thin app targets:** Atrium, AtriumWidgets, AtriumShare, plus AtriumWatch later.
- **The module contract (`AtriumModule`).** Each module provides:
  - its sidebar entry and color, its root view and deep links (`atrium://module/route`)
  - dashboard cards, a search provider, ⌘K commands and AI tools
  - alert sources, a settings pane, and its database tables and migrations
  - A new module plugs in without touching the shell.
- **State:** `@Observable` models with dependency injection (swift-dependencies).
- **Navigation:** a split view on Mac and iPad, and an adaptive tab bar on iPhone.
- **Persistence: Point-Free's SQLiteData** (SQLite via GRDB). Its CloudKit sync goes unused.
  - Full-text search (FTS5), a content-addressed file store, and revision history for long text.
  - Schema rules: UUID keys, no UNIQUE constraints, additive migrations only, last-writer-wins per field.
- **Sync: our own engine and service** ([ADR 0024](decisions/0024-sync-through-cloudflare-d1.md)).
  - A Cloudflare Worker with a D1 database passes sealed changes between devices. Each device keeps the full database, so everything works offline.
  - **Nothing destroys work it hadn't seen.** Text that loses a conflict is kept, deleted items wait in a trash, and only the owner empties it.
  - A passkey signs in each device. A sealed backup goes to Backblaze B2 on each day a device finishes syncing.
- **Rich text.** Short fields use the native editor. Notes and Journal use **Tiptap in a web view**, which won the bake-off against native TextKit 2 (spike C2, [ADR 0021](decisions/0021-tiptap-for-notes-and-journal.md)). Content is stored as portable blocks plus plain text for search.
- **Voice** (D23), one shared component:
  - **Speech in:** Apple's on-device speech recognition (`SpeechAnalyzer`) for Talk in Notes, Journal and capture. It's unavailable on watchOS, so the Watch's voice notes are transcribed on the iPhone or Mac.
  - **Speech out:** the News brief, read by Apple's built-in voices or an optional cloud voice.
- **Email rendering:** a locked-down web view with scripts off, remote content blocked and sanitized HTML, shown on a "paper" card.
- **ChatGPT and Claude tabs:** web views, each with its own persistent data store ([ADR 0020](decisions/0020-chatgpt-and-claude-tabs.md)).
- **On-device AI:** Apple's Foundation Models framework.
  - **One assistant codebase** (`LanguageModelSession` plus tools) drives several models: Apple's on-device model, Apple's Private Cloud Compute model, **Claude through Anthropic's official Claude for Foundation Models package**, and OpenAI models through Apple's utilities.
- **Mac extras:**
  - a menu-bar item and the ⌘K panel
  - a global hotkey
  - multiple windows
- **Toolchain:**
  - XcodeGen (`project.yml`) to generate the project, with `make` targets.
  - swift-snapshot-testing, plus Xcode's agent tools for previews and screenshots.
  - Apple's 15 Xcode agent skills exported into `.claude/skills/apple`.
- **Distribution:** **TestFlight, internal testing**, built by Xcode Cloud (25 free hours a month).
  - **Weekly scheduled builds,** because TestFlight builds expire after 90 days.
  - **Mac fallback:** Developer ID + Sparkle, if the sandbox blocks something we need.

### 7.4 The companion server
*Research: `tech-backend.md`*
- **Stack:**
  - **TypeScript on Node LTS with Hono**, SQLite, and Litestream continuous backups to Cloudflare R2 or Backblaze B2.
  - **One Fly.io machine** (1 GB) behind Cloudflare's free tier.
  - **Why not Cloudflare Workers:** they can't hold a mail connection open (needed for iCloud) or send Apple push notifications. The sync service needs neither, so it runs there.
- **Modules:**
  - `api` and `booking`.
  - **Mail watchers:**
    - Gmail: watch + Pub/Sub pull.
    - Microsoft: Graph webhooks + delta queries.
    - iCloud: IMAP IDLE.
  - `triage`: Claude with no tools and structured output.
  - `google-ai`: a client for Google's Gmail and Calendar MCP servers. It's the only way AI reaches Google data, and it passes Google's approval requests on to you ([ADR 0019](decisions/0019-google-rules-for-ai-tools.md)).
  - `push`: APNs with encrypted payloads.
  - `scheduler`, `vault` and `relay`.
  - Later, a remote `mcp` connector.
- **Identity:** you log in with a **passkey**, and each device holds a Secure Enclave-bound session. The server is a **token broker**: refresh tokens never leave it, and devices get short-lived access tokens.
- **Operations:**
  - Health checks and dead-man switches (Healthchecks.io, UptimeRobot).
  - An in-app status page.
  - Runbooks for revoked tokens and full restores.
  - Quarterly restore drills.
- **API contract:** an OpenAPI contract generates both the Swift client and the TypeScript types.

### 7.5 Account connections

| Account | Calendar | Mail | Notes |
|---|---|---|---|
| **Google** (Gmail) | Google Calendar API | Gmail API + push via Pub/Sub | A **"Personal mode" OAuth app**: only your account can sign in, with no Google verification and no 7-day token expiry (verified). Google's rules for AI tools apply. Ordinary features use one OAuth client and the REST APIs. AI reads and acts only through Google's own MCP servers, with a second client marked for AI ([ADR 0019](decisions/0019-google-rules-for-ai-tools.md)). |
| **Microsoft** | Microsoft Graph | Graph Mail + webhooks/delta | Works for a **personal** account. A **work or school** account likely needs IT approval; the fallback is the iPhone's built-in Exchange account through Apple's calendar store ([ADR 0011](decisions/0011-microsoft-365-work-accounts.md)). |
| **iCloud** | Apple's calendar store on devices; CalDAV on the server | IMAP with an app-specific password | iCloud has no mail API. |
| **Apple Health** | — | — | iPhone (and Watch) only. Apple Health isn't available on the Mac. |
| **Weather** | — | — | WeatherKit (500K calls a month included with the developer program) |

### 7.6 The AI layer
*Research: `ai-hub.md`, `tech-backend.md` §7–8*

| Job | Runs where | Model (default; you choose per job, [§9](#9-ai-models-and-monthly-cost)) |
|---|---|---|
| Titles, tags, quick-capture parsing, AI Brief wording, journal suggestions | On the device | Apple on-device model (free, private) |
| Atrium Assistant chat with tools | Device → Claude or OpenAI | Claude Opus 5.5 unless you pick otherwise |
| Email triage, news ranking and summaries, morning briefing | Server → Claude API (official TypeScript SDK) | Opus 5.5 (the Max preset, [ADR 0005](decisions/0005-ai-models-and-spending.md)) |
| Your Claude subscription working on Atrium data | Claude Desktop → local Atrium extension | Your plan (no API cost) |

- **Prompt-injection safety (the "lethal trifecta" rule).**
  - Untrusted text (email, booking notes, web pages) is read only by a quarantined reader with no tools.
  - Writes become proposals.
  - Once a session has read untrusted content, outbound actions need fresh confirmation.
  - A red-team test set runs in CI.
- **Spending.**
  - Every call's token usage is logged and priced.
  - Alerts at 50%, 80% and 100% of your cap.
  - At the cap, Atrium falls back to rules and on-device AI. It never silently overspends.

### 7.7 Repository layout (planned)

```
/                         public GitHub repo with no personal data (ADR 0001)
├── App/                  thin app targets: Atrium, AtriumWidgets, AtriumShare, (AtriumWatch)
├── Packages/AtriumKit/   Core, Sealing, Planning, ModuleKit, DesignSystem, Persistence, Sync,
│                         Integrations, AI, WebEmbedding, Editor, Voice, Features/<Module>…,
│                         TestSupport, Tests
├── server/               TypeScript companion server (Hono) + OpenAPI contract, and sync/, the sync service (Cloudflare)
├── web/                  the Tiptap editor's page (ADR 0021)
├── UITests/  scripts/  ci_scripts/  project.yml  Makefile
├── .claude/skills/apple/ Apple's Xcode agent skills
├── docs/                 PLAN.md, decisions/ (ADRs), design/ (mockups, tokens)
├── .githooks/            privacy checks that run on commit and push
├── private/              gitignored, never published: owner profile, research, samples
└── CLAUDE.md             living guide for AI agents working on Atrium
```

---

## 8. Privacy & security rules

These are non-negotiable and also live in `CLAUDE.md`. The owner owns and controls all of their data ([ADR 0013](decisions/0013-owner-owns-and-controls-all-data.md)), and [`privacy/data-map.md`](privacy/data-map.md) lists every place it can go.

1. **Personal content is encrypted on the device before it syncs:** journal, notes, tasks, habits, workouts, brain scores and AI chats (ADR 0013). The sync service sees only metadata: random IDs, item and field names, edit times and which device made them, rough sizes, which item belongs to which, and when and from where a device connects (ADR 0024). The journal also gets a Face ID lock, a recovery key, and notifications that never show your text. Apple's **Advanced Data Protection** should still be on (D6): it end-to-end encrypts most of the rest of iCloud, such as backups, Photos, Drive and Notes.
2. **Apple Health data never goes to iCloud or the sync service.** The Mac sees only summaries sent through an end-to-end-encrypted relay.
3. **No server holds personal content it could read.** The sync service holds it only as ciphertext. The companion server holds only integration data: account tokens (KMS-encrypted), email metadata with a 30-day expiry, bookings and news. **Never** journal, tasks, notes or health.
4. **Cloud AI never sees journal text unless you opt in for that request.** The on-device model is the default for personal text.
5. **AI proposes, you confirm.** Exact previews come before anything is sent, and there's undo and an audit log. Untrusted content is quarantined.
6. **No analytics or tracking SDKs.** Logs never contain email bodies, subjects or tokens.
7. **No secrets in the repo or the app.** Claude is reached through App Attest, keys you enter go in the Keychain, and server secrets stay in Fly's secret store.
8. **Everything is exportable. Disconnecting an account deletes everything Atrium holds from it,** on the server and on every device. Items you made from it, such as tasks, are listed so you can keep or delete them ([ADR 0019](decisions/0019-google-rules-for-ai-tools.md)).
9. **Owner-owned accounts only.** Every service runs in an account the owner owns. AI runs only under no-training terms, never through provider features that store content. Every new integration adds a data-map entry.
10. **Google's rules for AI tools** ([ADR 0019](decisions/0019-google-rules-for-ai-tools.md)). AI reads and acts on Google data only through Google's own MCP servers, and only for features you've turned on. Anything derived from Google data is deleted within 30 days.

---

## 9. AI: models and monthly cost

**The models** (Anthropic list prices per million tokens, input/output):
- **Claude Opus 5.5:** Anthropic's top Opus model, $4 / $20.
- **Claude Sonnet 5.5:** $2 / $10.
- **Claude Haiku 5.5:** $0.10 / $0.50.
- **Apple's on-device model:** free, private and small. It suits short tasks only.

**Usage assumptions (settled across the reports).** I use the backend report's model:
- 150 emails a day, prefiltered by rules
- 12 assistant turns a day
- a daily briefing
- nightly news ranking and 10 summaries a day
- about 90 web searches a month

Two adjustments on top of that:
- **Heavy chat** (30 turns a day) adds about $1 (Haiku), $16 (Sonnet) or $31 (Opus).
- **Tasks, Journal, Gym and Brain AI** add about $0.25 (Haiku), $5 (Sonnet) or $10 (Opus).

| Preset | What it means | AI / month | All-in with server and sync |
|---|---|---|---|
| **Lean** | Haiku everywhere; summaries on the device | ≈ $2–3 | ≈ $10–16 |
| **Balanced** | Haiku first pass on mail and news, Sonnet for escalations and most chat, Opus for the morning briefing | ≈ $17–22 | ≈ $25–35 |
| **Quality** | Sonnet triage and chat, Opus for escalations, briefings and ranking | ≈ $40–45 | ≈ $48–58 |
| **Max** (chosen) | Opus 5.5 for everything | ≈ $60 (≈ $90 with heavy chat) | ≈ $68–103 |

**Plan credits:**
- **Claude Max** includes **$100 a month** and **Ultra $200 a month** of API credits (verified Dec 2026).
  - Pro doesn't include credits.
  - The credits expire monthly.
  - Each plan links to one Console organization, and only support can change that link.
- With credits linked to Atrium's Console organization, the Max preset can cost $0 in cash.
- **ChatGPT Pro tiers** reportedly include OpenAI API credits too (to verify).

**Decision ([ADR 0005](decisions/0005-ai-models-and-spending.md)):**
- The **Max** preset: Opus 5.5 for every cloud AI job, with Apple's on-device model for small private tasks.
- Every feature has its own model picker. Changing a default needs the owner's OK.
- A monthly hard cap (its value lives in private config) is enforced in two places: the Anthropic workspace limit and inside the app.
- Phase 2 measures real usage for two weeks and re-prices these numbers.

---

## 10. Design system: Glass & depth

*Research: `atrium-ux-design.md` §1, §9 · Mockup: [`dashboard-mockup.html`](design/dashboard-mockup.html) · Tokens: [`tokens.md`](design/tokens.md)*

- **Liquid Glass only on the chrome:** the sidebar, toolbars, tab bar, ⌘K palette and inspector. Apple's guidance and legibility testing both say glass on content hurts readability.
- **Content sits on "smoked glass" cards:** a 6–9% white fill and a hairline edge, over a **dark living gradient**. Under Reduce Transparency the cards turn opaque. No card casts a shadow ([ADR 0022](decisions/0022-legible-and-smooth-glass.md)).
- **The background shifts with the time of day:** dawn, day, dusk and night. It's always very dark, and nothing moves behind text.
- **Module colors.** Each module has an accent color, used for its icon, selection and charts:

  | Module | Color |
  |---|---|
  | Today | blue |
  | Assistant | violet |
  | Planner | green |
  | Tasks | sky |
  | Calendar | coral |
  | Booking | teal |
  | Important | amber |
  | Email | cyan |
  | News | orange |
  | Workouts | lime |
  | Brain | pink |
  | Journal | lilac |
  | Insights | sand |

  Color never carries meaning alone.
- **Type:**
  - SF Pro for interface text
  - SF Pro Rounded for big numbers
  - **New York** (serif) for the journal
  - SF Mono for code
- **Motion:** quick (0.18 s), standard (0.32 s) or emphasized (0.45 s spring). Under Reduce Motion, everything becomes a simple fade.
- **Accessibility is tested, not hoped for:**
  - **Settings checked:** Reduce Transparency switches to solid surfaces. Increase Contrast, the Liquid Glass slider at both ends, and the largest text sizes are all tested.
  - **Contrast:** at least 4.5:1, aiming for 7:1 on small text.
  - **Hit targets:** at least 44 pt on iPhone.
- **Exact tokens** (colors, radii, spacing, type scale, motion, haptics) are in [`design/tokens.md`](design/tokens.md). They become the `DesignSystem` package in Phase 0.
- **Themeable.** The owner approved this look and may adjust it later, so views use semantic tokens and "Glass & depth" is the default theme ([ADR 0012](decisions/0012-themeable-design-system.md)).

---

## 11. Roadmap

Each phase ends with a TestFlight build you use daily and a short demo against its exit criteria. **The owner approves each phase before the next starts.** The order of Phases 2–5 is decision D2 ([§16](#16-decisions), [ADR 0007](decisions/0007-phase-order.md)).

**Phase 0: Foundations** · *goal: a beautiful, empty, working shell with the plumbing proven*

Scope:
- The owner's setup steps ([§18](#18-owner-to-dos)).
- **Repo and toolchain:** the public repo with privacy hooks (done, [ADR 0001](decisions/0001-public-repo-private-owner-area.md)), XcodeGen, the AtriumKit skeleton, `make` targets, lint, snapshot tests, and an Xcode Cloud → TestFlight pipeline.
- **Design system v1:** themeable tokens ([ADR 0012](decisions/0012-themeable-design-system.md)), the time-of-day gradient, glass chrome, smoked cards, type and motion, plus a component gallery for the owner to review.
- **App shell:**
  - The module contract, the sidebar and the iPhone tab bar.
  - Deep links, a ⌘K skeleton, the menu-bar item and Settings.
  - Two dummy modules to prove the contract.
- **Data layer:** SQLiteData, sync through our own Cloudflare service, migrations, search, the file store, revisions and export.
- **Spikes:** C1, C2, C3, C5, C6, C7, C9, C10 and B2 ([§12](#12-spikes)).

Exit criteria:
- Atrium installs from TestFlight on your Mac, iPhone and iPad.
- The shell matches the approved mockup in dark mode, Increase Contrast and Reduce Transparency.
- An item created on one device appears on the others, and the conflict tests lose nothing.
- The dummy modules plug in without touching the shell.
- A code change reaches a verified screenshot in under 3 minutes.
- Each spike's result is recorded as an ADR.

**Phase 1: Today** · *goal: you run your day from Atrium (no server needed)*

Scope:
- **1A, Plan the day** (in progress: the first version in [§5.3](#53-tasks--notes) comes first, and the rest in the order the owner picks after using it):
  - Tasks, Planner & Habits & Focus, and Calendar (through Apple's calendar store).
  - **Today dashboard v1:** the hero modes, core cards, edit mode and the on-device AI Brief.
  - Capture everywhere: the palette, hotkey, share sheet, widgets and App Intents.
  - Local alerts and Important v1.
- **1B, Capture and reflect:** Notes, Journal (check-in, entries, encryption, templates, safety plan), Talk in both (D23), the ChatGPT and Claude tabs' final design (spike C1 built them plainly), the weekly review, Home/Lock Screen widgets and the menu-bar agenda.

Exit criteria:
- You use Atrium as your only task, planner and journal app for 2 weeks.
- The morning plan takes ≤ 3 minutes and the shutdown ≤ 2.
- Nothing is lost.
- The dashboard paints in ≤ 150 ms.

**Phase 2: Assistant** · *goal: an assistant that knows what's in Atrium and acts safely*

Scope:
- **Atrium Assistant v1:**
  - Claude, OpenAI and on-device models.
  - Tools over the Phase 1 modules, with proposals, undo and audit.
  - Memory, the cost meter and the hard cap.
- An upgraded AI Brief.
- ChatGPT and Claude history import.
- The Claude Desktop extension.
- A prompt-injection test set in CI.
- Two weeks of cost measurement.

Exit criteria:
- It plans your day, captures and edits tasks, and answers "what did I decide about X?"
- Every change arrives as a proposal.
- Spending stays within your cap.
- There are no secrets in the app.

**Phase 3: Inbox** · *goal: important email reaches you, nothing else does. The server arrives.*

Scope:
- **Server foundation:** passkey login, device sessions, the vault, backups, monitoring and the status page.
- **Account connections:** Google (Personal mode), Microsoft Graph and iCloud IMAP/CalDAV.
- **Calendar upgrade:** direct invites, RSVP, and Meet/Teams links.
- **Email MVP:** triage v1, important-email push, and the notification router (tiers, budget, quiet hours, digests, routing to the device you're using).

Exit criteria:
- Important email alerts arrive in under 60 seconds.
- A 7-day test misses no messages.
- A full restore takes under 30 minutes.
- After 2 weeks of your feedback, you trust the triage.

**Phase 4: Body & Mind** · *goal: replace spreadsheet logging, and start measuring what you're training*

Scope:
- Workouts MVP, with spreadsheet history imported first.
- Health integration and readiness.
- Brain MVP: the training log, the battery and timing engine, the resilience view and the guided practices.
- The health relay to the Mac.

Exit criteria:
- Your history is imported and signed off from a dry run.
- Logging a session is faster than in the spreadsheet.
- Test timing jitter is under 2 ms.
- The resilience view goes live after 30 days of check-ins.

**Phase 5: Booking & News** · *goal: people can book you; a 5-minute morning news brief to read or hear*

Scope:
- Booking pages on your domain.
- The news pipeline and the morning brief, read or spoken, learning from your feedback (D23).

Exit criteria:
- A test booking lands on the right calendar with no conflicts.
- The brief takes ≤ 5 minutes to read or hear.
- After 2 weeks you rate at least 70% of stories as useful.

**Phase 6: Depth** · *goal: the V2 list*

Scope:
- An Apple Watch app.
- The insights engine.
- The V2 features of every module.
- Voice conversations: the assistant's voice mode, a spoken evening review, and asking questions about the news brief.
- The remote connector.
- Extra modules in the order you rank them.

Exit criteria: agreed when Phase 5 closes.

---

## 12. Spikes

A spike is a short, throwaway experiment that answers one risky question before we build on it. Each one ends with an ADR in `docs/decisions/`. Client spikes come from `tech-client.md` §10, and server spikes from `tech-backend.md` §10.

| ID | Question | Phase | Done when (fallback) |
|---|---|---|---|
| C1 | Do ChatGPT and Claude stay logged in inside Atrium, with uploads and mic? ([ADR 0020](decisions/0020-chatgpt-and-claude-tabs.md)) | 0 | ≥1 login path per service lasts 30 days (fallback: open in the vendor apps) |
| C2 | Editor bake-off: native TextKit 2 vs Tiptap, with Talk (live on-device speech) in both ([ADR 0021](decisions/0021-tiptap-for-notes-and-journal.md)) | 0 | Checklist passes, plus the owner's "feel" test: on the Mac first, then on iPhone and iPad once a test app can be installed there (fallback: hybrid) |
| C3 | Is dark glass legible and smooth at 120 fps? ([ADR 0022](decisions/0022-legible-and-smooth-glass.md)) | 0 | WCAG AA passes and there are no hitches (fallback: glass on chrome only, which is already the plan) |
| C4 | Reaction-time precision for the brain battery | 4 | Jitter SD < 2 ms (fallback: relative scores only) |
| C5 | Do 3 real devices stay in sync through our Cloudflare service, with personal content encrypted before sync? ([ADR 0024](decisions/0024-sync-through-cloudflare-d1.md)) | 0 | No loss in the random tests or in 7 days on 3 devices; search < 50 ms over 50k items; the service holds only ciphertext and metadata (fallback: iCloud) |
| C6 | Agent toolchain: build → screenshot loop | 0 | Change → verified screenshot in < 3 min |
| C7 | Shell and module contract | 0 | Two dummy modules plug in with no shell changes |
| C8 | Safe HTML email rendering | 3 | 50 real newsletters render with no tracker loads, in < 150 ms |
| C9 | AI tool stack: on-device + Claude package + App Attest | 0–2 | The same tools work on ≥2 providers; no secrets in the binary |
| C10 | Xcode Cloud → TestFlight for iOS and Mac | 0 | Auto-updating builds on all devices for 2 weeks |
| C11 | Apple Health and Watch | 4 | Workouts and timers round-trip to Health |
| B1 | Google Personal mode + Gmail push | 3 | Token still valid after day 8; no security-assessment prompt |
| B2 | Does Google's Feb 1, 2027 AI-agent rule apply to us? ([ADR 0019](decisions/0019-google-rules-for-ai-tools.md)) | 0 (paper), 3 (live) | Paper: a written go/no-go. Live: for 7 days, AI reads mail and events through Google's MCP servers within the free tier; no AI send goes out without the owner's approval; disconnecting deletes every copy |
| B3 | Microsoft Graph: work/school consent and webhooks ([ADR 0011](decisions/0011-microsoft-365-work-accounts.md)) | 3 | 7-day test with no lost messages |
| B4 | iCloud IMAP IDLE and CalDAV | 3 | Alert latency < 60 s; busy times match Calendar.app |
| B5 | Encrypted push payloads | 3 | ≥ 99% decrypt success over a week |
| B6 | Remote MCP connector with OAuth | 6 | Connected from claude.ai web and mobile |
| B7 | Local MCP extension ↔ Atrium app | 2 | Read tools work; drafts appear in Atrium |
| B8 | Prompt-injection red team | 2–3 | No schema escapes and no unconfirmed writes |
| B9 | Real AI cost vs these estimates | 2–3 | Presets re-priced from measurements |
| B10 | Backup, restore and KMS | 3 | Restore < 30 min, < 1 min of data lost |
| B11 | Hosting limits (credit, volume, memory) | 3 | Recovery proven; peak memory < 600 MB |

**Results so far:**
- **C6 passed:** a change reaches a screenshot in about 13 seconds ([ADR 0016](decisions/0016-change-to-screenshot-loop.md)).
- **C7 passed:** modules plug in with no shell changes ([ADR 0015](decisions/0015-module-contract.md)).
- **C5 passed on a mock CloudKit:** synced data is encrypted on the device with no loss in the conflict tests, and search over 50,000 notes takes about 9 ms. The owner approved the design ([ADR 0017](decisions/0017-encrypting-synced-data.md)). Sync then moved from iCloud to our own Cloudflare service, whose prototype lost nothing typed in its random tests ([ADR 0024](decisions/0024-sync-through-cloudflare-d1.md)). The test on three real devices comes once the service is online.
- **B2 on paper: go.** Google's rules for AI tools apply to Atrium from Phase 3, and Atrium meets them at no cost. Google doesn't say whether personal accounts are covered, so Atrium assumes they are. Ordinary features sync through Google's REST APIs. AI reads and acts only through Google's MCP servers, with a separate client marked for AI. Anything derived from Google data is deleted within 30 days, and disconnecting deletes everything Atrium holds from the account ([ADR 0019](decisions/0019-google-rules-for-ai-tools.md)). The live check comes in Phase 3.
- **C1 is built, and its 30-day test starts when the owner signs in.** ChatGPT and Claude run in tabs, each with its own saved sign-in on the device, kept out of iPhone and iPad backups. Atrium never scripts the pages. Google's sign-in is refused with an explanation, so the owner signs in with email or Apple. A separate Mac copy, "Atrium Sign-in Test", measures how long each sign-in lasts ([ADR 0020](decisions/0020-chatgpt-and-claude-tabs.md)). iPhone and iPad testing needs the Apple Developer Program.
- **C3: the glass is legible, and cards no longer cast shadows,** which the owner approved. Text on glass meets WCAG AA on the iPhone and iPad simulators, at both ends of the Liquid Glass slider, now that secondary text on glass uses the on-fill shade. On the Mac, the cards' shadows barely showed on the dark canvas, yet they nearly doubled the system's time to draw a scroll's slowest frames. Without them, scrolling the Design Gallery at 120 Hz still came to 8.3–16.6 ms of hitches a second (2.8–8.3 under Reduce Transparency), over the 5 ms budget, where a plain list had none: the system and the GPU took twice as long over each of Atrium's frames. A follow-up found why. The primary button's glow, a `.shadow` modifier, gave each layer inside the button a shadow of its own. Drawn as a shadow of the button's fill alone, the glow looks the same, and frames that ran past a refresh fell from 11–17 a scroll to 0–2. The fix met the budget in 14 of 16 recordings. The other two had hitches as the scroll started, which the old code shows too. Those hitches, opening ⌘K and changing the time of day are fixed before Phase 1 ships. Hitches on iPhone and iPad need a device ([ADR 0022](decisions/0022-legible-and-smooth-glass.md)).

---

## 13. How we'll build: the quality bar

**A feature is done when:**
1. It builds for Mac, iPhone and iPad (and Watch, where relevant).
2. Unit tests pass (Swift Testing; TypeScript tests on the server). Tests that need no Apple framework also pass in Docker ([ADR 0014](decisions/0014-tests-in-docker-where-they-fit.md)); `make check` runs every automated lane.
3. **Snapshot tests** cover dark mode × Increase Contrast × Reduce Transparency × large text.
4. The accessibility audit passes (VoiceOver labels, contrast, hit targets).
5. **I have looked at real screenshots on each platform** and compared them with the approved design.
6. Performance budgets hold (below). It works offline.
7. The docs are updated: `CLAUDE.md` (status, commands, gotchas), ADRs, and this plan if scope changed.

**Performance budgets:**
- Cold launch ≤ 1.0 s on iPhone and ≤ 1.5 s on Mac.
- Module switch ≤ 100 ms (p95).
- Dashboard first paint ≤ 150 ms.
- No main-thread hangs over 250 ms.
- Scrolling: under 5 ms of hitches per second (`make hitches` on the Mac). Apple's current guide calls 10 or less good, so this is stricter.
- Memory < 300 MB, excluding web views.

**Process:**
- Small vertical slices inside module boundaries.
- A branch per feature, with a code review pass before merging.
- Every significant decision becomes an ADR.
- I mock up major new screens for your approval before building them.
- Crash data comes only from MetricKit and TestFlight. No third-party analytics.

---

## 14. Costs

| Item | Cost |
|---|---|
| Apple Developer Program | $99/yr (≈ $8.25/mo), separate from running costs |
| Server: Fly.io 1 GB machine + 3 GB volume | ≈ $2.15–7.15/mo (depends on whether Fly's $5 credit applies) |
| Domain (sync, booking, API) | ≈ $10–15/yr (≈ $1/mo) |
| Sync service: Cloudflare Workers and D1 | $0 while testing, $5/mo once real data goes in |
| Sync backups: Backblaze B2 | $0 up to 10 GB |
| Key management (Google Cloud KMS) | ≈ $0.10/mo |
| Backups, DNS and bot protection, Gmail push, booking emails, monitoring, Xcode Cloud | $0 on free tiers |
| **Infrastructure subtotal** | **≈ $8–13/mo** |
| AI | $2–60+/mo depending on preset ([§9](#9-ai-models-and-monthly-cost)), less any included plan credits, and bounded by the hard cap |
| **Typical total** | Lean ≈ $10–16/mo · Balanced ≈ $25–35/mo · Max ≈ $68–103/mo at list price, or ≈ $8–13/mo in cash when plan credits cover the AI |

---

## 15. Risks

| Risk | Impact | Mitigation |
|---|---|---|
| **Microsoft work/school account blocked.** Since Nov 2025, organizations on Microsoft's default consent policy stop users from granting mail or calendar access to third-party apps. Microsoft is also shutting off EWS (Oct 2026–Apr 2027), which the Mac's own Calendar uses for Microsoft 365. | High for work/school accounts | A personal account works fine through Graph. For work: ask IT for admin consent, or fall back to the iPhone's Exchange account through Apple's calendar store and leave mail in Outlook ([ADR 0011](decisions/0011-microsoft-365-work-accounts.md)). |
| **Google's rules for AI tools** (from 1 Feb 2027): AI must reach Gmail and Google Calendar through Google's MCP servers. What's derived from the data is kept 30 days at most, and nothing is kept after disconnecting. Breaking the rules can cost access to Gmail or Google Calendar. Google doesn't say whether personal accounts are covered. | Medium | B2 on paper: assume they are covered, and meet them at no cost ([ADR 0019](decisions/0019-google-rules-for-ai-tools.md)). Ordinary features use one client and the REST APIs. AI reads and acts only through Google's MCP servers, with a second client marked for AI. The live check comes in Phase 3. Fallback: Gmail and Google Calendar without AI. |
| **ChatGPT and Claude tabs:** Google sign-in is blocked inside apps, and passkeys and notifications are limited | Medium | Use email or Apple sign-in, or "Open in app." Never script the pages. Spike C1 ([ADR 0020](decisions/0020-chatgpt-and-claude-tabs.md)). |
| **Beta building blocks** (Claude for Foundation Models 0.2.x, new OS 27 APIs, SQLiteData) | Medium | Spikes first, adapters everywhere, and fallbacks (server proxy, raw API, SwiftData) |
| **The rich-text editor** is the hardest UI component | Medium | Bake-off (Tiptap won, [ADR 0021](decisions/0021-tiptap-for-notes-and-journal.md)), portable block storage, a native fallback on any device where Tiptap falls short |
| **Prompt injection** through email, booking notes or news | High | Quarantined reader, proposals only, fresh confirmation for anything outbound, red-team tests in CI |
| **AI cost overrun** | Medium | Per-call logging, hard cap, alerts, graceful fallback to rules and on-device AI |
| **The server goes down** | Medium | Everything personal works offline. Uptime alerts, restore in < 30 min, continuous backups. |
| **Scope:** a dozen modules for one person | High | Phases with exit criteria, strict MVP lists, and independent modules. The owner approves each phase. |
| **Personal data leaks into this public repo** | High | A gitignored `private/` folder, privacy-check hooks on commit and push, GitHub secret scanning with push protection, and made-up data in every fixture and screenshot ([ADR 0001](decisions/0001-public-repo-private-owner-area.md)) |
| **`private/` isn't in git**, so notes and research could be lost | Medium | The owner backs it up separately ([§18](#18-owner-to-dos)) |
| **TestFlight builds expire after 90 days** | Low | Weekly scheduled builds |
| **Our own sync engine has a bug** that loses or revives an edit | High | Random histories and deliberate breaks in the tests, an independent review before it goes online, kept text, a trash, and backups that go back 60 days ([ADR 0024](decisions/0024-sync-through-cloudflare-d1.md)) |
| **Cloudflare changes its prices or closes the account** | Low | Every device holds the full database, so any one of them can refill a new service. |
| **An outside brain-training program has no export** | Low | A generic log + screenshot OCR now; an importer only if an export appears |
| **Microsoft To Do apps retire on 30 June 2027** | Low (if you use it) | Import into Atrium early |

---

## 16. Decisions

The owner accepted every recommendation on 17 Dec 2026 ("go with your recommendations"). Architectural decisions have ADRs in [`decisions/`](decisions/README.md). Owner-specific answers, such as which plans and account types they have, are recorded privately.

D17 onward record what the spikes found, and later scope changes, for the owner's review.

| # | Decision | Choice | Record |
|---|---|---|---|
| **D1** | Overall approach | **Native SwiftUI** (for now), personal data on the devices, and a small companion server. Where personal data syncs is D27 | [0002](decisions/0002-native-swiftui-app.md), [0003](decisions/0003-hybrid-sync.md), [0004](decisions/0004-companion-server.md) |
| **D2** | Order of Phases 2–5 | **Assistant → Inbox → Body & Mind → Booking & News** | [0007](decisions/0007-phase-order.md) |
| **D3** | Which Claude and ChatGPT plans the owner has | Recorded privately; it informed D4 | `private/OWNER.md` |
| **D4** | AI preset | **Max:** Opus 5.5 everywhere, per-feature overrides, a hard monthly cap | [0005](decisions/0005-ai-models-and-spending.md) |
| **D5** | Microsoft account type | Recorded privately. Atrium supports personal and work/school accounts | [0011](decisions/0011-microsoft-365-work-accounts.md) |
| **D6** | Advanced Data Protection | **Yes**, with a recovery contact or key (owner action) | [§18](#18-owner-to-dos) |
| **D7** | Email in v1 | **Triage-first**; full client in V2 | [0008](decisions/0008-email-triage-first.md) |
| **D8** | Domain for sync and booking pages | Buy one at Cloudflare, with `sync.`, `book.` and `api.` subdomains, before the sync service goes online (owner action) | [§18](#18-owner-to-dos) |
| **D9** | Server host and region | **Fly.io**, in the region nearest the owner | [0004](decisions/0004-companion-server.md) |
| **D10** | The glass & depth mockup | **Approved.** Theming may change later, so the design system is themeable | [0012](decisions/0012-themeable-design-system.md) |
| **D11** | Notes storage | **Atrium database** with lossless Markdown export | [0009](decisions/0009-notes-in-hq-database.md) |
| **D12** | Journal text and cloud AI | **Per-request opt-in** | [0006](decisions/0006-journal-cloud-ai-opt-in.md) |
| **D13** | Repository | **Public**, with personal data in a gitignored `private/` folder, blocked by hooks | [0001](decisions/0001-public-repo-private-owner-area.md) |
| **D14** | Booking pages | **Built in-house** on the companion server | [0010](decisions/0010-in-house-booking.md) |
| **D15** | Data ownership | **The owner owns and controls everything:** encrypt-before-sync for all personal content, owner-owned accounts, no-training AI terms, a data map | [0013](decisions/0013-owner-owns-and-controls-all-data.md) |
| **D16** | Where tests run | **Docker where it fits:** the server and AtriumKit's portable targets in Docker; Apple-framework code on the Mac; clean-room runs in Xcode Cloud | [0014](decisions/0014-tests-in-docker-where-they-fit.md) |
| **D17** | The module contract (spike C7) | **A protocol in ModuleKit.** Modules plug in through one list, and the shell never needs to know a feature | [0015](decisions/0015-module-contract.md) |
| **D18** | Checking visual changes (spike C6) | **Simulator screenshots** (`make shot`, `make shots`) plus snapshot tests. The owner checks the Mac app by hand | [0016](decisions/0016-change-to-screenshot-loop.md) |
| **D19** | Encrypting synced data (spike C5) | **A sealed copy for sync, a plaintext copy for the app.** A random recovery code kept offline, and text padded to hide its exact size | [0017](decisions/0017-encrypting-synced-data.md) |
| **D20** | Encryption keys and the recovery code | **A 28-character recovery code that works only once the owner types two of its groups back.** A new device asks whether Atrium was used elsewhere, so it waits for the key instead of making a second one | [0018](decisions/0018-encryption-keys-and-recovery-code.md) |
| **D21** | Google's rules for AI tools (spike B2, on paper) | **Go, with Google access split by purpose.** Ordinary features use the REST APIs. AI reads and acts only through Google's MCP servers, with its own client. Anything derived from Google data is deleted within 30 days, and disconnecting deletes everything Atrium holds | [0019](decisions/0019-google-rules-for-ai-tools.md) |
| **D22** | ChatGPT and Claude tabs (spike C1) | **`WKWebView` tabs that Atrium never scripts, each with its own sign-in kept on the device.** Google's sign-in is refused with an explanation, so the owner uses email or Apple. A Mac test copy measures 30 days | [0020](decisions/0020-chatgpt-and-claude-tabs.md) |
| **D23** | Voice (20 Dec 2026) | **Talk in the first Notes and Journal release:** speech is transcribed on the device, and your words appear as you speak. **The first News release reads the brief aloud** and learns from your feedback, with a page that shows what it learned, where you can edit it | This plan ([§5.3](#53-tasks--notes), [§5.9](#59-news), [§5.12](#512-journal)) |
| **D24** | The note and journal editor (spike C2) | **Tiptap in a web view, on the Mac, iPhone and iPad.** Both looked right to the owner, who chose by performance: on the Mac Tiptap opened long notes in half the time, and it's the only one of the two that runs on the iPhone. Atrium's own page may talk to Swift, and vendor pages stay unscripted | [0021](decisions/0021-tiptap-for-notes-and-journal.md) |
| **D25** | Legible and smooth glass (spike C3) | **Keep glass on the chrome and smoked cards on the content.** Secondary text on glass uses the on-fill shade. Surfaces cast no shadow: it barely showed, yet it nearly doubled the system's time to draw a scroll's slowest frames. No view takes the `.shadow` modifier, which shadows each layer inside it; the primary button's glow is a shadow of its fill alone. `make contrast` and `make hitches` keep both measured | [0022](decisions/0022-legible-and-smooth-glass.md) |
| **D26** | The app's name (22 Dec 2026) | **Atrium,** everywhere except inside the encryption format, whose labels stay as they were tested | [0023](decisions/0023-rename-to-atrium.md) |
| **D27** | Where personal data syncs (25 Dec 2026) | **Our own service on Cloudflare D1, behind a passkey, with a daily backup at Backblaze B2.** Everything is encrypted on the device first. The trash is emptied only by hand, the service uses the owner's domain, and paid hosting starts when real data goes in | [0024](decisions/0024-sync-through-cloudflare-d1.md) |
| **D28** | Signing in to sync (29 Dec 2026) | **A passkey lets a device in once. Then a key that never leaves the device signs every request.** A setup code from the owner's Mac makes the first passkey. Any device can remove another | [0025](decisions/0025-signing-in-to-the-sync-service.md) |
| **D29** | Planning the day (31 Dec 2026) | **Goals, a timeline, a plan in the morning and a short wrap-up in the evening,** designed with the owner before the rest of Phase 1A. Nothing runs at midnight: what isn't done shows on today's list. A day of something that repeats is written only once the owner does something with it | This plan ([§5.3](#53-tasks--notes)), [0026](decisions/0026-planning-the-day.md) |

---

## 17. Questions for later phases

No answers needed now. I'll ask again at the start of each phase.

- **Phase 1:**
  - **Current apps and data:** what you use today for tasks, notes and habits (for importers). Do you use Microsoft To Do? Do you have journal history to import (Day One, Apple Journal, Daylio)?
  - **Your day:** wake, work, shutdown and bed times, and your weekly-review day.
  - **Habits:** which should auto-complete (e.g., workout ≥ 30 min, sleep ≥ 7 h)?
  - **Interface:** which 2 iPhone tabs to pin; colored or monochrome sidebar icons; your preferred capture hotkey (do you use Raycast or Alfred?).
  - **Devices:** which iPhone and iPad models? On-device AI needs Apple Intelligence hardware.
  - **Journal:** helplines country and a trusted person for the safety plan; AI tone (warm coach, neutral mirror or Socratic); whether Talk keeps recordings by default.
- **Phase 2:**
  - What may the assistant do without asking (e.g., log a habit)?
  - How do you sign in to ChatGPT and Claude today?
  - Is your Mac usually on?
- **Phase 3:**
  - How many Google, Microsoft and iCloud accounts to connect.
  - "What counts as important," in a paragraph, plus a VIP list.
  - Your alert budget, quiet hours and digest times.
  - Should the Mac or the iPhone get alerts when you're at your desk?
  - Strict or lenient Screener?
  - May Atrium learn your writing style for drafts? Within Google's rules, that means a style guide you write or approve. Nothing derived from Gmail is kept past 30 days ([ADR 0019](decisions/0019-google-rules-for-ai-tools.md)).
- **Phase 4:**
  - **Training:** your goals, kg or lb, equipment, and whether you use RPE/RIR.
  - **Watch:** which model, and do you sleep with it?
  - **Brain training:** which outside program you use, and how often.
  - **Measurement:** is about 3 minutes a day plus 12 a week acceptable? Do you want PHQ-9/GAD-7?
- **Phase 5:**
  - **Booking:** who books you, which video tools you use, and whether work busy time should block personal slots.
  - **News interests:** your top interests, must-read sources and never-show topics.
  - **News scope:** politics or a perspectives view, paid subscriptions (NYT, WSJ, FT), newsletters, and the brief's voice (Apple's built-in or a cloud voice).
- **Phase 6:**
  - Rank the extra modules ([§6](#6-suggested-extra-modules)).
  - Which questions insights should answer (sleep → focus? training → mood?).
  - What you want on the Watch.

---

## 18. Owner to-dos

**Before Phase 0 work starts**
- [ ] Point the command-line tools at Xcode: `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`. Claude can run it; the password goes into a secure prompt. Until then, builds set `DEVELOPER_DIR` instead.
- [x] Set up signing in Xcode (Settings → Accounts).
- [ ] Pair the iPhone and iPad with the Mac in Xcode (Window → Devices and Simulators) and turn on Developer Mode on each.
- [ ] Turn on **Advanced Data Protection** (D6), with a recovery contact or key.
- [ ] Back up the `private/` folder. It isn't in git.
- [x] Create the GitHub repository (public, with privacy hooks).
- [x] Answer the decisions in [§16](#16-decisions).

**Before the sync service goes online** ([ADR 0024](decisions/0024-sync-through-cloudflare-d1.md))
- [ ] Create a Cloudflare account and buy the domain there (D8).
- [ ] Create a Backblaze account, before the first backup.
- [ ] Move Cloudflare to its paid plan, when real data goes in.
- [ ] Keep the recovery code and both logins somewhere that isn't one of the devices.

**Before the phases that need them.** Claude walks through each one when its phase starts.
- **Phase 2:**
  - An Anthropic Console organization, linked to plan credits where available, with App Attest registration.
  - An OpenAI API key, only if GPT should be in the assistant.
- **Phase 3:**
  - A Google Cloud project in Personal mode, with two OAuth clients: one for sync, and one marked "Use this client for an AI-powered agent" ([ADR 0019](decisions/0019-google-rules-for-ai-tools.md)).
  - A Microsoft Entra app registration, plus the IT conversation for a work account ([ADR 0011](decisions/0011-microsoft-365-work-accounts.md)).
  - An iCloud app-specific password.
  - Fly.io and Resend accounts.
- **Phase 4:** samples of workout and brain-training data. They stay in `private/`.

---

## 19. Out of scope

- An App Store release, other users or accounts, and Windows, Android or web versions of the app.
- Scraping or automating the ChatGPT and Claude websites.
- Email read tracking. Paid news APIs. Getting around paywalls.
- Two-way sync with Apple Reminders. Atrium is the source of truth; Siri capture comes later through a one-way bridge.
- "Brain age," population percentiles and medical claims. Readiness never increases training load.
- Payments on booking pages.

---

## 20. Research index

The reports live in the gitignored `private/research/` folder because they quote the owner's personal context.

| Report | Covers |
|---|---|
| `ai-hub.md` | Subscriptions vs API, embedded tabs, Atrium assistant, MCP, history import, AI cost |
| `tasks-notes-habits.md` | Tasks, notes, planner, habits, focus, best-in-class apps |
| `calendar-booking.md` | Calendar access per provider, booking options, scheduling AI |
| `email-notifications.md` | Mail per provider, triage, safe rendering, the notification system |
| `journal.md` | Journaling apps, mood science, privacy, safety, resilience metrics |
| `news.md` | Free sources, ranking pipeline, briefing design, legal, cost |
| `gym-health.md` | Logging UX, progression, importer, HealthKit, readiness, exercise data |
| `brain-mind.md` | Brain-training program search, evidence, measurement battery, timing, resilience |
| `atrium-ux-design.md` | Liquid Glass, IA, dashboard, palette, insights, extra modules, design tokens |
| `tech-client.md` | Framework choice, module contract, persistence, toolchain, testing, distribution |
| `tech-backend.md` | Sync, server, hosting, security, AI infrastructure, cost model, MCP, ops |
