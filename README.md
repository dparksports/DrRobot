# Dr Robot

The Android device doctor. Connect a phone over USB and Dr Robot reads it, explains what is wrong in plain words, fixes what it safely can, turns off or removes preloaded bloat, flags apps that behave like malware, and remembers every issue across checkups. It also checks the files on this Mac — Downloads, Documents, Desktop, or any folder — for files that are not what they claim to be, and what is set to start automatically.

Built on Google's `adb`. No root needed. Nothing is installed on the phone. Nothing is uploaded.

- **Dr Robot CLI** — `checkup`, `triage`, `fix`, `debloat`, `malware`, `issues`, `report`, `watch`, `files`. Builds anywhere Swift builds.
- **Dr Robot.app** — the native app for non-technical users, at `Sources/DrRobotApp`. Its **Mac files** screen runs the file check and manages quarantine; it needs no phone. It builds with the bare Command Line Tools — no Xcode needed: SwiftUI's `State` is declared twice in current SDKs (a macro whose plugin ships only with Xcode, and the classic property wrapper), and the `@PlainState` typealias in `PlainState.swift` steers the code to the wrapper.

## What it does

| | Capability | How |
|---|---|---|
| **Connect** | USB (and the usual `adb` wireless debugging), first-ready-device or `--serial` | `adb devices -l`, `getprop` |
| **Checkup** | 16 quick + 7 full-only sources, plus 11 allow-listed settings keys: device integrity, apps and permissions, device admins, accessibility, overlays, battery, thermal, memory, storage, background alarms/jobs/power, crashes | `dumpsys`, `pm`, `cmd appops`, `settings get` (allow-listed keys), `logcat -b crash -d` |
| **Findings** | 26 rules, plain words: what it means, the evidence, what you can do | `Checkup/Rules.swift` |
| **Triage** | "Something's wrong": the checkup evidence, the timeline of what changed in the last 3 days, and a plain-word verdict for *was I hacked?* — ending, for a screen that looks broken, with one screenshot compared against the glass: a broken picture means software, a clean picture means display hardware. Read-only, like every checkup | `Triage.swift`, `Screenshots.swift` |
| **Fixes** | A library of exact recipes with exact reverses: caches, background hogs, risky permissions, Play Protect, core apps a cleaner broke, crashing apps | `Fixes/` |
| **Fix modes** | **Diagnose only · Careful · Recommended · Aggressive · Custom** — the user picks | `Fixes/Fixes.swift` |
| **Debloat** | Per-OEM profiles (Samsung One UI, Google extras, budget-carrier) built from a device census; turn off or remove for the user; everything restorable | `Debloat/` |
| **Malware** | Every user-installed app scored on the rights it holds; unseen-by-design scope stated plainly | `Malware/Indicators.swift` |
| **Files** | 12 rules on the files in Downloads, Documents and Desktop (or folders you name): what each file really is versus what its name says, documents that run code when opened, scripts with dangerous commands, configuration profiles, archives that hold programs, Android app files and the rights they ask for — plus what is set to start automatically | `FileScan/` |
| **Quarantine** | A flagged file is moved out of the way only when you name it; the way back is written down before it moves; nothing is ever deleted; restoring never overwrites | `FileScan/Quarantine.swift` |
| **Issue ledger** | Each finding tracked per phone: first/last seen, open / fixed / went away / dismissed, alerts when something serious comes back | `Issues/IssueStore.swift` |
| **Reports** | Markdown per checkup; redacted copy for sharing | `Report.swift` |
| **Audit** | Every command run on a phone, to change it or undo a change, appended to a log | `Fixes/Executor.swift` |

## Fix modes — the user chooses

A visible selector in the app, `--mode` on the command line, remembered, default **Recommended**.

| Mode | Safe, phone-wide fixes (clear caches, restore Play Protect, re-enable a core app) | Undoable changes to one app (restrict background, revoke a permission, turn off / remove a preload) | Cannot be undone (uninstall an app, erase its data) |
|---|---|---|---|
| **Diagnose only** | — | — | — |
| **Careful** | confirm each | confirm each | confirm each |
| **Recommended** | one confirmation | confirm each | confirm each |
| **Aggressive** | batched | batched in one go | confirm each |
| **Custom** | tick exactly what to run | tick exactly what to run | confirm each |

Safety floors that no mode crosses: packages in the `neverTouch` set are never offered; a change that cannot be undone is never batched; every change is recorded with its reverse *before* it runs.

## Honest scope

- **"Fix any issue"** means a library of precise recipes for the common classes of trouble — low memory, battery drain from a background app, full storage, repeat crashes, risky permissions, preloads, a missed security update, a core app another tool disabled. Anything outside it gets *"no safe automatic fix"* plus the steps to do it by hand. Dr Robot never guesses.
- **"Clean malware"** means user-installed apps and the ways they persist: device-administrator rights, accessibility services, overlays, sideloaded apps with sensitive permissions. A firmware-level implant cannot be seen or removed without root; the report says so rather than declaring the phone clean.
- Dr Robot works only as the `adb` shell user (uid 2000) and only on user 0. A phone managed by an organization (device owner) is diagnosed but never changed.
- **The file check is not an antivirus.** There are no vendor signatures and no cloud lookup. It catches what hurts non-technical users most: a program named like a photo or document; a document with macros or one that fetches something when opened; a script that downloads and runs, or asks for the administrator password; a configuration profile that installs a root certificate; an app or installer Apple's own Gatekeeper would not vouch for, or that carries no download flag; an archive with a program inside; a startup item that runs a hidden script. A clean result means *"nothing suspicious by these checks"*, never *"no malware"*. Encrypted or exotic archives (7z, RAR) are reported as could-not-be-checked, not passed. Files on the phone are not checked yet.

## Quick start

Needs Google's platform-tools, not bundled: download them from
<https://developer.android.com/tools/releases/platform-tools> and unzip so that `~/Android/platform-tools/adb` exists (or set `DRROBOT_ADB` to its path).

On the phone: Settings → About phone → tap **Build number** seven times, then Settings → Developer options → **USB debugging** on. Accept the prompt when you connect.

```bash
DrRobot devices                   # is a phone connected?
DrRobot checkup --consent         # read it (about 30 s; --full adds battery/background/network detail)
DrRobot fix                       # the Recommended plan, as a dry run
DrRobot fix --mode aggressive     # the bolder plan — still a dry run
DrRobot fix --apply --consent     # run the Recommended plan
DrRobot fix --apply --yes restrict-background:com.example.app   # name the fixes that need their own OK
DrRobot debloat                   # preloaded apps to turn off
DrRobot debloat --only oem --cautious --apply --consent
DrRobot debloat-undo --package com.samsung.android.app.spage --apply
DrRobot malware                   # which apps hold worrying rights
DrRobot issues                    # the issue ledger
DrRobot report --redact --out report.md
DrRobot watch                     # re-check whenever a phone connects

DrRobot files --consent           # Downloads, Documents, Desktop + what starts automatically (changes nothing)
DrRobot files --folder ~/Projects --no-defaults
DrRobot files --quarantine <id>   # move one flagged file out of the way — the id names that file
DrRobot files --restore <id>      # put it back exactly where it was
DrRobot quarantine                # what is in quarantine, and how to put it back
```

The file check needs no phone. macOS itself asks once for permission to read each folder; a folder that is not granted is listed as could-not-be-checked, with where to allow it. Run without `--consent`, `DrRobot files` prints what the check reads and how to allow it, and exits with code `4`.

`DrRobot help` lists everything. Exit codes: `0` ok · `1` failed · `2` usage · `3` no phone · `4` consent needed.

## Safety model

- **Read-only by default.** Reading needs a one-time acknowledgement; changing needs a separate, explicit permission. Both are checked inside the engine, so neither the CLI nor the app can bypass them.
- **`--apply` or a confirmation is always required** to change anything. Every command is a dry run otherwise.
- **`neverTouch`** — a hard set of packages that keep calling, texting, mobile data, the Play Store and Samsung's core services working. Refused by the engine even if something upstream proposes them.
- **Record before execute.** The reverse of every change is on disk before the first command runs.
- **Verify after.** Each change is checked on the phone (`pm list packages`, `appops get`, `settings get`), and reported as "could not be confirmed" when it did not take.
- **User 0 only.** Work-profile apps are never touched.
- **Files are never deleted, never opened, never run.** The only change Dr Robot makes on this Mac is moving one named file into its own quarantine folder, recorded before it moves. Restore puts it back with its permissions and never overwrites. The fix modes do not apply here: every move asks.
- **Only your own startup items can be moved.** Ones that belong to the system are explained with the steps to take by hand, because removing them needs an administrator.
- Only use it on a phone you own or have been asked to fix.

## Privacy

Everything stays in the data directory (`~/Library/Application Support/DrRobot`, owner-only permissions; `--data-dir` to change it). There is no telemetry and no network use at all in the CLI. The only identifier collected is the phone's serial number; `--redact` masks it in reports. Raw captures are never written into the repository. Settings are read from an allow-list of keys — never a dump.

File names are personal too, so file scans get their own permission (`DrRobot consent --files`), stay in the data directory, and show the home folder as `~` in every report.

## Where things live

```
data/
  sessions/<serial>/<timestamp>/   checkup.json + raw/ (every dump, as read)
  issues/<serial>.json             the issue ledger
  debloat_history.json             what was turned off or removed, with how to restore
  audit.jsonl                      every command run on a phone
  reports/                         one Markdown report per checkup
  sessions/files/mac/<timestamp>/  one file scan, with the startup items checked
  quarantine/mac/<timestamp>/      files moved out of the way, exactly as they were
  quarantine/records.json          what was moved, from where, and how to put it back
  issues/mac.json                  the ledger for this Mac's files
  .consent · .modify_consent       the two permissions for phones
  .files_consent                   the permission to read files on this Mac
```

## Development

```bash
swift build --product DrRobot      # engine + CLI
swift build --product DrRobotApp   # the native app — same package, no Xcode needed
.build/debug/DrRobot demo          # the whole flow on a simulated phone and a made-up sample folder — no device needed
.build/debug/DrRobot selftest      # 273 offline checks: parsers, stores, modes, whole engine on a fake phone, the file check
Scripts/ci.sh                      # build + selftest + release artifacts in dist/ (CLI zip and DrRobot.app zip)
```

Zero third-party dependencies; Foundation only for the engine.

The selftests run the whole engine — mutations included — against an in-memory fake phone (`Testing/FakeAdb.swift`) that speaks exactly the command contract Dr Robot issues: consent gating, record-before-execute, verify-after, undo, the audit log, the managed-device refusal, and the guarantee that a checkup never issues a mutating command — even with modify consent on file. `DrRobot demo` runs the same simulated phone through the real CLI, so every screen of output can be seen without a device. Pass `--fixtures <dir>` to also parse real `dumpsys_*` captures in place; nothing is copied into the repo.

The file check is tested the same way: 123 checks on purpose-built sample files written to a temporary folder at test time — a program named like a photo, a document with macros, a PDF with JavaScript, a script that downloads and runs, a root-certificate profile, a LaunchAgent that runs a hidden script. Nothing there is real malware, no sample enters the repository, and no test reads a real person's folder. `Scripts/ci.sh` also points the selftest's home folder at a throwaway directory, so a regressing test cannot reach anyone's Downloads.

### The native app (`Sources/DrRobotApp`)

Part of the root package, and it builds without Xcode. Current SDKs declare SwiftUI's `State` twice — as a macro whose implementation lives in Xcode's `SwiftUIMacros` plugin, and as the classic property wrapper — and the compiler prefers the macro. A typealias can only name the type, so `@PlainState` (in `PlainState.swift`) resolves to the wrapper, which behaves the same at run time and needs no plugin. `Scripts/ci.sh` fails the build if a bare `@State` slips back in. `Scripts/make_app.sh` bundles the release binary as `dist/DrRobot.app` — icon rendered by `Scripts/make_icon.swift`, ad-hoc signed, not sandboxed (it must run `adb`).

It has the **Something's wrong** screen at the top of the sidebar — say what you noticed, run one read-only check, get the verdict with its evidence, and for a broken-looking screen the one-picture comparison of saved shot against glass — then the setup checklist (including a one-click install of Google's platform-tools, verified against the checksum Google publishes), the checkup scorecard, findings, the Fix screen with the mode selector, debloat, the malware review, the issue history, the report, and the **Mac files** screen: folders to check (the three standard ones as checkboxes, plus folders you add), one **Check files** button, a card per flagged file with *Show in Finder* and *Move to quarantine…* behind a confirmation, startup items, could-not-be-checked, and a Quarantine card with *Put back*. The last scan and everything in quarantine are there from launch, so a file can be put back days later. Every screen was rendered off-screen against the simulated phone and reviewed before release; the Mac files screen in every state, in light and dark appearance, with its model driven end to end on made-up folders.

## Verification status

| Area | Status |
|---|---|
| Engine + CLI, offline | 310/310 selftest checks (one more runs only with `--fixtures`); `DrRobot demo` renders the whole CLI flow on a simulated phone and a made-up sample folder |
| File check (this Mac) | Engine, CLI, quarantine and restore verified offline on purpose-built samples (123 checks): what each file really is, name tricks, documents that run code, scripts, profiles, archives, Android app files, startup items, the permission gate, quarantine → restore round trips, the audit log, the ledger. **Not an antivirus.** |
| File check on real folders | **Not yet run — by design.** No scan of anyone's real Downloads, Documents or Desktop has been made as part of development; the first one waits for that person's go-ahead. |
| File check in the native app | The Mac files screen, rendered off-screen in every state (no permission, consent sheet, fresh, flagged, after a quarantine, clean, startup items, busy) in light and dark appearance and reviewed; its model (folder choice, scan, permission gate, quarantine, restore) driven end to end on made-up folders: 10/10. Not yet used on a real person's folders. |
| Files on the phone | Not yet. Next release; verified on a connected S24 Ultra first. |
| Parsers against real phone output | 9/9 checks on captures from a Galaxy S24 Ultra (SM-S928U1, One UI on Android 17): device policy, batterystats, alarms, jobscheduler, notification listeners, connectivity, drop box, crash buffer |
| Live end-to-end checkup on the S24 Ultra | Done 2027-01-01, via `triage` (the same read-only collector → score → rules → ledger → session → report path as `checkup`): verdict "No signs of compromise" with evidence, report on disk. `--full` sources and the mutation path remain fake-only. |
| Triage flow ("Something's wrong") | Offline: 9 new checks inside the 310 (compromised and clean verdicts, the D26 dropper pattern, the report section, shot↔session linkage, the audit-recorded comparison, read-only guarantee). Live on the S24 Ultra 2027-01-01: triage verdict + report; the screenshots permission refused (exit 4) before being granted; one capture saved and viewed. The `--with-shot` interactive prompt still wants a real terminal. |
| Output formats not present in the captures | **Tolerant, not yet confirmed live**: `pm list packages -f -i -U` suffix order, `cmd appops query-op`, `dumpsys thermalservice`, `dumpsys battery`, `cmd package query-activities --brief`, `dumpsys vpn_management`. A missing source degrades to a note, never a failure. |
| Mutation path | Verified against the fake phone only. **Never yet run against a real device.** |
| Native app | Compiled with the bare Command Line Tools; every screen rendered off-screen against the simulated phone and reviewed |
| Re-proposing background restrictions | **Known gap** — the alarm/job/battery rules do not yet check whether an app is already background-restricted, so the same fix can be offered again after it is applied. The guard (`cmd appops query-op`) needs live output to confirm its format; pending a connected phone. |

## Relationship to DataHog

[DataHog](https://github.com/dparksports/DataHog) is the iOS investigator; it carries a small Android debloat module. Dr Robot lifts that module's foundations — the adb transport and parsers, the debloat history file format, the consent and report patterns — and goes deep on Android. The debloat history file is format-compatible, so a `debloat_history.json` from DataHog can be dropped in and Dr Robot keeps the restore paths.

---

Copyright © 2026 Dan Park.
Released under the [Apache License 2.0](LICENSE).
Made with ❤️ in California.
