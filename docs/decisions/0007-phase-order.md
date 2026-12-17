# 0007: Phase order

- **Status:** Accepted
- **Date:** 2026-12-17
- **Deciders:** owner, Claude

## Context
After Phase 0 (Foundations) and Phase 1 (Today), four phases could run in different orders:
- **Assistant** builds on Phase 1's data and needs no server.
- **Inbox** brings in the companion server.
- **Body & Mind** needs no server.
- **Booking & News** both need the server.

## Decision
**0 Foundations → 1 Today → 2 Assistant → 3 Inbox → 4 Body & Mind → 5 Booking & News → 6 Depth.**
- Each phase ends with a TestFlight build in daily use and a demo against its exit criteria (PLAN.md §11).
- The owner approves each phase before the next starts.

## Consequences
- The assistant arrives early, while there's already real data to act on.
- The server arrives with the first feature that needs it.
- Replacing the gym spreadsheet waits until Phase 4. Because Body & Mind needs no server, it could move ahead of Inbox if the owner asks.
