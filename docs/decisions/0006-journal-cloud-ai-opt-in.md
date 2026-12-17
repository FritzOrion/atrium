# 0006: Journal text reaches cloud AI only with a per-request opt-in

- **Status:** Accepted
- **Date:** 2026-12-17
- **Deciders:** owner, Claude

## Context
Journal entries are the most sensitive data in HQ.
- Apple's on-device model is private but small. It's fine for titles, tags and emotion suggestions, but weak at reflective feedback or weekly reviews.
- Cloud models are much better at those, but the text leaves the device.

## Options
1. **Never** send journal text to cloud AI.
2. **Per-request opt-in:** cloud AI works on journal text only when the owner confirms that specific request.
3. **Always allowed**, once enabled in Settings.

## Decision
Option 2.
- The on-device model is the default for all personal text.
- **Every cloud request that includes journal text:**
  - shows exactly what will be sent and to which provider;
  - needs explicit confirmation;
  - is written to the audit log.
- **A journal marked "never leaves this device"** never syncs and is never sent to any cloud AI.
- Notifications never show journal text.

## Consequences
- Cloud features such as the weekly review add a confirmation step. That friction is intended.
- **The AI layer needs a sensitivity gate:** content from the Journal is tagged, and any cloud call carrying it is blocked unless a fresh confirmation is attached.
- **Revisit if** the on-device model becomes capable enough for weekly reviews.
