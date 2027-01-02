# Dr Robot

**The local Android device doctor for your Mac.** Connect an erratic Android phone over USB and Dr Robot reads it, explains what is wrong in plain words, fixes what it safely can, turns off or removes preloaded bloat, flags apps that behave like malware, and remembers every issue across checkups. It also checks files on this Mac — Downloads, Documents, Desktop, or any folder — for disguised files and hidden startup items.

Built on Google's `adb`. No root needed. **Nothing is installed on the phone. Nothing is uploaded.**

![Erratic Android Phone? 3 Simple Steps](docs/infographics/drrobot-how-it-works.png)

---

## Native macOS App & Smooth Graphics Engine

- **DrRobot.app** — the native SwiftUI app (`Sources/DrRobotApp`) designed for non-technical users, with an Apple HIG **Titanium Editorial** interface, grouped sidebar navigation, and **System / Light (Daylight Paper) / Dark (Night Titanium)** eye-comfort themes.
- **At-a-glance infographics:** GPU-accelerated `SwiftUI Canvas` vector gauges (`HealthGaugeRing`, `SeverityBarChart`, `VitalMeterTile`) render smoothly with zero offscreen bitmap bloat.
- **Fast & memory-efficient:** Pure Swift and Foundation with zero third-party dependencies (~2.5 MB app bundle — no Electron or bundled browser RAM overhead).
- **No Xcode required:** Builds with the bare macOS Command Line Tools (`@PlainState` in `PlainState.swift` steers SwiftUI's `State` away from Xcode's macro plugin).
- **DrRobot CLI** — `checkup`, `triage`, `fix`, `debloat`, `malware`, `issues`, `report`, `watch`, `files`.

![Fast, Light & Smooth by Design](docs/infographics/drrobot-speed-engine.png)

---

## What It Does

| Capability | Plain-Word Summary | Implementation |
|---|---|---|
| **Connect** | USB (or `adb` wireless debugging), first-ready-device or `--serial` | `adb devices -l`, `getprop` |
| **Checkup** | 16 quick + 7 full-only sources + 11 allow-listed settings keys: integrity, apps & permissions, admins, accessibility, overlays, battery, thermal, memory, storage, background alarms/jobs/power, crashes | `dumpsys`, `pm`, `cmd appops`, `settings get`, `logcat` |
| **Findings** | 26 rules in plain words: what it means, the evidence, what you can do | `Checkup/Rules.swift` |
| **Triage** | *"Something's wrong"*: checkup evidence, 3-day change timeline, plain-word verdict for *was I hacked?*, and one-screenshot comparison for broken-screen diagnosis | `Triage.swift`, `Screenshots.swift` |
| **Fixes** | Exact recipes with exact reverses: caches, background hogs, risky permissions, Play Protect, core apps broken by cleaners, crashing apps | `Fixes/` |
| **Fix modes** | **Diagnose only · Careful · Recommended · Aggressive · Custom** — you choose | `Fixes/Fixes.swift` |
| **Debloat** | Per-OEM profiles (Samsung One UI, Google extras, budget-carrier); turn off or remove for user 0; everything restorable | `Debloat/` |
| **Malware** | Every user-installed app scored on the rights it holds; unseen-by-design scope stated plainly | `Malware/Indicators.swift` |
| **Mac files** | 12 rules on Downloads, Documents, Desktop (or custom folders): file-type mismatches, macro docs, risky scripts, config profiles, archives with programs, APKs, startup items | `FileScan/` |
| **Quarantine** | Moves one named file out of the way; records the exact reverse first; never deletes; restoring never overwrites | `FileScan/Quarantine.swift` |
| **Issue ledger** | Tracks each finding per phone: first/last seen, open / fixed / went away / dismissed, regression alerts | `Issues/IssueStore.swift` |
| **Reports & Audit** | Markdown report per checkup (`--redact` for sharing) + append-only command audit log | `Report.swift`, `Fixes/Executor.swift` |

---

## Fix Modes — You Choose

A visible selector in the app, `--mode` on the CLI, remembered, default **Recommended**:

| Mode | Safe, phone-wide fixes (clear caches, Play Protect, re-enable core app) | Undoable changes to one app (restrict background, revoke permission, debloat) | Cannot be undone (uninstall app, erase data) |
|---|---|---|---|
| **Diagnose only** | — | — | — |
| **Careful** | confirm each | confirm each | confirm each |
| **Recommended** | one confirmation | confirm each | confirm each |
| **Aggressive** | batched | batched in one go | confirm each |
| **Custom** | tick exactly what to run | tick exactly what to run | confirm each |

Safety floors that no mode crosses: `neverTouch` core packages are never offered; irreversible changes are never batched; every change is recorded with its reverse *before* it runs.

---

## Honest Scope

- **"Fix any issue"** means a library of precise recipes for common trouble — low memory, background battery drain, full storage, repeat crashes, risky permissions, preloads, a missed security update, or a disabled core app. Anything outside it gets *"no safe automatic fix"* plus manual steps. Dr Robot never guesses.
- **"Clean malware"** covers user-installed apps and their persistence hooks (device admins, accessibility services, overlays, sideloaded apps with sensitive rights). A firmware-level implant cannot be seen or removed without root; reports state this plainly rather than giving a false all-clear.
- Dr Robot runs as the `adb` shell user (uid 2000) on user 0 only. Organization-managed phones (device owner) are diagnosed but never modified.
- **The Mac file check is not an antivirus.** There are no vendor signatures or cloud lookups. It catches tricks that hurt non-technical users most (programs disguised as photos/docs, macro documents, curl-pipe scripts, root-cert profiles, un-notarized apps, archives holding executables, hidden LaunchAgents). Clean means *"nothing suspicious by these checks"*, never *"no malware"*.

---

## Quick Start

Dr Robot uses Google's `platform-tools` (`adb`), which can be installed in one click inside **DrRobot.app** (checksum-verified directly from Google) or downloaded from <https://developer.android.com/tools/releases/platform-tools> to `~/Android/platform-tools/adb` (or set `DRROBOT_ADB`).

On your Android phone: **Settings → About phone → tap Build number 7 times**, then **Settings → Developer options → USB debugging on**, and tap **Allow** when you connect.

```bash
DrRobot devices                   # is a phone connected?
DrRobot checkup --consent         # read it (~30 s; --full adds battery/background/network detail)
DrRobot fix                       # preview the Recommended plan (dry run)
DrRobot fix --mode aggressive     # preview the bolder plan (still a dry run)
DrRobot fix --apply --consent     # run the Recommended plan
DrRobot fix --apply --yes restrict-background:com.example.app
DrRobot debloat                   # preloaded apps to turn off
DrRobot debloat --only oem --cautious --apply --consent
DrRobot debloat-undo --package com.samsung.android.app.spage --apply
DrRobot malware                   # apps holding worrying combinations of rights
DrRobot issues                    # the issue ledger
DrRobot report --redact --out report.md
DrRobot watch                     # re-check whenever a phone connects

DrRobot files --consent           # Downloads, Documents, Desktop + startup items (read-only)
DrRobot files --folder ~/Projects --no-defaults
DrRobot files --quarantine <id>   # move one flagged file out of the way
DrRobot files --restore <id>      # put it back exactly where it was
DrRobot quarantine                # list quarantined files and how to restore
```

Exit codes: `0` ok · `1` failed · `2` usage · `3` no phone · `4` consent needed.

---

## Safety & Privacy

- **Read-only by default:** Reading needs a one-time acknowledgement; modifying needs a separate, explicit permission — both enforced inside `DrRobotCore`.
- **`--apply` or confirmation required:** Every command is a dry run otherwise.
- **`neverTouch`:** Hard-coded protection for calling, texting, mobile data, Play Store, and core Samsung services.
- **Record before execute & verify after:** Every reverse is written to disk before running, and each change is re-checked on the phone afterward.
- **100% local:** Everything stays in `~/Library/Application Support/DrRobot` (owner-only permissions; `--data-dir` to override). Zero telemetry, zero cloud uploads.

```
data/
  sessions/<serial>/<timestamp>/   checkup.json + raw/
  issues/<serial>.json             phone issue ledger
  debloat_history.json             disabled/removed packages + restore paths
  audit.jsonl                      every command run on a phone
  reports/                         Markdown reports
  sessions/files/mac/<timestamp>/  Mac file scan + startup items
  quarantine/mac/<timestamp>/      quarantined files (never deleted)
  quarantine/records.json          exact restore records
  issues/mac.json                  Mac file ledger
  .consent · .modify_consent       phone permissions
  .files_consent                   Mac files permission
```

---

## Development & Local CI

```bash
swift build --product DrRobot      # engine + CLI
swift build --product DrRobotApp   # native SwiftUI app (no Xcode needed)
.build/debug/DrRobot demo          # full simulated flow (no device needed)
.build/debug/DrRobot selftest      # 310 offline checks (fake phone + Mac file checks)
Scripts/make_icon.swift            # render robot doctor + stethoscope app icon
Scripts/make_infographics.swift    # render 2K Titanium Editorial infographics
Scripts/ci.sh                      # build + selftest + release zips in dist/
```

---

## Verification Status

| Area | Status |
|---|---|
| Engine + CLI, offline | **310/310** selftest checks pass (`1` skipped without `--fixtures`); `DrRobot demo` runs the full flow on a simulated phone |
| File check (this Mac) | Verified offline on purpose-built samples (`123` checks): file-type mismatches, macros, scripts, profiles, archives, APKs, startup items, quarantine → restore round trips. **Not an antivirus.** |
| File check on real folders | **Not yet run — by design.** Waits for user consent on real Downloads, Documents, or Desktop |
| Native app | Compiled with bare Command Line Tools; **System / Light (Daylight Paper) / Dark (Night Titanium)** themes; off-screen rendered and verified across states |
| Parsers against real phone output | `9/9` checks on captures from a Galaxy S24 Ultra (`SM-S928U1`, One UI on Android 17) |
| Live end-to-end checkup on S24 Ultra | Done via `triage`: verdict *"No signs of compromise"* with evidence and report on disk |
| Mutation path | Verified against the in-memory fake phone (`Testing/FakeAdb.swift`); **not yet run against a real device** |

---

## Relationship to DataHog

[DataHog](https://github.com/dparksports/DataHog) is the iOS investigator; it carries a small Android debloat module. Dr Robot lifts that module's foundations — the `adb` transport and parsers, the `debloat_history.json` format, and the consent/report patterns — and goes deep on Android.

---

Copyright © 2026 Dan Park.
Released under the [Apache License 2.0](LICENSE).
Made with ❤️ in California.
