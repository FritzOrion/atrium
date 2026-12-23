# 0001: Public repository, with personal data kept in a private folder

- **Status:** Accepted. Amended by [0023](0023-rename-to-atrium.md): the public app name is Atrium.
- **Date:** 2026-12-17
- **Deciders:** owner, Claude

## Context
The owner asked for the code to live in a **public** GitHub repository, on one condition: nothing public may reveal their personal or private information.

HQ is a personal app, so its planning material is full of personal context: the owner's accounts and subscriptions, budget, devices, health and training goals, and samples of their own data. The research reports quote all of it. Agents also need that context to make good decisions.

## Options
1. **Private repository** (the plan's original suggestion). Simple and safe, but not what the owner asked for.
2. **Public repository, kept clean by convention only.** Nothing stops a mistake. A single slip publishes personal data, and git history keeps it after the file is fixed.
3. **Public repository, plus a private local folder and automatic checks.** Personal context stays available to agents locally, and every commit and push is scanned.

## Decision
Option 3.
- **Owner context lives in `private/`.** The folder is gitignored and holds:
  - `OWNER.md`: profile, accounts, plans, budget, devices, goals and decisions
  - `research/`: the 11 research reports
  - personal data samples
  - `denylist.txt`: the terms that must never be published
- **Git hooks run `scripts/privacy-check.sh`** on every commit, commit message and push, after `make bootstrap`. They block:
  - denylisted terms
  - secrets and API tokens
  - email addresses, except no-reply and example addresses
  - absolute home-directory paths
  - forbidden files: anything in `private/`, `.env` files, keys and provisioning profiles
  - author or committer emails that aren't GitHub no-reply addresses
- **Commits use the GitHub login** and its no-reply email, set in the repo's local git config.
- **Public files refer to "the owner"** and keep requirements generic. The public app name is **HQ**; the owner's personal display name comes from gitignored config.
- **Test fixtures, screenshots and snapshot images use made-up data only.**
- **GitHub secret scanning with push protection** is enabled as a second layer.

## Consequences
- **Context is missing on fresh clones:** `private/` doesn't exist on a fresh clone, in CI or in a cloud agent session. Agents ask the owner instead of guessing. Builds must never depend on it.
- **Backup:** `private/` isn't backed up by GitHub and needs its own backup.
- **Images:** the check can't read them, so screenshots get a human or agent review before committing.
- **Hook setup:** hooks only run after `make bootstrap`. A clone without them has to rely on GitHub's push protection, which catches secrets but not personal terms.
- **Revisit if** collaborators join, or the owner decides some personal details (e.g. the app's display name) may be public.
