# 0010: Booking pages are built in-house

- **Status:** Accepted. Built in Phase 5.
- **Date:** 2026-12-17
- **Deciders:** owner, Claude

## Context
Other people book time with the owner. The booking page must:
- check every connected calendar for conflicts
- look like HQ, on the owner's own domain, without third-party branding
- make bookings first-class HQ data for the dashboard, alerts and assistant

## Options
1. **Calendly Free or Google appointment schedules.** Free, but each checks only one calendar.
2. **Paid tools** (Calendly paid, SavvyCal and similar). Removing branding or using your own domain costs about $10–20+ a month. Cal.com went closed-source in April 2026.
3. **In-house, on Cloudflare Workers.** Rejected, because the companion server already holds the calendar connections.
4. **In-house, on the companion server** ([0004](0004-companion-server.md)).

## Decision
Option 4.

| Area | MVP |
|---|---|
| Event types | 1–3, with weekly hours, overrides, buffers, minimum notice, a booking window and a daily cap |
| Calendars | Conflict checks across all connected calendars |
| Guest email | Confirmation with a calendar file, plus links to reschedule or cancel |
| Control | Approval mode and single-use links |
| Protection | Turnstile bot checks and rate limits |
| Owner alert | A push notification for each new booking |

## Consequences
- **We own the hard parts:** the availability engine, time zones, emails and spam protection.
- **We get:** no subscription fee, and bookings the rest of HQ can use.
- **Needs:** a domain (owner to-do, decision D8).
