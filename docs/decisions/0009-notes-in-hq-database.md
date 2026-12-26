# 0009: Notes live in the HQ database

- **Status:** Accepted. Amended by [0024](0024-sync-through-cloudflare-d1.md): notes sync through Cloudflare D1, not CloudKit.
- **Date:** 2026-12-17
- **Deciders:** owner, Claude

## Context
Notes must link to tasks, events, emails and journal entries, sync across devices, and be searchable alongside every other module.

## Options
1. **The HQ database** (SQLiteData, synced through CloudKit), with lossless Markdown export.
2. **Plain Markdown files in a folder** (Obsidian-compatible), synced through iCloud Drive.

## Decision
Option 1.

## Consequences
- **What we gain:**
  - first-class links and backlinks to any HQ item
  - one FTS5 search index
  - revision history
  - the same sync path as everything else
- **What we owe:**
  - Markdown export must be lossless and tested.
  - Import from Apple Notes and Obsidian.
- The editor stores portable blocks plus plain text, whichever editor wins the bake-off (spike C2).
