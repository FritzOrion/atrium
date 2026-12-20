# 0019: Google's rules for AI tools (spike B2, on paper)

- **Status:** Accepted: go, with the design below. This is the paper half of spike B2; the live check comes in Phase 3.
- **Date:** 2026-12-20
- **Deciders:** owner, Claude
- **Builds on:** [0008](0008-email-triage-first.md) (triage-first email) and [0013](0013-owner-owns-and-controls-all-data.md) (the owner owns and controls their data)

## Context
In Phase 3, HQ connects to a Google account directly. Gmail comes through the Gmail API, with push through Pub/Sub, and Google Calendar through its own API. Both use a Google "Personal mode" app that only the owner's account can authorize ([PLAN.md §7.5](../PLAN.md#75-account-connections)). AI is planned to use that data in several places:
- email triage: rules first, then Claude in a quarantined call ([0008](0008-email-triage-first.md))
- summaries and drafts (Email V2)
- the assistant's tools (Phase 2 onward)
- the AI Brief and the daily plan

On 24 November 2026, Google published new rules for AI tools that reach Gmail, Calendar and its other Workspace services. Technical enforcement starts on 1 February 2027. The research on 17 December left open whether the rules cover a personal app on a personal account. Spike B2 asks whether they apply to HQ, and whether HQ's Google plans should go ahead ([PLAN.md §12](../PLAN.md#12-spikes)).

This spike re-read Google's pages on 20 December 2026. A second, independent read then checked each claim below against them (sources at the end). It's a careful reading of public terms, not legal advice.

### What Google's rules say
**The Workspace AI Tools Addendum** (last modified 24 November 2026) adds to the Google APIs Terms of Service. Every developer whose app calls Google's APIs accepts those terms.
- **What it covers:** any "GWS Access Tool" that reaches user data through a "GWS Access Point".
  - A tool can be an AI agent, an AI harness, any software or application, an AI model, or a "service employing an AI model".
  - An access point can be one of Google's APIs, or any connector, proxy, command-line tool or third-party service that connects to a Google service.
- **Clause 1:** a tool that "is or is driven by" an AI agent, an AI harness, an AI model or a service employing one must use one of Google's MCP servers. Google's Workspace CLI also counts. The tool may not disguise what it is, or work around the requirement.
- **Clause 2** forbids, for every tool:
  - (a) storing user data in a way the API terms or Google's developer policy forbid, or using it for anything but "active, user-authorized tasks"
  - (b) keeping "Google Technical Information" for more than 30 days. That's what is derived from access, "including vector embeddings, memory indexes, user profiles, organizational graphs, and findings". It "does not include any user data", so the mail and events themselves fall under (a) and (d) instead.
  - (c) using that information for anything but active, user-authorized tasks
  - (d) keeping user data, or that information, after the tool is disconnected
  - (e) scraping beyond what a task needs
  - (f) training, fine-tuning, building evaluation datasets or distillation, with no exception for the user's own model
  - (g) using the data to build a product similar to a Google service
- **Clause 3:** if Google believes a tool did anything clause 2 forbids, it may cut the tool off. It may also suspend or end "your access to or use of" the API or the matching Google service, such as Gmail itself, "as necessary … to stop the activity".
- **No exceptions** for personal use or a single user. The addendum names the services it covers by pointing to Google's list of services under a Workspace agreement, which could be read as leaving personal accounts out. It doesn't say either way.

**The Google APIs Terms of Service and the developer policies,** which clause 2(a) brings in:
- **Consent:** a user's private content may go to a third party, such as an AI provider, only with "explicit opt-in consent from that user".
- **Copies:** no databases or permanent copies of content "unless expressly permitted by the content owner". Users must be able to export their data.
- **The developer policy:**
  - An in-app disclosure of what data is used and why must "immediately precede" an explicit request for consent.
  - User data and tokens are encrypted at rest.
  - Consent is asked for in context. Its example: "granularly require users to confirm the MCP, tool, skill, or other agentic behavior invocation".
  - Email clients, productivity tools and "generative AI summaries" are permitted uses of Gmail.
- **Other enforcement:**
  - Google may audit compliance.
  - It may "remove or restrict access to Google user data", or suspend access to its APIs and "other Google products and services".
  - It may end the API terms "for any reason".

**Google's developer pages and announcement:**
- **The rule:** "External AI agents or similar access tools" must reach Workspace data through MCP servers or the Workspace CLI. From 1 February 2027, those that call the REST APIs directly get only the free Standard tier's quotas. That's throttling, not blocking, and it's the only documented enforcement of clause 1.
- **The only exception** lets agents inside one Workspace organization skip MCP. A personal Google account has no organization, so it can't use it.
- **Marking AI clients:** an OAuth client that AI uses must tick "Use this client for an AI-powered agent", a self-declaration. "Traditional non-agent features should use a separate OAuth client." Google's MCP servers accept only clients that are ticked.
- **Google's Gmail and Calendar MCP servers:**
  - Their setup guide is "designed for individual developers on a personal Google Account". Personal mode sets them up with no verification.
  - The Standard tier is free: 5,000 requests a day per project for each product, plus per-minute limits. A Gmail search counts as 10 requests for now. Google says Gmail's costs will move to charging by item count and message format.
  - Gmail's `get_message` returns the subject, sender, recipients, date, labels and body as plain text. It doesn't return attachments.
  - They have no watch, push or change history, so they can't replace a sync engine.
  - On a personal account, reads and drafts run without asking. Sending, sharing and trashing need the user's approval, which Google's server asks for through MCP "form elicitation".
  - On a Workspace account, the admin's policy decides. By default it asks for approval even to read mail from outside the organization.
  - Google ties each approval to the exact request, so a changed request needs a new approval.
  - Screening for prompt injection is required: Google's Model Armor, or the developer's own protection, documented for the user.

## Options
1. **Split Google access by purpose.** HQ's ordinary features sync through Google's REST APIs with an ordinary OAuth client. Everything an AI reads or does in Google goes through Google's MCP servers, with a separate client marked as an agent.
   - Pros: keeps AI triage, summaries and the assistant's Google tools. It's the arrangement Google's own guidance describes, and it's free.
   - Cons: two clients for the owner to authorize, an MCP client on the server, Google's approval requests passed on to the owner, and some mail fetched twice.
2. **No AI on Google data.** Gmail and Google Calendar connect for ordinary features only. Triage uses rules plus Gmail's own `IMPORTANT` label and inbox categories, which Google computes.
   - Pros: the simplest. Clause 1 never applies.
   - Cons: no Claude triage, summaries or drafts for Gmail. From Phase 3, the assistant, the AI Brief and the daily plan couldn't use Google mail or calendars.
3. **IMAP with an app password,** hoping to stay outside Google's API terms.
   - Cons:
     - Google says app passwords "aren't recommended". Each one opens the whole Google account to the app, and they're revoked whenever the account's password changes.
     - The addendum's access points include any "connector", so IMAP may be covered anyway.
     - Choosing a path to escape a rule is the kind of workaround clause 1 forbids.
4. **Everything through MCP, with no REST.**
   - Cons: with no push or change history, alerts would depend on polling within 5,000 requests a day, and attachments can't be fetched. It can't run a mail client.

## Decision
**Go, with option 1.** These rules cover Gmail, Google Calendar and any Google service HQ adds later.

### Two OAuth clients
The owner's Personal-mode project has two clients, and the owner authorizes each one once.
- **The sync client** isn't marked as an agent. It runs HQ's ordinary features through the REST APIs:
  - Gmail's watch and history, the inbox, labels and archive
  - mail the owner sends
  - Google Calendar, including invites and RSVPs
- **The agent client** is marked "Use this client for an AI-powered agent". It's used only with Google's MCP servers, with the narrowest scopes the AI features need.
- Both tokens stay in the server's vault ([PLAN.md §7.4](../PLAN.md#74-the-companion-server)). Only the server calls Google's MCP servers.

### AI reads Google data only through Google's MCP servers
- **HQ's synced copies of mail and events never go to a model,** in the cloud or on a device. A module boundary keeps the code that feeds models away from them, and a test checks it.
- **Each AI feature that uses Google data starts off.**
  - Turning one on first shows what it reads, which AI provider receives it, and why. An explicit "Turn on" follows immediately.
  - That's the opt-in the API terms require before content goes to a provider such as Anthropic. It's also the disclosure the developer policy asks for.
  - Each action the feature proposes is still confirmed on its own.
- **Triage:** rules run first, on the synced copy. For mail the rules can't settle, the server fetches the message through Gmail's MCP server and passes it to the quarantined reader ([0008](0008-email-triage-first.md)).
- **Calendars:**
  - From Phase 3, Google calendars count as Google data even when Apple's calendar store syncs them. The AI Brief, the daily plan and the assistant then get Google events through Google's Calendar MCP server.
  - In Phases 1 and 2, HQ calls no Google API, and it has no server to reach Google's MCP servers with. AI may read every calendar in Apple's store, as the owner chose (reading 6 below).
- **HQ's extension for Claude Desktop and its remote connector** (spikes B7 and B6) never hand out Google data. If the owner wants Claude to read Gmail, they can connect Claude to Google's own MCP server directly.
- **Text the owner copies or shares into HQ is theirs,** like anything else they type.

### AI actions go through MCP, after the owner confirms
- **Each action starts as a proposal** (rule 5), which the owner can edit. Once they approve it, the server makes the MCP call: a draft, a label or a new event.
- **Google asks for approval itself for some actions,** such as sending, sharing and trashing.
  - HQ makes the call once the owner has finished editing, and shows Google's request as the approval. So the owner approves once.
  - Google's approval covers that exact request.
- **Mail the owner sends from HQ's composer is the owner's own action,** even when it started as an AI draft: they see the whole message and press Send. It uses the sync client.

### What HQ keeps, and for how long
- **Mail and events themselves** are kept only while the account is connected, and only as much as HQ's features need. The server keeps 30 days of email details, as planned.
  - They're encrypted at rest: with KMS keys on the server, and by Data Protection or FileVault on devices.
  - The owner, as the content owner, permits these copies.
- **Anything derived from them is deleted within 30 days,** on the server and on every device, whether AI or ordinary code made it:
  - triage labels and their reasons
  - summaries, and statistics or notes about senders
  - search indexes and embeddings
  - assistant chat turns that used Google data
- **Rules and lists the owner sets,** such as VIP senders or "never important", are the owner's own settings.
  - Triage feedback becomes such a rule only when the owner confirms it.
  - It never becomes a trained model or a stored set of example emails (clause 2(f)).
- **Items the owner makes from mail or events,** such as a task, a note or an event, are the owner's own records.
- **Disconnecting an account deletes everything HQ holds from it,** on the server and on every device: the copies, everything derived from them, and the tokens.
  - It lists the items the owner made from that account, so the owner can keep or delete them.
  - HQ makes the same promise for Microsoft and iCloud accounts too, so the owner has one rule to remember.
  - HQ's copies of mail and calendars stay out of iCloud, so the deletion is complete.

### Screening and cost
- **Prompt-injection screening is HQ's own, and the app documents it for the owner.**
  - Mail reaches a model with tools only through the quarantined reader's structured output (rule 5).
  - The reader also flags text aimed at an AI, and spike B8's red-team set tests that.
  - HQ doesn't use Model Armor, which would add a Google service that can log whole messages.
- **HQ stays on Google's free Standard tier.** It never turns on the paid Scaled tier.

### Readings this decision relies on
Google's terms leave these open. Each is HQ's reading, with what changes if Google reads it differently.
1. **Personal accounts are covered.** The addendum's list of services points to Workspace agreements, but Google's MCP guides and quota rules cover personal accounts too. HQ follows the rules either way.
2. **A model reading mail that ordinary code fetched counts as AI access.** Clause 1 covers a "service employing an AI model", and access through a proxy. That's why AI reads go through MCP.
3. **Everything derived from Google data counts as "Google Technical Information".** The addendum doesn't say whether, say, a summary of an email is user data or derived information. HQ deletes it within 30 days either way.
4. **A feature the owner has turned on, such as background triage, is an "active, user-authorized task".** Google doesn't define the phrase. If it means only a task the owner started just now, triage becomes something the owner runs ("Sort my inbox now"), or HQ falls back to option 2.
5. **Items the owner makes and rules the owner sets are the owner's own records.** The addendum makes no such exception. So disconnecting lists the items for the owner to decide. If Google disagrees, HQ deletes them on disconnect.
6. **Before Phase 3, AI may read Google calendars that Apple's calendar store syncs.** HQ calls no Google API then. This is the least certain reading. The terms bind anyone who has accepted them, and an access point can be "a third-party service" such as Apple's sync. The owner chose this reading over the strict alternative, which keeps Google calendars away from AI until Phase 3. If Google says that device calendar stores count, HQ switches to the strict alternative.
7. **Mail the owner sends from HQ's composer is the owner's own action,** even if it started as an AI draft.
8. **The owner, as the content owner, permits HQ's copies of their mail and events.** The API terms forbid copies "unless expressly permitted by the content owner".

## Result
**Google's rules apply to HQ from the day it first connects to a Google account directly, in Phase 3. HQ can meet them at no cost.**
- **Clause 2 and the API terms cover all of HQ's Google features,** with or without AI. HQ's server and apps are software that reaches Gmail and Google Calendar through Google's APIs.
- **Clause 1 covers any part of HQ where an AI model reads or acts on Google data** (reading 2).
- **Personal accounts:** Google doesn't say whether they're covered, and the spike found no Google statement on it. HQ assumes they are (reading 1):
  - Following the rules costs nothing.
  - Breaking them could cost access to Gmail or Google Calendar themselves. Google's user data policy also allows suspending its other products.
- **The enforcement date doesn't touch HQ's schedule.** HQ calls no Google API before Phase 3, which is months away. So nothing in HQ has to change by 1 February 2027.

**It fits Google's free tier with room to spare:**

| Server | What uses it | Requests a day | Free limit |
|---|---|---|---|
| Gmail | Triage reads of mail that rules can't settle: at most 150, at the plan's 150 emails a day ([§9](../PLAN.md#9-ai-models-and-monthly-cost)). Assistant searches: 10 requests each, so 20 searches is 200. | about 350 at most | 5,000 |
| Calendar | Reads for the AI Brief, the daily plan and the assistant, at 1 request each | a few dozen | 5,000 |

Google plans to change how Gmail's MCP requests are counted, so the Gmail figure will move. The margin is wide.

## Consequences
- **Phase 1A** builds the AI's calendar input behind one adapter. Then Phase 3 can send Google calendars through Google's MCP server without touching the daily plan.
- **Phase 2's assistant tools** are written so each tool's data source can change, for the same reason.
- **Phase 3:**
  - The owner creates both clients in the Personal-mode project ([PLAN.md §18](../PLAN.md#18-owner-to-dos)).
  - The server gets an MCP client for Google's servers, built on the official MCP TypeScript SDK. It passes Google's approval requests on to the owner's device.
  - It also brings the consent screens for AI features that use Google data, and the disconnect screen that lists the items made from an account.
  - The data map and the in-app Privacy & data list gain the consent, 30-day and disconnect rules when the Google connection is built (rule 10).
  - The question "May HQ learn your writing style for drafts?" ([PLAN.md §17](../PLAN.md#17-questions-for-later-phases)) now has limits:
    - the style comes from a guide the owner writes or approves
    - never fine-tuning
    - nothing derived from mail kept beyond 30 days
- **The live check, in Phase 3,** passes when, from HQ's server:
  - the agent client reads mail and events through Google's MCP servers for 7 days of triage, within the free tier
  - an AI-proposed send waits for the owner's approval, and nothing is sent without it
  - the sync client's REST calls work as before
  - disconnecting deletes every copy, on the server and on the devices, and a test checks it
- **What gets harder:**
  - two clients and two authorizations
  - an MCP client that handles Google's approval requests
  - a consent screen for each AI feature that uses Google data
  - some mail fetched twice
  - telling which calendars in Apple's calendar store come from Google, so that from Phase 3 the AI's calendar input leaves them out
  - AI output from Google data kept out of synced items, or removed after 30 days
  - without a connection, AI features can't see Google mail or events, though the ordinary screens still show them
- **A Workspace account** may need its admin to allow AI reads of mail from outside the organization, or triage would ask the owner each time. This doesn't apply to a personal account.
- **Fallback:** if the live check fails, or Google tightens the rules, option 2 still works. Gmail and Google Calendar connect without AI, and triage uses rules and Gmail's own importance markers.
- **Revisit when:**
  - Google says whether personal accounts are covered, whether device calendar stores are, or whether AI reading data that ordinary code fetched counts
  - Google defines "active, user-authorized tasks"
  - the MCP servers' tools, quotas or prices change

## Sources (checked 20 Dec 2026)
- Workspace AI Tools Addendum: https://workspace.google.com/terms/ai-tools/
- The services it covers (Workspace Services Summary): https://workspace.google.com/terms/user_features/
- Google APIs Terms of Service: https://developers.google.com/terms
- Google API Services User Data Policy: https://developers.google.com/terms/api-services-user-data-policy
- Workspace user data and developer policy: https://developers.google.com/workspace/workspace-api-user-data-developer-policy
- Google's announcement, 24 Nov 2026: https://workspaceupdates.googleblog.com/2026/11/mcp-servers-cli-standardized-usage-tiers-now-available.html
- Usage tiers, the agent rule and the internal-use exception (the older tools-safety page redirects here): https://developers.google.com/workspace/guides/quota-usage-tiers
- Marking a client for AI agents: https://support.google.com/cloud/answer/15549257
- Personal mode: https://support.google.com/cloud/answer/15544987
- Setting up Google's MCP servers: https://developers.google.com/workspace/guides/configure-mcp-servers
- Gmail MCP server: https://developers.google.com/workspace/gmail/api/guides/configure-mcp-server
- Gmail's `get_message` tool: https://developers.google.com/workspace/gmail/api/reference/mcp/tools_list/get_message
- Calendar MCP server: https://developers.google.com/workspace/calendar/api/guides/configure-mcp-server
- Gmail API and MCP quotas: https://developers.google.com/workspace/gmail/api/guides/quotas
- Approvals through form elicitation: https://developers.google.com/workspace/guides/mcp-elicitation
- MCP security and prompt-injection screening: https://developers.google.com/workspace/guides/configure-mcp-security
- Gmail labels, including `IMPORTANT` and the inbox categories: https://developers.google.com/workspace/gmail/api/guides/labels
- App passwords: https://support.google.com/mail/answer/185833
- Secondary coverage of the rules and their open questions: PPC Land, 16 Dec 2026, https://ppc.land/google-forces-outside-ai-agents-onto-its-workspace-servers-from-february-1/
