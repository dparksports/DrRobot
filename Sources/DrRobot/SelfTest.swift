import Foundation
import DrRobotCore

/// Offline test suite — the same `check` style as DataHog's selftest. Every pure
/// parser gets a fixture, every store a round-trip, and the whole engine runs
/// end to end against `FakeAdb`, mutations included, with no phone attached.
///
/// `--fixtures DIR` additionally parses sanitized-in-place captures from a real
/// phone (the files are read where they are; nothing is copied into the repo).
enum SelfTest {

    static func run(fixturesDir: String?) async -> Int32 {
        var pass = 0, fail = 0, skipped = 0
        func check(_ cond: Bool, _ name: String, _ detail: String = "") {
            if cond {
                pass += 1
                print("PASS  \(name)")
            } else {
                fail += 1
                print("FAIL  \(name)\(detail.isEmpty ? "" : " — " + detail)")
            }
        }
        func skip(_ name: String, _ why: String) {
            skipped += 1
            print("SKIP  \(name) — \(why)")
        }
        func section(_ t: String) { print("\n== \(t) ==") }

        let temp = NSTemporaryDirectory() + "drrobot-selftest-" + UUID().uuidString
        Paths.ensure(temp)
        defer { try? FileManager.default.removeItem(atPath: temp) }

        func mutating(_ cmd: [String]) -> Bool {
            guard cmd.count >= 2 else { return false }
            switch cmd[0] {
            case "pm": return ["disable-user", "enable", "uninstall", "trim-caches", "clear"].contains(cmd[1])
            case "settings": return cmd[1] == "put" || cmd[1] == "delete"
            case "am": return cmd[1] == "set-standby-bucket"
            case "cmd":
                return (cmd.count >= 3 && cmd[1] == "appops" && cmd[2] == "set")
                    || (cmd.count >= 3 && cmd[1] == "package" && cmd[2] == "install-existing")
            default: return false
            }
        }

        // MARK: A. Parsers

        section("Parsers")

        let (devs, _) = Adb.parseDevices("""
        List of devices attached
        R5CXT000X7Q      device usb:18874368 product:e3quew model:SM_S928U1 device:e3q transport_id:1
        C8TFAKE000001  unauthorized usb:1 transport_id:2
        emulator-5554    offline product:sdk_gphone64_arm64 device:emu64a transport_id:3

        """)
        check(devs.count == 3 && devs[0].state == .ready && devs[0].model == "SM_S928U1"
              && devs[1].state == .unauthorized && devs[2].state == .offline,
              "parseDevices: ready / unauthorized / offline")

        let props = Adb.parseProps("[ro.product.model]: [SM-S928U1]\n\n[ro.build.version.release]: [17]\n\n[ro.boot.flash.locked]: [1]\n\n")
        check(props["ro.product.model"] == "SM-S928U1" && props["ro.build.version.release"] == "17"
              && props["ro.boot.flash.locked"] == "1" && props.count == 3,
              "parseProps: getprop dump")

        let pkgs = Adb.parsePackages("""
        package:/data/app/~~hQ0abc==/pkg-k1==/base.apk=com.example.app installer=null uid:10123
        package:/system/app/Settings/Settings.apk=com.android.settings installer=null uid:1000
        package:/product/app/Chrome/Chrome.apk=com.android.chrome uid:10100 installer=com.android.vending
        garbage line

        """)
        check(pkgs.count == 3, "parsePackages: count", "\(pkgs.count)")
        let first = pkgs.first
        check(first?.packageID == "com.example.app" && first?.uid == 10123 && first?.installer == nil && first?.system == false,
              "parsePackages: base64 path, sideloaded (installer null)")
        let third = pkgs.count > 2 ? pkgs[2] : nil
        check(third?.installer == "com.android.vending" && third?.uid == 10100 && third?.system == true,
              "parsePackages: either suffix order; /product counts as system")

        check(Adb.parsePackageIDs("package:com.a\npackage:com.b\n\n") == ["com.a", "com.b"], "parsePackageIDs")
        check(Adb.parseLauncherComponents("priority=0 preferredOrder=0 match=0x108000\n  com.android.settings/.Settings\n  com.evil.trojan/.Main\n")
              == ["com.android.settings", "com.evil.trojan"], "parseLauncherComponents")

        let mem = Adb.parseMeminfo("MemTotal:       12000000 kB\nMemAvailable:    2000000 kB\nSwapTotal:       8000000 kB\nSwapFree:        4000000 kB\nCached:          2000000 kB\n")
        check(mem.totalKB == 12_000_000 && mem.availableKB == 2_000_000 && mem.swapUsedKB == 4_000_000
              && abs(mem.availableFraction - 1.0 / 6) < 0.001,
              "parseMeminfo")

        let rss = Adb.parseMeminfoRSS("""
        ** MEMINFO in pid 1497 [com.android.systemui] **
                   Pss  Private  Private
         Total    Dirty    Clean
         Total   310211        0
         Total RSS by process:
            300,000K: com.hog.tracker (pid 5012)
            250,000K: com.android.systemui (pid 1497)
            120,000K: com.evil.trojan (pid 5011)
             10,000K: [kworker/u16:5] (pid 1)

         Total RSS by OOM adjustment:
            900,000K: System (pid 1497)
        """)
        check(rss["com.hog.tracker"] == 300_000 && rss["com.android.systemui"] == 250_000 && rss["[kworker/u16:5]"] == nil
              && rss["System"] == nil,
              "parseMeminfoRSS: only the per-process section, kernel threads skipped", "\(rss)")

        let policyText = """
        Current Device Policy Manager state:
          Immutable state:
            mHasFeature=true

          Enabled Device Admins (User 0, provisioningState: 0):
            com.samsung.android.kgclient/.agent.KGDeviceAdminReceiver:
              uid=10104
              testOnlyAdmin=false
              policies:
                wipe-data
                reset-password
                limit-password
                force-lock
              passwordQuality=0x0
              minimumPasswordLetters=1
            com.evil.trojan/.AdminReceiver:
              uid=10234
              testOnlyAdmin=false
              policies:
                wipe-data
                force-lock
              passwordQuality=0x0

          Enabled Device Admins (User 10, provisioningState: 0):
            com.corp.work/.Admin:
              uid=101034
              policies:
                wipe-data

          Device state cache:
            Device provisioned: true
            Device Owner Type: -1
            Has PO:

        """
        let pol = ParseSecurity.devicePolicy(policyText)
        check(pol.admins.count == 2 && pol.admins[0].packageID == "com.samsung.android.kgclient"
              && pol.admins[0].policies == ["wipe-data", "reset-password", "limit-password", "force-lock"]
              && pol.admins[0].uid == 10104 && pol.admins[0].component == "com.samsung.android.kgclient/.agent.KGDeviceAdminReceiver",
              "devicePolicy: Samsung KG admin with policies (real One UI format)", "\(pol.admins)")
        check(pol.admins.count > 1 && pol.admins[1].policies == ["wipe-data", "force-lock"]
              && pol.deviceOwner == nil && pol.profileOwner == nil,
              "devicePolicy: second admin, work-profile admin excluded, no owner")
        let owner = ParseSecurity.devicePolicy("Device Owner:\n  admin=ComponentInfo{com.corp.mdm/.Admin}\n  User restrictions setup:\n")
        check(owner.deviceOwner == "com.corp.mdm", "devicePolicy: device owner")
        let po = ParseSecurity.devicePolicy("  Has PO: 0:com.android.workprofile\n  Device Owner Type: -1\n")
        check(po.profileOwner != nil, "devicePolicy: profile owner")

        let comps = ParseSecurity.components("com.evil.trojan/.A11y:com.sec.android.app.launcher/.Svc:null")
        check(comps == ["com.evil.trojan/.A11y", "com.sec.android.app.launcher/.Svc"]
              && ParseSecurity.package(ofComponent: "com.evil.trojan/.A11y") == "com.evil.trojan"
              && ParseSecurity.components("null").isEmpty,
              "components: settings value → components → package")
        check(ParseSecurity.isOn("1") && ParseSecurity.isOn("true") && !ParseSecurity.isOn("null")
              && ParseSecurity.isOff("0") && !ParseSecurity.isOff("null"),
              "isOn / isOff distinguish off from unset")

        check(ParseSecurity.packageList("com.evil.trojan: allow\n  com.good.app (allow)\nNo packages.\n")
              == ["com.evil.trojan", "com.good.app"], "packageList: app-ops query output")
        check(ParseSecurity.appOpMode("SYSTEM_ALERT_WINDOW: deny\n", op: "SYSTEM_ALERT_WINDOW") == "deny"
              && ParseSecurity.appOpMode("No operations.\n  Uid mode: default\n", op: "SYSTEM_ALERT_WINDOW") == "default"
              && ParseSecurity.appOpMode("Uid mode: ignore\n", op: "RUN_ANY_IN_BACKGROUND") == "ignore",
              "appOpMode")

        let box = ParseSecurity.dropbox("Drop box contents: 3 entries\nMax entries: 1000\n\n2026-12-20 09:12:03 data_app_anr\n2026-12-19 22:40:11 system_app_crash\n2026-12-19 21:05:42 data_app_anr\n")
        check(box.total == 3 && box.byTag["data_app_anr"] == 2 && box.byTag["system_app_crash"] == 1
              && box.recent.first?.tag == "data_app_anr",
              "dropbox: entries by tag")
        check(ParseSecurity.dropbox("Drop box contents: 0 entries\n\n(No entries found.)\n").total == 0, "dropbox: empty")

        let crashes = ParseSecurity.crashes("""
        --------- beginning of crash
        12-20 22:50:01.123  5030  5030 E AndroidRuntime: FATAL EXCEPTION: main
        12-20 22:50:01.123  5030  5030 E AndroidRuntime: Process: com.crashy.app, PID: 5030
        12-20 22:55:10.004  5031  5031 E AndroidRuntime: FATAL EXCEPTION: main
        12-20 22:55:10.004  5031  5031 E AndroidRuntime: Process: com.crashy.app, PID: 5031
        12-20 23:01:02.000  5040  5040 F DEBUG   : pid: 5040, tid: 5040, name: com.hog.tracker  >>> com.hog.tracker <<<
        """)
        check(crashes.count == 2 && crashes[0].packageID == "com.crashy.app" && crashes[0].javaCrashes == 2
              && crashes[1].packageID == "com.hog.tracker" && crashes[1].nativeCrashes == 1,
              "crashes: Java and native, per process", "\(crashes)")
        check(ParseSecurity.crashes("").isEmpty, "crashes: empty buffer")

        let bat = ParseHardware.battery("Current Battery Service state:\n  AC powered: false\n  status: 4\n  health: 2\n  present: true\n  level: 77\n  scale: 100\n  voltage: 4342\n  temperature: 331\n  technology: Li-poly\n")
        check(bat?.level == 77 && bat?.health == "good" && bat?.temperatureC == 33.1 && bat?.status == "not charging",
              "battery: AOSP format")
        let batCycles = ParseHardware.battery("  health: 3\n  level: 50\n  temperature: 412\n  Battery cycle count: 812\n")
        check(batCycles?.health == "overheating" && batCycles?.cycleCount == 812 && batCycles?.temperatureC == 41.2,
              "battery: health code, cycle count")
        check(ParseHardware.battery("nothing here") == nil, "battery: not a battery dump → nil")

        check(ParseHardware.thermal("Thermal Status: 2 = MODERATE\nThermal Status Timestamp: 1\n") == "2 = MODERATE"
              && ParseHardware.thermalIsNominal("0 = NOMINAL") && !ParseHardware.thermalIsNominal("3 = SEVERE")
              && ParseHardware.thermalIsNominal(nil),
              "thermal")

        let st = ParseHardware.storage("Filesystem     1K-blocks      Used Available Use% Mounted on\n/dev/block/dm-11 244190848 220600000  21853660  91% /data\n")
        check(st != nil && st!.usedBytes == 220_600_000 * 1024 && st!.freeBytes == 21_853_660 * 1024
              && st!.usedFraction > 0.90,
              "storage: df -k", "\(String(describing: st))")
        let stH = ParseHardware.storage("Filesystem      Size   Used  Avail Use% Mounted on\n/dev/block/dm-11   233G   210G    21G  91% /data\n")
        check(stH != nil && stH!.totalBytes > 200_000_000_000 && stH!.usedBytes == 210 * 1_073_741_824, "storage: df -h suffixes")

        let power = ParseHardware.powerUsers("""
          Estimated power use (mAh):
            Capacity: 5000, Rated: 4855, Typical: 5000, Computed drain: 3046, actual drain: 3046
            Global
            screen: 491 apps: 491
            cpu: 641 apps: 640 duration: 11h 39m 13s 190ms
          UID u0a131: 1587 fg: 954 (2h 19m 20s 302ms) bg: 142 (1h 29m 30s 895ms) fgs: 0.0387 (1s 55ms) cached: 71.7 (10h 28m 9s 470ms)
              screen=419 cpu=20.0 cpu:fg=18.0 cpu:bg=1.74
              (on battery, screen on) screen=419 cpu=18.3
          UID u0a57: 452 fg: 8.15 (3h 16m 18s 907ms) fgs: 444 (1d 1h 47m 4s 873ms)
              cpu=12.0 cpu:fg=5.47 cpu:fgs=6.48
          UID 1047: 225 bg: 225
              cpu=220 cpu:bg=220 sensors=5.16 sensors:bg=5.16

        All partial wake locks:
          Wake lock 1000realtime:
        """)
        check(power.count == 3 && power[0].uidString == "u0a131" && power[0].mah == 1587 && power[0].backgroundMah == 142
              && power[0].foregroundServiceMah.map { abs($0 - 0.0387) < 0.0001 } == true && power[1].uidString == "u0a57"
              && power[1].offScreenMah == 444 && power[2].uidString == "1047" && power[2].mah == 225,
              "powerUsers: real One UI batterystats format", "\(power)")

        let alarms = ParseHardware.alarms("  Pending alarms per uid: [1000:7, 1001:1, u0a57:1, u0a124:26, u0a142:4]\n\n  App Standby Parole: false\n")
        check(alarms.count == 5 && alarms[0].uidString == "u0a124" && alarms[0].pending == 26, "alarms: pending per uid", "\(alarms)")
        check(ParseHardware.alarms("nothing").isEmpty, "alarms: no stats → empty")

        var jobText = "  Registered jobs:\n"
        for i in 1...10 { jobText += "  JOB #u0a283/\(i): a1b2c3d com.hog.tracker/.SyncJobService\n" }
        jobText += "  JOB #u0a283/3: a1b2c3d com.hog.tracker/.SyncJobService\n"
        jobText += "  JOB #u0a81/-100: bfbe341 com.android.providers.downloads/.DownloadIdleService\n"
        jobText += "  JOB #u0a81/69: ce1bc05 DownloadManager:com.android.providers.downloads\n"
        jobText += "  JOB #u0a92/1203005: b2e0a24 com.sec.android.app.samsungapps/.jobscheduling.PollJobService\n"
        let jobs = ParseHardware.jobs(jobText)
        let hogJobs = jobs.first { $0.uidString == "u0a283" }
        let dlJobs = jobs.first { $0.uidString == "u0a81" }
        check(jobs.count == 3 && hogJobs?.registered == 10 && dlJobs?.registered == 2,
              "jobs: counted once per job id (real One UI lines)", "\(jobs)")
        check(ParseHardware.package(ofJobComponent: "DownloadManager:com.android.providers.downloads") == "com.android.providers.downloads"
              && ParseHardware.package(ofJobComponent: "com.hog.tracker/.SyncJobService") == "com.hog.tracker",
              "jobs: component → package")

        let details = ParseHardware.packageDetails("""
        Package [com.evil.trojan] versionCode=7 targetSdk=22 versionName=2.3.4
          codePath=/data/app/~~e==/com.evil.trojan-e==
          installerPackageName=null
          firstInstallTime=2026-02-01 10:00:00
          lastUpdateTime=2026-06-01 10:00:00
          requested permissions:
            android.permission.INTERNET
            android.permission.READ_SMS
            android.permission.RECORD_AUDIO
          install permissions:
            android.permission.INTERNET: granted=true
          runtime permissions:
            android.permission.READ_SMS: granted=true, flags=[ GRANTED_BY_USER ]
            android.permission.RECORD_AUDIO: granted=false, flags=[ GRANTED_BY_USER ]
          User 0: ceDataInode=1 installed=true hidden=false stopped=false notLaunched=false enabled=0 instant=false visible=false

        """)
        check(details.targetSDK == 22 && details.versionName == "2.3.4" && details.installer == nil
              && details.requested.count == 3 && details.granted == ["android.permission.READ_SMS"]
              && details.enabledState == 0 && details.installedForUser == true && details.firstInstall == "2026-02-01 10:00:00",
              "packageDetails", "\(details)")

        let vpn = ParseSecurity.vpn("VPN MANAGER\n  mAlwaysOn=false mLockdownEnabled=false mPackage=com.vpn.client mInterface=tun0\n",
                                    connectivity: "Active default network: 105\n")
        let noVpn = ParseSecurity.vpn(nil, connectivity: "Active default network: 100\n")
        check(vpn.package == "com.vpn.client" && vpn.tunInterface == "tun0" && noVpn.package == nil && noVpn.tunInterface == nil
              && ParseHardware.defaultNetwork("Active default network: none\n") == "none",
              "vpn / default network")

        check(Paths.parseStamp("2026-12-24 08:31:58") != nil && Paths.parseStamp("not a stamp") == nil
              && Paths.dumpsysStamp(Paths.parseStamp("2026-12-24 08:31:58")!) == "2026-12-24 08:31:58",
              "parseStamp: dumpsys install/update stamps parse and round-trip")

        // MARK: B. Fix modes & plan

        section("Fix modes")

        check(FixMode.allCases.count == 5 && FixMode.defaultMode == .recommended
              && FixMode.allCases.map { $0.rawValue } == ["diagnose", "careful", "recommended", "aggressive", "custom"],
              "Five user-selectable modes; Recommended is the default")
        for m in FixMode.allCases {
            check(m.confirmation(for: .manual) == .manual && m.confirmation(for: .irreversible) != .batch,
                  "\(m.rawValue): manual stays manual, irreversible is never batched")
        }
        check(FixMode.recommended.confirmation(for: .safe) == .batch
              && FixMode.recommended.confirmation(for: .reversible) == .each
              && FixMode.recommended.confirmation(for: .irreversible) == .each,
              "Recommended: safe batched, app changes individual, irreversible individual")
        check(FixMode.aggressive.confirmation(for: .safe) == .batch
              && FixMode.aggressive.confirmation(for: .reversible) == .batch
              && FixMode.aggressive.confirmation(for: .irreversible) == .each,
              "Aggressive: everything undoable batched, irreversible still individual")
        check(FixMode.diagnoseOnly.confirmation(for: .safe) == .skip
              && FixMode.careful.confirmation(for: .safe) == .each
              && FixMode.custom.confirmation(for: .safe) == .batch,
              "Diagnose only / Careful / Custom policies")

        let manualFix = Recipes.manual(id: "manual:D01:x", title: "Do it", detail: "By hand", steps: ["One", "Two"], openPackage: "x", rule: "D01")
        let trojan = Recipes.uninstallApp("com.evil.trojan", label: "Trojan", reason: "It is trojan.")
        check(manualFix.cls == .manual && manualFix.commands.isEmpty && manualFix.steps.count == 2
              && trojan.cls == .irreversible && trojan.undo.isEmpty && trojan.verify == .packageAbsent("com.evil.trojan"),
              "Recipes: manual and irreversible shapes")
        let restrict = Recipes.restrictBackground("com.hog.tracker", label: "Hog")
        check(restrict.cls == .reversible && restrict.commands.count == 2 && restrict.undo.count == 2
              && restrict.commands[0] == ["cmd", "appops", "set", "com.hog.tracker", "RUN_ANY_IN_BACKGROUND", "ignore"]
              && restrict.undo[1] == ["am", "set-standby-bucket", "com.hog.tracker", "active"],
              "Recipes: restrict-background with its exact reverse")
        check(Recipes.trimCaches().cls == .safe && Debloat.defaultAction(for: .recommended) == .disable
              && Debloat.defaultAction(for: .aggressive) == .uninstall && Debloat.defaultAction(for: .careful) == .disable,
              "Recipes: trim-caches is safe; debloat action follows the mode")

        check(BloatProfile.neverTouch.isDisjoint(with: BloatProfile.entries.map { $0.packageID }),
              "Bloat profile: no entry is also neverTouch")
        check(Set(BloatProfile.entries.map { $0.packageID }).count == BloatProfile.entries.count, "Bloat profile: no duplicate entries")
        check(BloatProfile.defaults(from: nil) == [.ads, .analytics] && BloatProfile.defaults(from: "oem,google") == [.oem, .google]
              && BloatProfile.defaults(from: "all").count == BloatCategory.allCases.count
              && BloatProfile.defaults(from: "nonsense").isEmpty,
              "Debloat: category selection")
        let never = Debloat.resolve(Fix(id: "debloat:com.android.phone", title: "x", detail: "", cls: .reversible,
                                        rule: Debloat.ruleID, subject: "com.android.phone"), action: .disable)
        check(never == nil, "neverTouch: a core package cannot be resolved into a debloat fix")

        // MARK: C. Stores, consent, shell

        section("Stores & consent")

        check(Consent.level(dataDir: temp + "/consent") == .none && !Consent.Level.none.allowsReading
              && !Consent.Level.analysis.allowsModifying,
              "Consent: starts at none; read consent does not allow changes")
        Consent.grantAnalysis(dataDir: temp + "/consent")
        let lvl1 = Consent.level(dataDir: temp + "/consent")
        Consent.grantModify(dataDir: temp + "/consent")
        let lvl2 = Consent.level(dataDir: temp + "/consent")
        Consent.revokeModify(dataDir: temp + "/consent")
        check(lvl1 == .analysis && lvl2 == .modify && lvl2.allowsModifying
              && Consent.level(dataDir: temp + "/consent") == .analysis,
              "Consent: grant read, grant modify, withdraw modify")

        let ds = DebloatStore(dataDir: temp + "/ds")
        ds.record(DebloatRecord(packageID: "com.x.y", name: "X", action: .disable, serial: "S1", canRestore: true))
        ds.record(DebloatRecord(packageID: "com.a.b", name: "A", action: .uninstall, serial: "S1", canRestore: true))
        ds.record(DebloatRecord(packageID: "com.a.b", name: "A", action: .uninstall, serial: "S2", canRestore: true))
        check(ds.load().count == 3 && ds.records(forSerial: "S1").count == 2, "DebloatStore: round-trip, per-serial view")
        ds.record(DebloatRecord(packageID: "com.x.y", name: "X", action: .uninstall, serial: "S1", canRestore: true))
        check(ds.load().count == 3 && ds.records(forSerial: "S1").first { $0.packageID == "com.x.y" }?.action == .uninstall,
              "DebloatStore: a second record replaces the first")
        check(ds.reappeared(presentPackageIDs: ["com.x.y", "com.other"], serial: "S1").map { $0.packageID } == ["com.x.y"],
              "DebloatStore: reappeared = removed packages that are present again")
        ds.clear(packageID: "com.x.y", serial: "S1")
        check(ds.load().count == 2, "DebloatStore: clear")

        let issueStore = IssueStore(dataDir: temp + "/issues", serial: "S1")
        let fA = Finding(rule: "D01", severity: .high, title: "A", subject: "com.a",
                         fixes: [Fix(id: "fix-a", title: "a", detail: "", cls: .reversible, rule: "D01")])
        let fB = Finding(rule: "D24", severity: .info, title: "B", subject: "airplane-mode")
        let d0 = issueStore.sync([fA, fB])
        check(d0.new.count == 2 && issueStore.count(state: .open) == 2, "IssueStore: first checkup opens every finding")
        let d1 = issueStore.sync([fA])
        check(d1.persisting.map { $0.id } == ["D01#com.a"] && d1.new.isEmpty && d1.resolved.map { $0.id } == ["D24#airplane-mode"],
              "IssueStore: seen again persists, absent resolves")
        let d2 = issueStore.sync([fA, fB])
        check(d2.persisting.count == 2 && d2.regressed.isEmpty && d2.reopened.isEmpty && d2.alerts.isEmpty,
              "IssueStore: a trivial issue that returns is not an alert", "\(d2)")
        _ = issueStore.sync([])
        let d4 = issueStore.sync([fA])
        check(d4.regressed.map { $0.id } == ["D01#com.a"] && d4.regressed.first?.regressions == 1,
              "IssueStore: a serious issue that returns is a regression")
        let fixedAt = Date()
        check(issueStore.markFixed(fixIDs: ["fix-a"], at: fixedAt) == 1 && issueStore.count(state: .fixed) == 1, "IssueStore: markFixed")
        let d5 = issueStore.sync([fA], at: fixedAt.addingTimeInterval(60))
        check(d5.alerts.isEmpty && d5.reopened.isEmpty && issueStore.count(state: .fixed) == 1,
              "IssueStore: a just-fixed issue is given time before it is judged")
        let d5b = issueStore.sync([fA], at: fixedAt.addingTimeInterval(IssueStore.fixGrace + 60))
        check(d5b.reopened.map { $0.id } == ["D01#com.a"] && issueStore.count(state: .open) == 1,
              "IssueStore: a fix that did not hold reopens after the grace period")
        issueStore.dismiss("D24#airplane-mode")
        let d6 = issueStore.sync([fA, fB])
        check(d6.new.isEmpty && d6.persisting.count == 1 && issueStore.load().first { $0.id == "D24#airplane-mode" }?.state == .dismissed,
              "IssueStore: dismissed issues stay quiet")

        let audit = Audit(dataDir: temp + "/audit")
        audit.record(AuditEvent(serial: "S1", fixID: "trim-caches", phase: "apply", command: ["pm", "trim-caches", "4G"], exitCode: 0, ok: true, verified: nil, note: "Bytes freed: 1"))
        audit.record(AuditEvent(serial: "S1", fixID: "undo:x", phase: "undo", command: ["pm", "enable", "x"], exitCode: 0, ok: true, verified: true, note: "Undone."))
        let back = audit.recent(limit: 10)
        check(back.count == 2 && back[0].phase == "undo" && back[1].command?.first == "pm" && back[1].exitCode == 0,
              "Audit: append-only JSONL round-trip")

        do {
            let echo = try await Shell.run("/bin/echo", ["hello"])
            check(echo.ok && echo.out == "hello\n" && echo.code == 0, "Shell: captures stdout", "\(echo)")
        } catch {
            check(false, "Shell: captures stdout", "\(error)")
        }
        do {
            let t0 = Date()
            var timedOut = false
            do { _ = try await Shell.run("/bin/sleep", ["5"], timeout: 0.3) } catch ShellError.timedOut { timedOut = true } catch { }
            check(timedOut && Date().timeIntervalSince(t0) < 3.5, "Shell: a hung command is terminated within the grace period")
        }
        do {
            let big = try await Shell.run("/usr/bin/head", ["-c", "300000", "/dev/zero"])
            check(big.out.utf8.count == 300_000, "Shell: drains output far beyond the pipe buffer", "\(big.out.utf8.count)")
        } catch {
            check(false, "Shell: drains output far beyond the pipe buffer", "\(error)")
        }

        check(Paths.dataDir(override: "/tmp/drrobot-x") == "/tmp/drrobot-x"
              && Paths.dataDir(override: "  ") == Paths.dataDir(override: nil)
              && Paths.dataDir(override: nil).hasSuffix("/Library/Application Support/DrRobot"),
              "Paths: override wins; default is home-relative")
        check(Paths.parseDay("2026-11-05") != nil && Paths.parseDay("garbage") == nil, "Paths.parseDay")

        check(fmtKB(12_000_000) == "11.44 GB" && fmtKB(2_000_000) == "1.91 GB"
              && fmtBytes(220_600_000 * 1024) == "210.38 GB" && fmtKB(1024) == "1.0 MB"
              && fmtKB(512) == "512 KB" && fmtKB(1_073_741_824) == "1.00 TB",
              "size formatting: kilobytes in, the right human unit out", fmtKB(12_000_000))

        let a1 = Args(["--mode", "aggressive", "--apply", "--yes", "a, b"], optionsWithValue: Cli.optionsWithValue)
        check(a1.value("--mode") == "aggressive" && a1.has("--apply") && a1.list("--yes") == ["a", "b"] && a1.unknown.isEmpty,
              "Args: valued options, flags, lists")
        let a2 = Args(["--mode", "--apply"], optionsWithValue: Cli.optionsWithValue)
        let a3 = Args(["--bogus"], optionsWithValue: Cli.optionsWithValue)
        check(a2.unknown == ["--mode (missing value)"] && a2.has("--apply"), "Args: a valued option must have a value")
        check(a3.unknown == ["--bogus"], "Args: unknown flags are reported")

        // MARK: D. The whole engine on a fake phone

        section("Engine — fake phone")

        let f = makeSample()
        let adb = Adb(transport: f)
        let dir = temp + "/engine"
        let (list, listNote) = await adb.listDevices()
        check(list.count == 1 && list[0].state == .ready && list[0].serial == f.serial && listNote == nil,
              "listDevices through the transport")
        DebloatStore(dataDir: dir).record(DebloatRecord(packageID: "com.samsung.android.app.tips", name: "Samsung Tips",
                                                        action: .disable, serial: f.serial, canRestore: true))
        let r = await Engine.checkup(adb: adb, device: list[0], full: true, dataDir: dir)
        let c = r.checkup

        check(c.device.model == "SM-S928U1" && c.device.androidVersion == "17" && c.device.bootloaderLocked == true
              && c.device.verifiedBootState == "green" && !c.device.suPresent && c.device.totalRAMKB == 12_000_000,
              "deviceInfo from getprop", "\(c.device)")
        check(c.userPackages.map { $0.packageID } == ["com.crashy.app", "com.evil.trojan", "com.good.app", "com.hog.tracker"],
              "user apps distinguished from system apps", "\(c.userPackages.map { $0.packageID })")
        check(c.package("com.samsung.android.app.spage")?.profile != nil && c.package("com.android.settings")?.system == true
              && c.package("com.evil.trojan")?.installer == nil && c.package("com.good.app")?.installer == "com.android.vending",
              "packages: profile joined, installer of record kept")
        check(c.admins.count == 2 && c.admins[0].packageID == "com.samsung.android.kgclient" && c.deviceOwner == nil,
              "device policy", "\(c.admins)")
        check(c.accessibilityServices.count == 2 && c.accessibilityEnabled
              && c.accessibilityServices.contains("com.evil.trojan/.A11yService"), "accessibility services")
        check(c.overlayAllowed == ["com.evil.trojan", "com.good.app"] && c.installAllowed.isEmpty, "app-ops: overlays")
        check(c.settings["global/adb_enabled"] == "1" && c.settings["global/package_verifier_enable"] == "1"
              && c.settings["global/airplane_mode_on"] == "0", "settings (allow-listed keys)")
        let b = c.battery
        check(b?.level == 77 && b?.health == "good" && b?.temperatureC == 33.1, "battery", "\(String(describing: b))")
        check(c.thermalStatus == "0 = NOMINAL", "thermal")
        check(c.memory.totalKB == 12_000_000 && c.memory.availableFraction < 0.17 && c.memory.swapUsedFraction == 0.5, "memory")
        check(c.rssByProcess["com.hog.tracker"] == 300_000 && c.package("com.hog.tracker")?.memoryKB == 300_000
              && c.package("com.good.app")?.memoryKB == 110_000,
              "per-app memory (sandboxed process folded into its app)", "\(c.rssByProcess)")
        check((c.storage?.usedFraction ?? 0) > 0.90, "storage", "\(String(describing: c.storage))")
        check(c.powerUsers.first?.uidString == "u0a102" && c.powerUsers.first?.mah == 900
              && c.powerUsers.first?.packageID == "com.hog.tracker", "power users mapped to packages", "\(c.powerUsers)")
        check(c.alarms.first?.pending == 120 && c.alarms.first?.packageID == "com.hog.tracker", "alarms", "\(c.alarms)")
        check(c.jobs.first?.registered == 10 && c.jobs.first?.packageID == "com.hog.tracker", "jobs", "\(c.jobs)")
        check(c.anrCount == 3 && c.crashes.first?.packageID == "com.crashy.app" && c.crashes.first?.javaCrashes == 3,
              "drop box and crash buffer")
        check(c.supportsCacheClear, "pm help probed for --cache-only")
        let evil = c.package("com.evil.trojan")
        check(evil?.requestedPermissions.contains("android.permission.READ_SMS") == true
              && evil?.grantedPermissions == ["android.permission.READ_SMS"] && evil?.targetSDK == 22
              && evil?.hasLauncher == false && c.package("com.good.app")?.hasLauncher == true,
              "package details: permissions, target SDK, launcher entry", "\(String(describing: evil))")
        check(c.package("com.samsung.android.samsungpositioning")?.enabledState == 3
              && c.package("com.samsung.android.samsungpositioning")?.enabled == false, "a core package that was disabled by the user")
        check(c.warnings.isEmpty && c.missingSources.isEmpty, "no warnings on a healthy connection", c.warnings.joined(separator: " | "))

        // The read-only guarantee: a checkup must never issue a mutating command — even when
        // Dr Robot holds permission to change phones.
        let callsDuringCheckup = f.calls
        check(!callsDuringCheckup.isEmpty, "checkup actually read the phone", "\(callsDuringCheckup.count) commands")
        check(!callsDuringCheckup.contains { mutating($0) },
              "checkup is strictly read-only",
              callsDuringCheckup.filter { mutating($0) }.map { $0.joined(separator: " ") }.joined(separator: " | "))
        check(!callsDuringCheckup.contains { $0.first == "reboot" } && !callsDuringCheckup.contains { $0.contains("settings") && $0.count > 1 && $0[1] != "get" },
              "checkup never reboots and never writes a setting")
        let fConsented = makeSample()
        Consent.grantModify(dataDir: temp + "/consented")
        _ = await Engine.checkup(adb: Adb(transport: fConsented), device: list[0], full: true, dataDir: temp + "/consented")
        check(!fConsented.calls.contains { mutating($0) },
              "checkup stays read-only even with modify consent on file")

        func has(_ id: String) -> Bool { c.findings.contains { $0.id == id } }
        func severity(_ id: String) -> Severity? { c.findings.first { $0.id == id }?.severity }
        check(has("D01#com.evil.trojan") && severity("D01#com.evil.trojan") == .critical && !has("D01#com.samsung.android.kgclient"),
              "D01: a third-party admin that can wipe is critical; the maker's own admin is not flagged")
        check(has("D02#com.evil.trojan") && !has("D02#com.sec.android.app.launcher") && severity("D02#com.evil.trojan") == .critical,
              "D02: accessibility service from a sideloaded app is critical; the launcher's is not")
        check(has("D03#com.evil.trojan") && severity("D03#com.evil.trojan") == .high
              && has("D03#com.good.app") && severity("D03#com.good.app") == .medium, "D03: overlays, harsher when sideloaded")
        check(has("D05#sideloaded") && severity("D05#sideloaded") == .high, "D05: sideloaded apps, severity from the worst risk")
        check(!has("D06#verifier") && !c.findings.contains { $0.rule == "D08" } && !c.findings.contains { $0.rule == "D09" }
              && !has("D10#adb-wifi") && !c.findings.contains { $0.rule == "D21" },
              "D06/D08/D09/D10/D21 stay quiet on a stock, verified, patched phone")
        check(has("D07#com.evil.trojan") && has("D11#adb-usb") && has("D12#memory"), "D07 invisible app, D11 USB debugging, D12 memory pressure")
        check(has("D13#ads") && has("D13#analytics") && has("D13#oem") && !has("D13#google")
              && !c.findings.first { $0.id == "D13#oem" }!.fixes.contains { $0.cautionNote != nil },
              "D13: one finding per category; opt-in categories carry no automatic fixes")
        check(has("D14#com.hog.tracker") && has("D15#com.hog.tracker") && has("D16#com.hog.tracker")
              && !has("D14#com.good.app"), "D14–D16: background alarms, jobs and power, only for the offender")
        check(!c.findings.contains { $0.rule == "D17" } && !c.findings.contains { $0.rule == "D18" },
              "D17/D18 quiet with a healthy, cool battery")
        check(has("D19#storage") && has("D20#com.crashy.app") && !has("D20#com.hog.tracker"),
              "D19 nearly full, D20 repeat crashes (not a one-off)")
        check(has("D22#com.samsung.android.samsungpositioning") && severity("D22#com.samsung.android.samsungpositioning") == .high,
              "D22: a core app the user turned off")
        check(has("D23#com.samsung.android.app.tips") && !has("D24#vpn"), "D23 removed preload came back; D24 quiet without a VPN")
        check(c.findings.map { $0.id }.sorted() == Array(Set(c.findings.map { $0.id })).sorted()
              && c.findings == c.findings.sorted { $0.severity == $1.severity ? $0.id < $1.id : $0.severity > $1.severity },
              "findings: unique ids, most severe first")
        check(c.risks.first?.packageID == "com.evil.trojan" && c.risks.first?.level == .critical
              && !c.risks.contains { $0.packageID == "com.good.app" },
              "risk score: the trojan is critical, an ordinary app is not listed", "\(c.risks)")
        let trojanRisk = c.risks.first
        check(trojanRisk.map { $0.signals.count >= 4 } == true && trojanRisk.map { $0.score >= 70 } == true,
              "risk score: explains itself with several reasons", "\(String(describing: trojanRisk))")

        let recommended = Engine.plan(for: c, mode: .recommended)
        check(recommended.automatic.contains { $0.id == "trim-caches" } && recommended.automatic.allSatisfy { $0.cls == .safe },
              "Recommended: only safe fixes run automatically", "\(recommended.automatic.map { $0.id })")
        check(recommended.needsOK.contains { $0.id == "debloat:disable:com.samsung.android.app.spage" }
              && recommended.needsOK.contains { $0.id == "restrict-background:com.hog.tracker" }
              && recommended.needsOK.contains { $0.id == "revoke-overlay:com.good.app" },
              "Recommended: debloat and app changes wait for an OK", "\(recommended.needsOK.map { $0.id })")
        check(!c.allFixes.contains { $0.id == "restrict-background:com.good.app" },
              "memory pressure never restricts an app that is merely large")
        check(!recommended.automatic.contains { $0.cls == .irreversible } && !recommended.automatic.contains { $0.rule == Debloat.ruleID }
              && recommended.needsOK.contains { $0.cls == .irreversible },
              "Recommended: no irreversible change and no removal in the automatic group")
        let aggressive = Engine.plan(for: c, mode: .aggressive)
        check(aggressive.needsOK.allSatisfy { $0.cls == .irreversible }
              && aggressive.automatic.contains { $0.id == "debloat:uninstall:com.samsung.android.app.spage" }
              && aggressive.automatic.contains { $0.id == "restrict-background:com.hog.tracker" }
              && !aggressive.automatic.contains { $0.cautionNote != nil },
              "Aggressive: undoable changes batched and debloat removes for the user — cautious entries still excluded, irreversible still individual",
              "\(aggressive.automatic.map { $0.id })")
        let diagnose = Engine.plan(for: c, mode: .diagnoseOnly)
        check(diagnose.executable.isEmpty && !diagnose.skipped.isEmpty && !diagnose.manual.isEmpty,
              "Diagnose only: nothing executable, manual steps still explained")
        let careful = Engine.plan(for: c, mode: .careful)
        check(careful.automatic.isEmpty && careful.needsOK.contains { $0.id == "trim-caches" }, "Careful: even a cache trim asks first")
        let custom = Engine.plan(for: c, mode: .custom, selected: ["trim-caches"])
        check(custom.automatic.map { $0.id } == ["trim-caches"] && custom.skipped.count == c.allFixes.count - 1,
              "Custom: exactly the named fixes, everything else skipped")
        let cautiousPlan = Debloat.plan(checkup: c, categories: [.oem], action: .disable, includeCautious: false)
        let cautiousAll = Debloat.plan(checkup: c, categories: [.oem], action: .disable, includeCautious: true)
        check(cautiousPlan.map { $0.subject ?? "" } == ["com.sec.android.app.sbrowser"]
              && cautiousAll.count == 2,
              "Debloat: “think first” apps stay out unless asked", "\(cautiousAll.map { $0.id })")

        // Consent gate
        let noConsent = temp + "/no-consent"
        Paths.ensure(noConsent)
        let before = f.calls.count
        let refused = await Executor.apply(recommended.executable, serial: f.serial, adb: adb, dataDir: noConsent, consent: .analysis)
        check(refused.allSatisfy { !$0.ok && !$0.applied && $0.note == Executor.notConsentedNote },
              "Executor: refuses everything without modify consent")
        check(!f.calls.dropFirst(before).contains { mutating($0) }, "Executor: not one mutating command reached the phone")
        let auditNone = Audit(dataDir: noConsent).recent(limit: 500)
        check(auditNone.count == refused.count && auditNone.allSatisfy { $0.phase == "apply" && $0.command == nil && !$0.ok },
              "Executor: refusals are audited too")

        let work = temp + "/apply"
        Paths.ensure(work)
        let auto = await Executor.apply(recommended.automatic, serial: f.serial, adb: adb, dataDir: work, consent: .modify)
        check(auto.allSatisfy { $0.ok } && auto.contains { $0.verified == true },
              "Executor: the automatic group applies and verifies", auto.filter { !$0.ok }.map { $0.note }.joined(separator: " | "))
        check(f.issued(["pm", "trim-caches", "4G"]) && f.packages["com.samsung.android.samsungpositioning"]?.enabled == true,
              "Executor: cache trim ran; the core package is back on")
        check(f.packages["com.samsung.android.app.spage"]?.enabled == true && f.appops["com.hog.tracker"] == nil,
              "Executor: applying only the automatic group leaves app changes untouched")

        let o1 = await Executor.apply([restrict], serial: f.serial, adb: adb, dataDir: work, consent: .modify)
        check(o1.first?.verified == true && f.appops["com.hog.tracker"]?["RUN_ANY_IN_BACKGROUND"] == "ignore"
              && f.buckets["com.hog.tracker"] == "restricted",
              "restrict-background: applied and verified on the phone")
        let u1 = await Executor.undo(restrict, serial: f.serial, adb: adb, dataDir: work, consent: .modify)
        check(u1.ok && f.appops["com.hog.tracker"]?["RUN_ANY_IN_BACKGROUND"] == "allow" && f.buckets["com.hog.tracker"] == "active",
              "restrict-background: undone")

        let a11y = Recipes.disableAccessibility(component: "com.evil.trojan/.A11yService", packageID: "com.evil.trojan", label: "Trojan",
                                                current: ["com.evil.trojan/.A11yService", "com.sec.android.app.launcher/.A11yService"],
                                                enabled: true)
        let o2 = await Executor.apply([a11y], serial: f.serial, adb: adb, dataDir: work, consent: .modify)
        check(o2.first?.verified == true && f.settings["secure"]?["enabled_accessibility_services"] == "com.sec.android.app.launcher/.A11yService",
              "disable-accessibility: removes only the one service")
        let u2 = await Executor.undo(a11y, serial: f.serial, adb: adb, dataDir: work, consent: .modify)
        check(u2.ok && f.settings["secure"]?["enabled_accessibility_services"] == "com.evil.trojan/.A11yService:com.sec.android.app.launcher/.A11yService",
              "disable-accessibility: undone exactly")

        let spageEntry = BloatProfile.entry(for: "com.samsung.android.app.spage")!
        guard let spage = Debloat.resolve(Debloat.placeholder(for: "com.samsung.android.app.spage", entry: spageEntry), action: .disable, isSystem: true),
              let fbEntry = BloatProfile.entry(for: "com.facebook.services"),
              let fb = Debloat.resolve(Debloat.placeholder(for: "com.facebook.services", entry: fbEntry), action: .uninstall, isSystem: true) else {
            check(false, "debloat fixes resolve")
            return 1
        }
        let o3 = await Executor.apply([spage], serial: f.serial, adb: adb, dataDir: work, consent: .modify)
        let recs = DebloatStore(dataDir: work).records(forSerial: f.serial)
        check(o3.first?.verified == true && f.packages["com.samsung.android.app.spage"]?.enabled == false
              && recs.contains { $0.packageID == "com.samsung.android.app.spage" && $0.action == .disable && $0.canRestore }
              && recs.first { $0.packageID == "com.samsung.android.app.spage" }?.name == "Samsung Briefing",
              "debloat disable: applied, verified, and recorded with its undo")
        let u3 = await Executor.undo(record: recs.first { $0.packageID == "com.samsung.android.app.spage" }!, adb: adb, dataDir: work, consent: .modify)
        check(u3.ok && f.packages["com.samsung.android.app.spage"]?.enabled == true
              && !(DebloatStore(dataDir: work).records(forSerial: f.serial).contains { $0.packageID == "com.samsung.android.app.spage" }),
              "debloat undo: restored from history, history cleared")

        let o4 = await Executor.apply([fb], serial: f.serial, adb: adb, dataDir: work, consent: .modify)
        let recs2 = DebloatStore(dataDir: work).records(forSerial: f.serial)
        check(o4.first?.verified == true && f.packages["com.facebook.services"]?.installed == false
              && recs2.contains { $0.packageID == "com.facebook.services" && $0.action == .uninstall },
              "debloat uninstall-for-user: applied and verified")
        let u4 = await Executor.undo(record: recs2.first { $0.packageID == "com.facebook.services" }!, adb: adb, dataDir: work, consent: .modify)
        check(u4.ok && f.packages["com.facebook.services"]?.installed == true, "debloat uninstall-for-user: restored with install-existing")

        let o5 = await Executor.apply([trojan], serial: f.serial, adb: adb, dataDir: work, consent: .modify)
        check(o5.first?.verified == true && o5.first?.undoAvailable == false && f.packages["com.evil.trojan"] == nil,
              "irreversible: the trojan is uninstalled and verified gone")

        let allAudit = Audit(dataDir: work).recent(limit: 500)
        check(allAudit.contains { $0.phase == "undo" } && allAudit.contains { $0.command?.first == "pm" }
              && allAudit.allSatisfy { $0.ok || $0.command == nil },
              "audit log: every applied and undone change is on file", "\(allAudit.count) events")

        var managed = c
        managed.deviceOwner = "com.corp.mdm"
        let managedOut = await Engine.apply(plan: Engine.plan(for: managed, mode: .aggressive), serial: f.serial, adb: adb,
                                            dataDir: work, consent: .modify, deviceManaged: true,
                                            yes: Set(managed.allFixes.map { $0.id }))
        check(!managedOut.isEmpty && managedOut.allSatisfy { !$0.ok && $0.note.contains("managed by an organization") },
              "a phone managed by an organization is never changed")

        let fixed = IssueStore(dataDir: work, serial: f.serial)
        _ = fixed

        // MARK: D2. Triage — the "was I hacked?" flow

        section("Triage")

        let fTriage = makeSample()
        let rT = await Engine.triage(adb: Adb(transport: fTriage), device: list[0], symptom: .unknownApp,
                                    dataDir: temp + "/triage")
        let vT = rT.checkup.triage
        check(vT != nil && vT!.indicatorsFound && vT!.headline.contains("Signs of compromise")
              && !vT!.evidence.isEmpty && !vT!.caveat.isEmpty && vT!.symptom == .unknownApp,
              "triage on the compromised sample: the verdict says so, with evidence")
        check(vT!.recentChanges.first?.packageID == "com.evil.trojan"
              && vT!.recentChanges.first?.isSideloaded == true
              && vT!.recentChanges.first?.kind == "updated",
              "the overnight sideloaded trojan leads the recent-changes list")
        check(rT.checkup.findings.contains { $0.rule == "D26" && $0.severity == .high }
              && !rT.checkup.findings.contains { $0.rule == "D26" && $0.severity != .high },
              "D26: a recent sideload is the dropper pattern and reads high")
        check(rT.sessionDir != nil && rT.reportPath.map { FileManager.default.fileExists(atPath: $0) } == true,
              "triage saves the session and the report like a checkup does")
        let mdT = Report.markdown(rT.checkup, diff: rT.diff, plan: nil)
        check(mdT.contains("## Something's wrong — triage") && mdT.contains(vT!.headline),
              "report: the triage section answers the question alongside the findings")
        check(!fTriage.calls.contains { mutating($0) }, "triage is strictly read-only")

        // A clean phone gets the other honest answer — with the differential
        // steps a broken-looking display needs.
        var clean = Checkup(device: AndroidDevice(serial: "CLEAN", model: "SM-S928U1", state: .ready,
                                                  androidVersion: "17", securityPatch: "2026-12-05",
                                                  buildTags: "release-keys", verifiedBootState: "green",
                                                  bootloaderLocked: true, totalRAMKB: 12_000_000))
        clean.findings = [Finding(rule: "D24", severity: .info, subject: "vpn", title: "A VPN is active")]
        let vClean = Triage.verdict(clean, symptom: .displayBroken)
        check(!vClean.indicatorsFound && vClean.headline.contains("No signs of compromise")
              && vClean.evidence.contains { $0.contains("Verified boot green") }
              && vClean.recentChanges.isEmpty && vClean.nextSteps.count >= 2
              && vClean.nextSteps.contains { $0.contains("display hardware") },
              "triage on a clean phone: a no-compromise verdict, and display symptoms get the one-picture steps")
        var dirty = clean
        dirty.findings = [Finding(rule: "D02", severity: .critical, title: "X can see and control your screen")]
        let vDirty = Triage.verdict(dirty, symptom: .popups)
        check(vDirty.indicatorsFound && vDirty.nextSteps.contains { $0.contains("Fix issues") },
              "a compromised phone is pointed at the fixes Dr Robot has")

        // The attack-vector symptoms: urgent ones get containment first, and a
        // phone-installed-over-USB app is itself a compromise indicator.
        check(Triage.Symptom.suspiciousUSB.isUrgentAttackVector && Triage.Symptom.interceptedComms.isUrgentAttackVector
              && Triage.Symptom.actingOnOwn.isUrgentAttackVector && !Triage.Symptom.displayBroken.isUrgentAttackVector,
              "the new attack-vector symptoms are flagged urgent; the display one is not")
        check(Triage.emergencyFirstAid(for: .suspiciousUSB).contains { $0.contains("Unplug") }
              && Triage.emergencyFirstAid(for: .interceptedComms).count == 3
              && Triage.manualSafetySteps(for: .actingOnOwn).count == 3
              && !Triage.manualSafetySteps(for: .other).isEmpty,
              "containment and manual-safety steps exist for every symptom shape")
        var usbPlanted = clean
        usbPlanted.packages = [AndroidPackage(packageID: "com.evil.adbdrop", installer: "com.android.shell", system: false)]
        let vUSB = Triage.verdict(usbPlanted, symptom: .suspiciousUSB)
        check(vUSB.indicatorsFound && vUSB.evidence.contains { $0.contains("com.evil.adbdrop") },
              "an app installed over ADB is a compromise sign when the symptom is a suspicious USB")
        let vUSBclean = Triage.verdict(clean, symptom: .suspiciousUSB)
        check(!vUSBclean.indicatorsFound, "the same symptom without ADB-installed apps stays clean")

        // The differential: the shot is linked to its session, the answer lands
        // in the audit log, and a manifest line from before the linkage still
        // decodes unlinked.
        let fShot = makeSample()
        let shotDir = temp + "/triage-shots"
        Consent.grantScreenshots(dataDir: shotDir)
        let oShot = await Screenshots.take(serial: fShot.serial, model: "Test", folder: shotDir + "/pix",
                                           adb: Adb(transport: fShot), dataDir: shotDir, consent: true, sessionID: "sess1")
        check(oShot.ok && ShotStore(dataDir: shotDir).load().first?.sessionID == "sess1",
              "a triage shot is linked to its session in the manifest")
        let oldManifest = shotDir + "/screenshots/manifest.jsonl"
        if let h = FileHandle(forWritingAtPath: oldManifest) {
            h.seekToEndOfFile()
            h.write(Data("{\"bytes\":10,\"date\":\"2027-01-01T00:00:00Z\",\"model\":\"M\",\"path\":\"/tmp/x.png\",\"serial\":\"X\"}\n".utf8))
            h.closeFile()
        }
        check(ShotStore(dataDir: shotDir).load().first?.sessionID == nil,
              "a manifest line from before the linkage still decodes, unlinked")
        Triage.recordDifferential(serial: fShot.serial, dataDir: shotDir, sessionID: "sess1", answer: .fineInCapture)
        check(Audit(dataDir: shotDir).recent().contains { $0.phase == "triage" && $0.note.contains("display hardware") },
              "the user's picture-vs-glass comparison is recorded in the audit log")

        // MARK: E. Ledger, report, session

        section("Ledger, report, session")

        let store = IssueStore(dataDir: dir, serial: f.serial)
        check(store.count(state: .open) == c.findings.count && r.diff?.new.count == c.findings.count,
              "ledger: the first checkup opens every finding", "\(store.count(state: .open)) vs \(c.findings.count)")
        let fAgain = makeSample()
        // makeSample stamps the trojan relative to build time, and D26's
        // evidence quotes the phone's own stamp text — so two builds made in
        // different seconds produce different findings bytes. The round-trip
        // check below compares findings exactly, so pin this fixture's stamps
        // to what the first checkup actually collected. (The fake phone `f`
        // itself no longer has the trojan — the mutation tests uninstalled it.)
        fAgain.packages["com.evil.trojan"]?.firstInstall = c.package("com.evil.trojan")?.firstInstall
        fAgain.packages["com.evil.trojan"]?.lastUpdate = c.package("com.evil.trojan")?.lastUpdate
        let adbAgain = Adb(transport: fAgain)
        let r2 = await Engine.checkup(adb: adbAgain, device: list[0], full: true, dataDir: dir)
        check(r2.diff?.new.isEmpty == true && r2.diff?.persisting.count == c.findings.count
              && r2.diff?.alerts.isEmpty == true && store.count(state: .open) == c.findings.count,
              "ledger: an identical re-check adds nothing and raises no alert", "\(String(describing: r2.diff?.summary))")

        let md = Report.markdown(c, diff: r.diff, plan: recommended)
        check(md.contains("## Scorecard") && md.contains("## Findings") && md.contains("## Malware review")
              && md.contains("Fix plan — Recommended mode") && md.contains("## What was read") && md.contains(f.serial),
              "report: all sections, unredacted shows the serial")
        let red = Report.markdown(c, diff: nil, plan: nil, redact: true)
        check(!red.contains(f.serial) && red.contains(Redactor.mask(f.serial)), "report: redaction masks the serial everywhere")
        check(r.reportPath.map { FileManager.default.fileExists(atPath: $0) } == true, "report: written to disk")
        let loaded = SessionStore.latest(dataDir: dir, serial: f.serial)
        check(loaded?.findings == c.findings && loaded?.risks == c.risks && loaded?.sessionDir != nil
              && SessionStore.list(dataDir: dir, serial: f.serial).count == 2,
              "session: round-trips through JSON; latest.json points at the newest")

        let fOld = makeSample()
        fOld.props["ro.build.version.security_patch"] = "2025-01-01"
        let rOld = await Engine.checkup(adb: Adb(transport: fOld), device: list[0], full: false, dataDir: temp + "/old", save: false)
        check(rOld.checkup.findings.contains { $0.id == "D21#patch" && $0.severity == .high } && rOld.sessionDir == nil,
              "D21: an old security patch is flagged; save: false writes nothing")
        let fMissing = makeSample()
        fMissing.missingDumpsys = ["vpn_management"]
        let rMissing = await Engine.checkup(adb: Adb(transport: fMissing), device: list[0], full: true,
                                            dataDir: temp + "/missing", save: false)
        check(rMissing.checkup.missingSources == ["vpn"] && !rMissing.checkup.findings.isEmpty,
              "a missing source degrades to a warning, not a failure", "\(rMissing.checkup.missingSources)")
        let rUnauth = await Engine.checkup(adb: Adb(transport: f), device: AndroidDevice(serial: "X", state: .unauthorized),
                                           full: false, dataDir: temp + "/unauth")
        check(rUnauth.checkup.warnings.count == 1 && rUnauth.checkup.findings.isEmpty && rUnauth.diff == nil,
              "an unauthorized phone: explains itself, reads nothing, finds nothing")
        let rQuick = await Engine.checkup(adb: Adb(transport: makeSample()), device: list[0], full: false,
                                          dataDir: temp + "/quick", save: false)
        check(!rQuick.checkup.full && rQuick.checkup.sourceSizes["batterystats"] == nil
              && !rQuick.checkup.findings.contains { $0.rule == "D14" } && rQuick.checkup.sourceSizes["device_policy"] != nil,
              "quick checkup skips the heavy sources and their rules")

        // MARK: E. Files — on purpose-built samples only

        await fileChecks(temp: temp, check: check, section: section, skip: skip)

        // MARK: E2. Screenshots — against the fake phone

        await screenshotChecks(temp: temp, check: check, section: section)

        // MARK: E3. Wireless pairing — against the fake phone

        await wirelessChecks(temp: temp, check: check, section: section)

        // MARK: F. Real captures (optional, read in place)

        if let fx = fixturesDir {
            section("Real captures — \(fx)")
            func text(_ n: String) -> String? {
                FileManager.default.contents(atPath: fx + "/" + n).flatMap { String(data: $0, encoding: .utf8) }
            }
            if let t = text("dumpsys_device_policy.txt") {
                let p = ParseSecurity.devicePolicy(t)
                check(p.admins.count >= 1 && p.admins.contains { $0.packageID == "com.samsung.android.kgclient" }
                      && p.deviceOwner == nil && p.profileOwner == nil,
                      "REAL device_policy (One UI): admins parsed, no owner", "\(p.admins.map { $0.packageID })")
            } else { skip("REAL device_policy", "dumpsys_device_policy.txt not found") }
            if let t = text("dumpsys_batterystats.txt") {
                let p = ParseHardware.powerUsers(t)
                check(p.count >= 20 && (p.first?.mah ?? 0) >= 200 && p.allSatisfy { $0.packageID == nil },
                      "REAL batterystats (One UI): per-app power lines", "\(p.count) uids")
            } else { skip("REAL batterystats", "dumpsys_batterystats.txt not found") }
            if let t = text("dumpsys_alarm.txt") {
                let a = ParseHardware.alarms(t)
                check(a.count >= 10 && (a.first?.pending ?? 0) >= 10, "REAL alarm (One UI): pending alarms per uid", "\(a.count) uids")
            } else { skip("REAL alarm", "dumpsys_alarm.txt not found") }
            if let t = text("dumpsys_jobscheduler.txt") {
                let j = ParseHardware.jobs(t)
                check(j.count >= 10 && (j.first?.registered ?? 0) >= 3, "REAL jobscheduler (One UI): jobs per app", "\(j.count) uids")
            } else { skip("REAL jobscheduler", "dumpsys_jobscheduler.txt not found") }
            if let t = text("dumpsys_dropbox.txt") {
                let d = ParseSecurity.dropbox(t)
                check(d.total == 0, "REAL dropbox: 0 entries parsed as 0", "\(d.total)")
            }
            if let t = text("dumpsys_connectivity.txt") {
                check(ParseHardware.defaultNetwork(t) == "none" && ParseSecurity.vpn(nil, connectivity: t).package == nil,
                      "REAL connectivity: airplane mode, no VPN")
            }
            if let t = text("dumpsys_notification.txt") {
                let comps = ParseSecurity.components(t.components(separatedBy: "Allowed notification listeners:").dropFirst().first?
                    .components(separatedBy: "Approved uids").first ?? "")
                check(comps.count >= 1 && comps.allSatisfy { $0.contains("/") }, "REAL notification: allowed listeners", "\(comps.count)")
            } else { skip("REAL notification", "dumpsys_notification.txt not found") }
            if let t = text("logcat_crash.txt") {
                check(ParseSecurity.crashes(t).isEmpty, "REAL crash buffer: empty → no crashes")
            }
            if let t = text("dumpsys_power.txt") {
                check(t.contains("mWakefulness="), "REAL power: dump present")
            }
        } else {
            skip("Real captures", "pass --fixtures <dir with dumpsys_*.txt from a phone>")
        }

        print("\n\(pass) passed, \(fail) failed, \(skipped) skipped")
        return fail == 0 ? 0 : 1
    }

    // MARK: - the fake phone

    /// A Samsung-like phone with one of everything: a trojan, a background hog,
    /// a crashing app, preloads, and a core package a cleaner turned off.
    static func makeSample() -> FakeAdb {
        let f = FakeAdb()
        f.props = [
            "ro.product.model": "SM-S928U1", "ro.product.brand": "samsung", "ro.product.manufacturer": "samsung",
            "ro.build.version.release": "17", "ro.build.version.sdk": "37",
            "ro.build.version.security_patch": "2026-11-05", "ro.build.tags": "release-keys",
            "ro.boot.verifiedbootstate": "green", "ro.boot.flash.locked": "1", "ro.debuggable": "0",
        ]
        var uid = 1000
        let systemIDs = ["com.android.settings", "com.android.systemui", "com.android.phone", "com.google.android.gms",
                         "com.google.android.vending", "com.sec.android.app.launcher", "com.samsung.android.lool",
                         "com.samsung.android.kgclient", "com.samsung.android.app.spage", "com.samsung.android.app.tips",
                         "com.facebook.services", "com.facebook.appmanager", "com.samsung.android.app.watchmanager",
                         "com.sec.android.app.sbrowser", "com.samsung.android.samsungpositioning"]
        for id in systemIDs {
            f.packages[id] = FakeAdb.Pkg(path: "/system/priv-app/\(id)/\(id).apk", uid: uid, system: true, installer: nil)
            uid += 1
        }
        f.packages["com.samsung.android.samsungpositioning"]?.enabled = false

        var good = FakeAdb.Pkg(path: "/data/app/~~g==/com.good.app-g==/base.apk", uid: 10100)
        good.requested = ["android.permission.INTERNET", "android.permission.POST_NOTIFICATIONS"]
        f.packages["com.good.app"] = good

        var evil = FakeAdb.Pkg(path: "/data/app/~~e==/com.evil.trojan-e==/base.apk", uid: 10101, installer: nil)
        evil.launcher = false
        evil.targetSDK = 22
        evil.requested = ["android.permission.INTERNET", "android.permission.READ_SMS",
                          "android.permission.RECEIVE_BOOT_COMPLETED", "android.permission.RECORD_AUDIO"]
        evil.runtime = ["android.permission.READ_SMS": true]
        // The "worked yesterday" story: installed overnight, updated since —
        // relative to now, so D26 and the triage timeline fire any day the
        // tests run.
        evil.firstInstall = Paths.dumpsysStamp(Date().addingTimeInterval(-20 * 3600))
        evil.lastUpdate = Paths.dumpsysStamp(Date().addingTimeInterval(-2 * 3600))
        f.packages["com.evil.trojan"] = evil

        f.packages["com.hog.tracker"] = FakeAdb.Pkg(path: "/data/app/~~h==/com.hog.tracker-h==/base.apk", uid: 10102)
        f.packages["com.crashy.app"] = FakeAdb.Pkg(path: "/data/app/~~c==/com.crashy.app-c==/base.apk", uid: 10103)

        f.settings["secure"] = ["enabled_accessibility_services": "com.evil.trojan/.A11yService:com.sec.android.app.launcher/.A11yService",
                                "accessibility_enabled": "1"]
        f.settings["global"] = ["package_verifier_enable": "1", "adb_enabled": "1", "adb_wifi_enabled": "0", "airplane_mode_on": "0"]
        f.appops["com.evil.trojan"] = ["SYSTEM_ALERT_WINDOW": "allow"]
        f.appops["com.good.app"] = ["SYSTEM_ALERT_WINDOW": "allow"]

        var jobsText = "  Registered jobs:\n"
        for i in 1...10 { jobsText += "  JOB #u0a102/\(i): a1b2c3d com.hog.tracker/.SyncJobService\n" }
        jobsText += "  JOB #u0a100/5: 9f8e7d6 com.good.app/.BackupJob\n"

        f.canned = [
            "dumpsys device_policy": policyFixture,
            "cat /proc/meminfo": "MemTotal:       12000000 kB\nMemFree:         2000000 kB\nMemAvailable:    2000000 kB\nBuffers:          100000 kB\nCached:          2000000 kB\nSwapTotal:       8000000 kB\nSwapFree:        4000000 kB\n",
            "dumpsys meminfo": "** MEMINFO in pid 1497 [com.android.systemui] **\n Total RSS by process:\n    300,000K: com.hog.tracker (pid 5012)\n    250,000K: com.android.systemui (pid 1497)\n    120,000K: com.evil.trojan (pid 5011)\n    110,000K: com.good.app:sandboxed_process0 (pid 5020)\n\n Total RSS by OOM adjustment:\n",
            "df -k /data": "Filesystem     1K-blocks      Used Available Use% Mounted on\n/dev/block/dm-11 244190848 220600000  21853660  91% /data\n",
            "dumpsys battery": "Current Battery Service state:\n  AC powered: false\n  USB powered: true\n  Charge counter: 3865000\n  status: 4\n  health: 2\n  present: true\n  level: 77\n  scale: 100\n  voltage: 4342\n  temperature: 331\n  technology: Li-poly\n",
            "dumpsys thermalservice": "Thermal Status: 0 = NOMINAL\nThermal Status Timestamp: 123456789\nIsStatusOverride: false\n",
            "dumpsys dropbox": "Drop box contents: 4 entries\nMax entries: 1000\n\n2026-12-20 09:12:03 data_app_anr\n2026-12-19 22:40:11 system_app_crash\n2026-12-19 21:05:42 data_app_anr\n2026-12-19 08:11:00 data_app_anr\n",
            "logcat -b crash -d -v threadtime": "--------- beginning of crash\n12-20 22:50:01.123  5030  5030 E AndroidRuntime: FATAL EXCEPTION: main\n12-20 22:50:01.123  5030  5030 E AndroidRuntime: Process: com.crashy.app, PID: 5030\n12-20 22:55:10.004  5031  5031 E AndroidRuntime: FATAL EXCEPTION: main\n12-20 22:55:10.004  5031  5031 E AndroidRuntime: Process: com.crashy.app, PID: 5031\n12-20 22:59:41.515  5032  5032 E AndroidRuntime: FATAL EXCEPTION: main\n12-20 22:59:41.515  5032  5032 E AndroidRuntime: Process: com.crashy.app, PID: 5032\n12-20 23:01:02.000  5040  5040 F DEBUG   : pid: 5040, tid: 5040, name: com.hog.tracker  >>> com.hog.tracker <<<\n",
            "dumpsys batterystats": "Battery History [Format: 2]\n  Estimated power use (mAh):\n    Capacity: 5000, Rated: 4855, Typical: 5000, Computed drain: 3046, actual drain: 3046\n    Global\n    screen: 491 apps: 491\n  UID u0a102: 900 fg: 120 (2h) bg: 700 (6h) fgs: 80 (1h) cached: 2.0 (8h)\n      screen=100 cpu=800\n  UID u0a100: 40 fg: 38 (2h) bg: 1.0 (5m) cached: 1.0 (8h)\n      cpu=40\n  UID 1047: 225 bg: 225\n      cpu=220 cpu:bg=220\n\nAll partial wake locks:\n  Wake lock 1000realtime:\n",
            "dumpsys alarm": "Current Alarm Manager state:\n  Settings:\n    max_alarms_per_uid=500 \n  Pending alarms per uid: [1000:7, 1001:1, u0a102:120, u0a100:2]\n",
            "dumpsys jobscheduler": jobsText,
            "dumpsys connectivity": "NetworkProviders for:\nActive default network: 100\n",
            "dumpsys power": "  mWakefulness=Awake\n",
        ]
        return f
    }

    static let policyFixture = """
    Current Device Policy Manager state:
      Immutable state:
        mHasFeature=true

      Enabled Device Admins (User 0, provisioningState: 0):
        com.samsung.android.kgclient/.agent.KGDeviceAdminReceiver:
          uid=10104
          testOnlyAdmin=false
          policies:
            wipe-data
            reset-password
            force-lock
          passwordQuality=0x0
        com.evil.trojan/.AdminReceiver:
          uid=10101
          testOnlyAdmin=false
          policies:
            wipe-data
            force-lock
          passwordQuality=0x0

      Device state cache:
        Device provisioned: true
        Device Owner Type: -1
        Has PO:

    """
}
