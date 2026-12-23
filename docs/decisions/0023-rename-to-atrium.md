# 0023: The app is named Atrium

- **Status:** Accepted
- **Date:** 2026-12-22
- **Deciders:** owner, Claude

## Context
The app was called "HQ" in public, a placeholder until the owner chose a name. They chose **Atrium**, and made an icon to go with it.

A name is cheap to change now and expensive later:
- No synced data, saved sign-ins or recovery codes exist under the old name.
- After the Apple Developer Program starts, an app's bundle ID can't change once a build is uploaded, and a CloudKit container ID can't be deleted.

One group of names is different. The sealed-value format mixes the text `HQ sealed values v1` and similar labels into its encryption keys, so a careless find-and-replace would change the encryption.

## Options
1. **Change only the name people see.** The smallest change, but the code, commands and docs would say HQ for good, and every new file would have to pick a side.
2. **Rename everything, the encryption labels too.** One name everywhere, at the cost of a new format version and new test vectors from the independent implementation. Only developers ever see these labels.
3. **Rename everything except the encryption labels.** One name everywhere a person looks, and the format stays as specified and tested.

## Decision
Option 3. The old names go away completely, with no aliases:

| Before | Now |
|---|---|
| HQ | Atrium |
| `HQKit`, `HQModule`, `HQCard` and the other `HQ…` names | `AtriumKit`, `AtriumModule`, `AtriumCard` |
| `.hqStyle`, `.hqPrimary` and the other `hq…` names | `.atriumStyle`, `.atriumPrimary` |
| `hq://` links | `atrium://` |
| `-HQDayPhase` and the other launch arguments | `-AtriumDayPhase` |
| `HQ_…` build settings and environment variables | `ATRIUM_…` |
| Bundle ID `app.personalhq.hq` | `app.personalatrium.atrium`, the public default |
| `Application Support/HQ/HQ.sqlite` | `Application Support/Atrium/Atrium.sqlite` |
| Keychain service `HQ content keys` | `Atrium content keys` |
| `hq_seal` and the other SQL functions | `atrium_seal` |
| Log subsystem `hq` | `atrium` |
| GitHub repository `personal-hq` | `atrium`. GitHub redirects the old address, unless a new repository takes the old name. |

**These keep the old name on purpose:**
- **The encryption format:** the versions `hq1` and `hqr1`, the labels `HQ key ID v1`, `HQ sealed values v1` and `HQ recovery code v1`, and the test vectors ([spec](../privacy/encryption-format.md)).
- **ADRs 0001 to 0022.** Accepted ADRs aren't edited, so they still say HQ. Read their names through the table above.

**The icon:**
- `App/Atrium/AppIcon.icon` holds the owner's picture, made with an image generator, as one flat 1024-pixel layer. Its light, shadow and glass are part of the picture, so Apple's own glass effects stay off. Xcode makes every size and appearance from it.
- `MenuBarSymbol` redraws the icon's four panels as a vector in one color, for the Mac menu bar. The menu bar used `square.grid.2x2.fill` before, which the Library tab also uses.

## Consequences
- **Old copies of the app are separate apps.** The new bundle ID gives Atrium its own container, so it starts with an empty database and signed-out tabs. Nothing was in the old ones.
- **The Mac copy that runs the 30-day sign-in test** ([0020](0020-chatgpt-and-claude-tabs.md)) is now "Atrium Sign-in Test". The test hadn't started.
- **Tests guard the labels that stay.** Renaming them makes the known-answer tests in `SealingTests` fail.
- **Snapshot tests can miss a changed word.** They allow 0.5% of an image to differ, and five images that said "HQ" still passed after the rename. After changing text that many screens share, record every snapshot again and read the images.
- **The icon adds about 6 MB to the iPhone app,** because Xcode stores large light, dark and tinted copies of the picture.
