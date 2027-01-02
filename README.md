# Dr Robot

**Plug in your Android phone over USB. Dr Robot diagnoses it in ~30 seconds in plain English.**  
Nothing is installed on the phone. Nothing is uploaded. Nothing changes unless you say so.

![Erratic Android Phone? 3 Simple Steps](docs/infographics/drrobot-how-it-works.png)

## Do This Right Now (30 Seconds)

1. **Open `DrRobot.app`** — if `adb` isn't installed yet, click **Install from Google** inside the app (verified against Google's checksum).
2. **On your phone:** **Settings → About phone → tap Build number 7 times** → **Developer options → USB debugging ON** → plug in USB and tap **Allow**.
3. **Click _Something's wrong_** (fast *"was I hacked?"* or broken-screen check) or **_Check phone_**.

> **Safety guarantee:** Read-only by default · Core calling/texting/Play Store packages are `neverTouch` · Every automatic or per-app fix writes its **Undo** record before running.

![Fast, Light & Smooth by Design](docs/infographics/drrobot-speed-engine.png)

---

## Need More Detail?

<details>
<summary><strong>All CLI commands (Phone + Mac files)</strong></summary>

```bash
DrRobot devices                   # is a phone connected?
DrRobot wifi                      # this Mac's Wi-Fi + what phones the network is advertising
DrRobot wifi --pair 483209        # pair with the code the phone's pairing screen shows — no cable from here on
DrRobot wifi --connect 192.168.1.42:41559   # reconnect a phone paired earlier
DrRobot triage --consent          # "Something's wrong" check (~30 s, read-only)
DrRobot checkup --consent         # quick check (--full adds battery/background/network detail)
DrRobot fix                       # preview the Recommended plan (dry run)
DrRobot fix --apply --consent     # run the Recommended plan
DrRobot debloat                   # preloaded bloat to turn off (restorable)
DrRobot malware                   # apps holding worrying combinations of rights
DrRobot issues                    # issue history across checkups
DrRobot report --redact --out report.md

# Check this Mac (no phone needed — not an antivirus)
DrRobot files --consent           # Downloads, Documents, Desktop + startup items
DrRobot files --quarantine <id>   # move one flagged file out of the way (never deleted)
DrRobot files --restore <id>      # put it back exactly where it was
```

Exit codes: `0` ok · `1` failed · `2` usage · `3` no phone · `4` consent needed.

</details>

<details>
<summary><strong>Capabilities, Fix Modes & Honest Scope</strong></summary>

- **Checkup & Triage:** 16 quick + 7 full-only `adb` sources + 11 allow-listed settings keys, 26 plain-word rules, 3-day change timeline, and one-screenshot comparison for display software vs hardware.
- **Connect over Wi-Fi:** no cable after the first pair — mDNS finds the phone on the same network as this Mac (finding it *is* the same-network proof), you type the six digits its pairing screen shows, and every pair/connect lands in the audit log. Finding D10 keeps watching the switch afterwards.
- **Fix Modes:** **Diagnose only · Careful · Recommended · Aggressive · Custom** (irreversible uninstalls are never batched and always ask individually).
- **Honest scope:** Organization-managed phones are diagnosed only. Firmware-level implants cannot be seen without root (reports say so plainly). The Mac file check catches disguised files, macro docs, risky scripts, profiles, and hidden startup items — it is not a signature antivirus.

</details>

<details>
<summary><strong>Native App, Privacy & Data Folders</strong></summary>

- **Native macOS App (`Sources/DrRobotApp`):** Apple HIG **Titanium Editorial** design with **System / Light (Daylight Paper) / Dark (Night Titanium)** eye-comfort themes, GPU-accelerated `SwiftUI Canvas` infographics, and ~2.5 MB footprint with zero third-party dependencies.
- **100% Local:** Data lives in `~/Library/Application Support/DrRobot` (`sessions/`, `issues/`, `debloat_history.json`, `audit.jsonl`, `reports/`, `quarantine/`). Zero telemetry.

</details>

<details>
<summary><strong>Build from Source, Local CI & Verification</strong></summary>

```bash
swift build --product DrRobot      # engine + CLI
swift build --product DrRobotApp   # native SwiftUI app (bare Command Line Tools, no Xcode needed)
.build/debug/DrRobot demo          # full simulated flow (no device needed)
.build/debug/DrRobot selftest      # 336 offline checks (fake phone + Mac file checks)
Scripts/make_icon.swift            # render robot doctor + stethoscope app icon
Scripts/make_infographics.swift    # render 2K Titanium Editorial infographics
Scripts/ci.sh                      # build + selftest + release zips in dist/
```

- **Offline selftest:** `336/336` pass (`1` skipped without `--fixtures`), including `123` Mac file-check/quarantine tests.
- **Real device captures:** `9/9` parser checks and live `triage` verified on a Galaxy S24 Ultra (`SM-S928U1`, One UI on Android 17). Mutation path is fake-phone verified only.
- **Relationship to [DataHog](https://github.com/dparksports/DataHog):** Shares `adb` transport/parser foundations and compatible `debloat_history.json` format.

</details>

---

Copyright © 2026 Dan Park.  
Released under the [Apache License 2.0](LICENSE).  
Made with ❤️ in California.
