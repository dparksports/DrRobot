import Foundation
import DrRobotCore

/// Command-line interface. Results go to stdout, progress to stderr. Exit codes:
/// 0 ok · 1 something failed · 2 usage · 3 no phone · 4 consent needed.
struct Cli {

    static let optionsWithValue: Set<String> = [
        "--serial", "--data-dir", "--mode", "--action", "--only", "--skip", "--yes",
        "--interval", "--package", "--out", "--fixtures", "--folder", "--quarantine", "--restore",
        "--symptom", "--code", "--addr", "--connect",
    ]
    static let knownFlags: Set<String> = [
        "--full", "--quick", "--apply", "--consent", "--redact", "--all", "--open",
        "--cautious", "--modify", "--revoke", "--files", "--revoke-files",
        "--screenshots", "--revoke-screenshots",
        "--no-defaults", "--no-mount", "--no-startup", "--with-shot", "--pair",
    ]

    static let usage = """
    Dr Robot \(AppVersion.current) — Android device doctor (over adb, no root), plus a file check for this Mac

    USAGE: DrRobot <command> [options]

    COMMANDS
      devices                 List connected phones
      checkup [--full|--quick]
                              Read the phone and write a report (changes nothing)
      triage [--symptom KIND]  "Was I hacked?" — the checkup, what changed recently, and a
                              plain-word verdict. Kinds: display (default), popups, battery,
                              unknown, watched, other. --with-shot ends with one picture of the
                              problem, and your own comparison of it: broken glass or broken software
      report [--diff]         Print the latest report; --out FILE to save a redacted copy
      fix [--mode M]          Show the fix plan for M; --apply to run it
      debloat [--only LIST]   Show preloaded apps to turn off or remove; --apply to run it
      debloat-undo            Restore apps Dr Robot turned off or removed; --apply to run it
      malware                 Risk review of user-installed apps
      issues [--open|--all]   The issue ledger for a phone
      watch [--interval S]    Re-check whenever a phone connects (Ctrl-C to stop)
      files [--folder DIR]    Check Downloads, Documents and Desktop for risky files (changes nothing)
      files --quarantine ID   Move a flagged file out of the way; --restore ID puts it back (nothing is deleted)
      quarantine              What is in quarantine, and how to put it back
      screenshot [--out DIR]  The phone's screen, saved as a picture in a folder on this Mac (one at a time, never in the background)
      wifi                    This Mac's Wi-Fi, and what phones the network is advertising
      wifi --pair CODE        Pair with the code the phone's pairing screen shows, then connect — no cable from here on.
                              --addr IP:PORT names the phone when the network shows several
      wifi --connect IP:PORT  Reconnect a phone paired earlier (adb lists its paired phones like this)
      consent --modify        Allow Dr Robot to change phones (remembered); --revoke to withdraw
      consent --files         Allow Dr Robot to check files on this Mac (remembered); --revoke-files to withdraw
      consent --screenshots   Allow Dr Robot to take screenshots of the phone (remembered); --revoke-screenshots to withdraw
      demo                    The whole flow on a simulated phone and a sample folder — see the output with no device
      selftest                Run the offline test suite
      help, --help            This text
      --version               Print the version

    FIX MODES (--mode, default recommended)
      diagnose                Only check and explain — nothing is changed
      careful                 Ask before every single change
      recommended             Safe cleanups run after one confirmation; app changes wait for your OK
      aggressive              Every undoable change in one go, including removing preloaded apps
      custom                  Run exactly the fixes named with --yes id[,id]

    COMMON OPTIONS
      --serial S              Pick a phone by serial (default: the first ready one)
      --full                  Include background-activity and network sources (slower)
      --apply                 Actually run the changes shown (otherwise a dry run)
      --consent               Give the permission this command asks for, once and remembered
      --yes a,b               Name the fixes that need an individual OK (also selects in custom mode)
      --only a,b / --skip a,b Restrict to / exclude fix ids (categories for debloat)
      --action disable|uninstall  Debloat action (default: disable; aggressive: uninstall)
      --cautious              Include the "think first" preloads in a debloat
      --folder DIR[,DIR]      Folders to check in addition to Downloads, Documents and Desktop
      --no-defaults           Check only the folders named with --folder
      --no-mount              Do not look inside disk images; --no-startup skips the startup-items check
      --redact                Mask the phone's serial in the report
      --data-dir DIR          Where Dr Robot keeps sessions, the ledger and logs
                              (default: ~/Library/Application Support/DrRobot)

    EXIT CODES  0 ok · 1 failed · 2 usage · 3 no phone · 4 consent needed

    Dr Robot only reads by default, never uploads anything, changes a phone only
    after you allow it, and moves a file only when you name that file. Use it on
    phones you own or have been asked to fix.
    """

    // MARK: entry

    func run(arguments: [String]) async -> Int32 {
        if arguments.isEmpty || arguments == ["help"] || arguments == ["--help"] {
            print(Cli.usage)
            return arguments.isEmpty ? 2 : 0
        }
        if arguments == ["--version"] || arguments == ["version"] {
            print("Dr Robot \(AppVersion.current)")
            return 0
        }
        // `DrRobot files --help` reads the same text as `DrRobot help`.
        if arguments.dropFirst().contains("--help") { print(Cli.usage); return 0 }
        let command = arguments[0]
        let a = Args(Array(arguments.dropFirst()), optionsWithValue: Cli.optionsWithValue)
        if !a.unknown.isEmpty {
            err("Unknown option(s): \(a.unknown.joined(separator: ", "))\n\nRun `DrRobot help` for usage.")
            return 2
        }
        switch command {
        case "devices": return await devices(a)
        case "checkup": return await checkup(a)
        case "triage": return await triage(a)
        case "report": return report(a)
        case "fix": return await fix(a)
        case "debloat": return await debloat(a)
        case "debloat-undo": return await debloatUndo(a)
        case "malware": return malware(a)
        case "issues": return issues(a)
        case "watch": return await watch(a)
        case "consent": return consent(a)
        case "files": return await files(a)
        case "quarantine": return quarantineList(a)
        case "screenshot": return await screenshot(a)
        case "wifi": return await wifi(a)
        case "demo": return await demo(a)
        case "selftest": return await SelfTest.run(fixturesDir: a.value("--fixtures"))
        default:
            err("Unknown command `\(command)`.\n\nRun `DrRobot help` for usage.")
            return 2
        }
    }

    // MARK: helpers

    func dataDir(_ a: Args) -> String { Paths.dataDir(override: a.value("--data-dir")) }

    func out(_ s: String) { print(s) }
    func err(_ s: String) {
        FileHandle.standardError.write(Data((s + "\n").utf8))
    }

    func mode(_ a: Args) -> FixMode {
        FixMode(rawValue: a.value("--mode") ?? "") ?? FixMode.defaultMode
    }

    /// The phone and the data dir a mutating command will work with.
    func latest(_ a: Args) -> (adb: Adb, checkup: Checkup, dataDir: String)? {
        let dir = dataDir(a)
        let adb = Adb()
        var c: Checkup? = nil
        if let s = a.value("--serial") { c = SessionStore.latest(dataDir: dir, serial: s) }
        if c == nil { c = SessionStore.latestAny(dataDir: dir) }
        guard let checkup = c else {
            err("No checkup on file yet — run `DrRobot checkup` first.")
            return nil
        }
        return (adb, checkup, dir)
    }

    func ensureModifyConsent(_ a: Args, dir: String) -> Bool {
        if Consent.level(dataDir: dir).allowsModifying { return true }
        if a.has("--consent") {
            Consent.grantModify(dataDir: dir)
            return true
        }
        out(Consent.modifyText)
        out("\nRe-run with --consent to allow changes (remembered for next time).")
        return false
    }

    func badge(_ s: Severity) -> String { "[\(s.label.uppercased())]" }

    // MARK: devices

    func devices(_ a: Args) async -> Int32 {
        let adb = Adb()
        guard adb.isAvailable else { err(Adb.installHint); return 1 }
        let (list, note) = await adb.listDevices()
        if list.isEmpty { err(note ?? "no phone connected"); return 3 }
        for d in list {
            print("\(d.serial)\t\(d.state.rawValue)\t\(d.model.isEmpty ? d.product : d.model)")
        }
        return 0
    }

    // MARK: checkup

    func checkup(_ a: Args) async -> Int32 {
        let dir = dataDir(a)
        if Consent.level(dataDir: dir) == .none {
            guard a.has("--consent") else {
                out(Consent.analysisText)
                out("\nRe-run with --consent to acknowledge this once.")
                return 4
            }
            Consent.grantAnalysis(dataDir: dir)
        }
        let adb = Adb()
        guard adb.isAvailable else { err(Adb.installHint); return 1 }
        let (device, note) = await Engine.pickDevice(adb, serial: a.value("--serial"))
        guard let device else { err(note ?? "no phone connected"); return 3 }
        let r = await Engine.checkup(adb: adb, device: device, full: a.has("--full"), dataDir: dir,
                                     progress: { self.err($0) }, redactReport: a.has("--redact"))
        return printCheckup(r)
    }

    func printCheckup(_ r: Engine.Result) -> Int32 {
        let c = r.checkup
        out("")
        out("Dr Robot \(c.version) — \(c.full ? "full" : "quick") checkup of \(c.device.displayName) · Android \(c.device.androidVersion)")
        out("Security patch \(c.device.securityPatch.isEmpty ? "unknown" : c.device.securityPatch) · verified boot \(c.device.verifiedBootState.isEmpty ? "unknown" : c.device.verifiedBootState)")
        if c.memory.totalKB > 0 {
            out(String(format: "Memory: %@ available of %@ · swap %@ used", fmtKB(c.memory.availableKB), fmtKB(c.memory.totalKB), fmtKB(c.memory.swapUsedKB)))
        }
        if let s = c.storage { out(String(format: "Storage: %@ free of %@ (%.0f%% used)", fmtBytes(s.freeBytes), fmtBytes(s.totalBytes), s.usedFraction * 100)) }
        if let b = c.battery {
            let level = b.level.map { "\($0)%" } ?? "?"
            var t = "Battery: \(level)"
            if !b.health.isEmpty { t += " · health \(b.health)" }
            if let temp = b.temperatureC { t += String(format: " · %.1f°C", temp) }
            out(t)
        }
        if !c.missingSources.isEmpty { out("Not readable on this phone: \(c.missingSources.joined(separator: ", "))") }
        out("")

        var counts: [Severity: Int] = [:]
        for f in c.findings { counts[f.severity, default: 0] += 1 }
        out("Findings: \(c.findings.count) — \(Severity.allCases.reversed().map { "\(counts[$0] ?? 0) \($0.badge.lowercased())" }.joined(separator: " · "))")
        if let diff = r.diff {
            let firstCheckup = diff.persisting.isEmpty && diff.resolved.isEmpty
                && diff.regressed.isEmpty && diff.reopened.isEmpty
            if firstCheckup {
                out("First checkup of this phone — everything below is new.")
            } else {
                out("Since last checkup: \(diff.summary)")
                for i in diff.alerts { out("  ⚠︎  \(badge(i.severity)) \(i.title)") }
            }
        }
        out("")
        for f in c.findings {
            out("\(badge(f.severity)) \(f.title)")
            for e in f.evidence.prefix(6) { out("      \(e)") }
            if !f.whatYouCanDo.isEmpty { out("      → \(f.whatYouCanDo)") }
        }
        let notable = Indicators.notable(c.risks)
        if !notable.isEmpty {
            out("")
            out("Malware review — apps worth a second look:")
            for risk in notable {
                out("  \(risk.level.rawValue.uppercased()) (\(risk.score)) \(risk.packageID)")
                for s in risk.signals.prefix(3) { out("      · \(s)") }
            }
        }
        let matches = BloatProfile.matches(in: c.packages)
        if !matches.isEmpty {
            out("")
            out("Preloaded apps you could turn off: \(matches.count) — see `DrRobot debloat`")
        }
        out("")
        let plan = Engine.plan(for: c, mode: FixMode.defaultMode)
        out("Fix plan (Recommended mode): \(plan.summary). Run `DrRobot fix` to review, `DrRobot fix --apply --consent` to run.")
        if let p = r.reportPath { out("Report: \(p)") }
        return 0
    }

    // MARK: report

    func report(_ a: Args) -> Int32 {
        guard let (_, c, _) = latest(a) else { return 1 }
        let plan = Engine.plan(for: c, mode: mode(a))
        let text = Report.markdown(c, diff: nil, plan: plan, redact: a.has("--redact"))
        if let file = a.value("--out") {
            let url = URL(fileURLWithPath: (file as NSString).expandingTildeInPath)
            guard FileManager.default.createFile(atPath: url.path, contents: Data(text.utf8)) else {
                err("could not write \(file)")
                return 1
            }
            out("Wrote \(url.path)")
        } else {
            out(text)
        }
        return 0
    }

    // MARK: fix

    func fix(_ a: Args) async -> Int32 {
        guard let (adb, c, dir) = latest(a) else { return 1 }
        let m = mode(a)
        var selected: Set<String>? = nil
        var only = a.list("--only")
        if m == .custom {
            selected = Set(a.list("--yes") + a.list("--only"))
            only = []
        }
        let plan = Engine.plan(for: c, mode: m, selected: selected, only: only, skip: a.list("--skip"))
        printPlan(plan)
        guard a.has("--apply") else {
            out("\nDry run — nothing was changed. Add --apply to run it.")
            return 0
        }
        guard ensureModifyConsent(a, dir: dir) else { return 4 }
        let yes = Set(a.list("--yes"))
        let outcomes = await Engine.apply(plan: plan, serial: c.device.serial, adb: adb, dataDir: dir,
                                          consent: Consent.level(dataDir: dir),
                                          deviceManaged: c.deviceOwner != nil, yes: yes,
                                          progress: { self.err($0) })
        printOutcomes(outcomes)
        let notRun = plan.needsOK.filter { f in !yes.contains(f.id) && !outcomes.contains { $0.fixID == f.id } }
        if !notRun.isEmpty {
            out("\nNot run — each needs to be named with --yes:")
            for f in notRun { out("  \(f.id)  \(f.title)") }
        }
        return outcomes.allSatisfy { $0.ok } ? 0 : 1
    }

    func printPlan(_ plan: FixPlan) {
        out("")
        out("Fix plan — \(plan.mode.title) mode")
        out(plan.mode.blurb)
        out("")
        out(plan.summary)
        for (title, fixes) in [("Runs automatically", plan.automatic), ("Needs your OK", plan.needsOK),
                               ("Do it yourself", plan.manual)] {
            guard !fixes.isEmpty else { continue }
            out("")
            out("\(title) (\(fixes.count)):")
            for f in fixes {
                out("  • \(f.title)")
                out("      \(f.detail)")
                if let caution = f.cautionNote { out("      Think first: \(caution)") }
                if f.cls == .irreversible { out("      ⚠︎ This cannot be undone.") }
                if f.cls == .manual {
                    for (i, step) in f.steps.enumerated() { out("      \(i + 1). \(step)") }
                }
                out("      id: \(f.id)")
            }
        }
        if !plan.skipped.isEmpty {
            out("")
            out("Not run in this mode (\(plan.skipped.count)): \(plan.skipped.map { $0.id }.joined(separator: ", "))")
        }
    }

    func printOutcomes(_ outcomes: [Executor.Outcome]) {
        out("")
        out("Results:")
        for o in outcomes {
            let mark = o.ok ? "✓" : "✗"
            var line = "  \(mark) \(o.title)"
            if let v = o.verified { line += v ? " — verified on the phone" : " — could not be confirmed" }
            if !o.ok { line += " — \(o.note)" }
            out(line)
        }
    }

    // MARK: debloat

    func debloat(_ a: Args) async -> Int32 {
        guard let (adb, c, dir) = latest(a) else { return 1 }
        let m = mode(a)
        let action = DebloatAction(rawValue: a.value("--action") ?? "") ?? Debloat.defaultAction(for: m)
        let categories = BloatProfile.defaults(from: a.value("--only"))
        let fixes = Debloat.plan(checkup: c, categories: categories, action: action, includeCautious: a.has("--cautious"))

        out("")
        out("Debloat — \(action == .disable ? "turn off" : "remove for this user") \(fixes.count) preloaded app\(fixes.count == 1 ? "" : "s")")
        out("Categories: \(categories.map { $0.title }.sorted().joined(separator: "; "))")
        if !a.has("--cautious") { out("(The “think first” apps are left out — add --cautious to include them.)") }
        out("")
        for f in fixes {
            var line = "  • \(f.title)"
            if f.cautionNote != nil { line += "  [think first]" }
            out(line)
            out("      \(f.detail)")
            out("      \(f.undo.isEmpty ? "Cannot be undone by Dr Robot." : "Undo: \(f.undo.first?.joined(separator: " ") ?? "")")")
        }
        if fixes.isEmpty { out("  (nothing matches on this phone)") }

        guard a.has("--apply") else {
            out("\nDry run — nothing was changed. Add --apply to run it.")
            return 0
        }
        guard ensureModifyConsent(a, dir: dir) else { return 4 }
        let outcomes = await Executor.apply(fixes, serial: c.device.serial, adb: adb, dataDir: dir,
                                            consent: Consent.level(dataDir: dir),
                                            progress: { self.err($0) })
        printOutcomes(outcomes)
        IssueStore(dataDir: dir, serial: c.device.serial).markFixed(fixIDs: outcomes.filter { $0.applied }.map { $0.fixID })
        return outcomes.allSatisfy { $0.ok } ? 0 : 1
    }

    func debloatUndo(_ a: Args) async -> Int32 {
        guard let (adb, c, dir) = latest(a) else { return 1 }
        let store = DebloatStore(dataDir: dir)
        var records = store.records(forSerial: c.device.serial)
        if let p = a.value("--package") { records = records.filter { $0.packageID == p } }
        out("")
        if records.isEmpty { out("Nothing to undo — Dr Robot has not turned off or removed any app on this phone."); return 0 }
        out("Dr Robot's changes on \(c.device.displayName):")
        for r in records {
            out("  • \(r.name) [\(r.packageID)] — \(r.action == .disable ? "turned off" : "removed") on \(fmtDate(r.date))\(r.canRestore ? "" : " — cannot be restored automatically")")
        }
        guard a.has("--apply") else {
            out("\nDry run — add --apply --package <id> (or --all) to undo.")
            return 0
        }
        guard ensureModifyConsent(a, dir: dir) else { return 4 }
        let chosen = a.has("--all") ? records : records.filter { $0.packageID == a.value("--package") }
        guard !chosen.isEmpty else { out("Name what to undo: --package <id> or --all."); return 2 }
        for rec in chosen {
            let o = await Executor.undo(record: rec, adb: adb, dataDir: dir, consent: Consent.level(dataDir: dir),
                                        progress: { self.err($0) })
            printOutcomes([o])
        }
        return 0
    }

    // MARK: malware

    func malware(_ a: Args) -> Int32 {
        guard let (_, c, _) = latest(a) else { return 1 }
        out("")
        out("Malware review — \(c.userPackages.count) user-installed apps checked")
        let notable = Indicators.notable(c.risks)
        if notable.isEmpty { out("No app holds a worrying combination of rights.") }
        for r in notable {
            out("")
            out("  \(r.level.rawValue.uppercased()) risk (\(r.score)) — \(r.packageID)")
            for s in r.signals { out("      · \(s)") }
        }
        out("")
        out("Dr Robot sees user-installed apps and their permissions. It cannot see inside the")
        out("system software — a firmware-level implant needs a rooted or reflashed phone to rule out.")
        return 0
    }

    // MARK: issues

    func issues(_ a: Args) -> Int32 {
        guard let (_, c, dir) = latest(a) else { return 1 }
        let store = IssueStore(dataDir: dir, serial: c.device.serial)
        let all = store.load()
        let shown = a.has("--all") ? all : all.filter { $0.state == .open }
        out("")
        out("Issues for \(c.device.displayName) — \(all.filter { $0.state == .open }.count) open of \(all.count) tracked")
        if shown.isEmpty { out("Nothing open. 🎉") }
        for i in shown {
            var line = "  [\(i.state.title)] \(badge(i.severity)) \(i.title)"
            if i.regressions > 0 { line += " (came back \(i.regressions)×)" }
            out(line)
            out("      first seen \(fmtDate(i.firstSeen)) · last seen \(fmtDate(i.lastSeen)) · seen \(i.timesSeen)×")
            for e in i.lastEvidence.prefix(3) { out("      · \(e)") }
        }
        return 0
    }

    // MARK: watch

    func watch(_ a: Args) async -> Int32 {
        let dir = dataDir(a)
        guard Consent.level(dataDir: dir).allowsReading else {
            err("Run `DrRobot checkup --consent` once first.")
            return 4
        }
        let adb = Adb()
        guard adb.isAvailable else { err(Adb.installHint); return 1 }
        let interval = Double(a.value("--interval") ?? "") ?? 900
        var lastRun: [String: Date] = [:]
        out("Watching for phones… (quick checkup on connect, then every \(Int(interval)) s; Ctrl-C to stop)")
        while true {
            let (list, _) = await adb.listDevices()
            for d in list where d.state == .ready {
                let due = lastRun[d.serial].map { Date().timeIntervalSince($0) >= interval } ?? true
                guard due else { continue }
                lastRun[d.serial] = Date()
                out("\n── \(Paths.iso(Date())) — \(d.displayName) ──")
                let r = await Engine.checkup(adb: adb, device: d, full: false, dataDir: dir, progress: { _ in },
                                             redactReport: a.has("--redact"))
                _ = printCheckup(r)
            }
            try? await Task.sleep(nanoseconds: UInt64(min(interval, 15) * 1_000_000_000))
        }
    }

    // MARK: demo

    /// The whole flow against the in-memory simulated phone: checkup, plan,
    /// debloat, malware, issues, then apply and undo — so the output can be
    /// seen and exercised with no device attached.
    func demo(_ a: Args) async -> Int32 {
        let fake = SelfTest.makeSample()
        let adb = Adb(transport: fake)
        let dir = NSTemporaryDirectory() + "drrobot-demo-" + UUID().uuidString
        // The sample folder sits next to the data folder, not in it: Dr Robot never looks inside its own.
        let sample = dir + "-sample-files"
        let shotFolder = dir + "-shots"
        defer {
            try? FileManager.default.removeItem(atPath: dir)
            try? FileManager.default.removeItem(atPath: sample)
            try? FileManager.default.removeItem(atPath: shotFolder)
        }
        var d = a
        d.values["--data-dir"] = dir
        func banner(_ t: String) { out("\n═══ " + t + " ═══") }

        out("DEMO — a simulated phone. Nothing here touches a real device.")
        let (list, _) = await adb.listDevices()
        guard let device = list.first else { return 1 }
        let r = await Engine.checkup(adb: adb, device: device, full: true, dataDir: dir)
        _ = printCheckup(r)

        banner("Fix plan (Recommended)")
        printPlan(Engine.plan(for: r.checkup, mode: .recommended))
        banner("Fix plan (Aggressive)")
        printPlan(Engine.plan(for: r.checkup, mode: .aggressive))
        banner("Debloat (dry run)")
        _ = await debloat(d)
        banner("Malware")
        _ = malware(d)
        banner("Issues")
        _ = issues(d)
        banner("Report (first 40 lines)")
        let report = Report.markdown(r.checkup, diff: r.diff, plan: Engine.plan(for: r.checkup, mode: .recommended))
        out(report.components(separatedBy: "\n").prefix(40).joined(separator: "\n"))
        out("    …")

        // The mutation flow — on the simulated phone only.
        banner("Applying the Recommended plan on the simulated phone")
        Consent.grantModify(dataDir: dir)
        let yes: Set<String> = ["restrict-background:com.hog.tracker", "debloat:disable:com.samsung.android.app.spage"]
        let outcomes = await Engine.apply(plan: Engine.plan(for: r.checkup, mode: .recommended),
                                          serial: device.serial, adb: adb, dataDir: dir,
                                          consent: Consent.level(dataDir: dir), deviceManaged: false, yes: yes,
                                          progress: { self.err($0) })
        printOutcomes(outcomes)
        _ = await Engine.checkup(adb: adb, device: device, full: true, dataDir: dir)
        banner("Issues after")
        _ = issues(d)

        banner("Undoing the background restriction")
        let undo = await Executor.undo(Recipes.restrictBackground("com.hog.tracker", label: "Hog Tracker"),
                                       serial: device.serial, adb: adb, dataDir: dir,
                                       consent: Consent.level(dataDir: dir))
        printOutcomes([undo])

        banner("Files — a sample folder made for this demo (nothing of yours is read)")
        _ = try? SampleFiles.make(in: sample)
        Consent.grantFiles(dataDir: dir)
        let fr = await FileScan.run(folders: [sample], startupItems: false, dataDir: dir)
        printFileScan(fr)
        banner("Quarantine one flagged sample, then put it back")
        if let v = fr.flagged.first(where: { $0.name == "Invoice_2026.pdf.exe" }) {
            let q = Quarantine.move(id: v.id, dataDir: dir)
            out("\(q.ok ? "✓" : "✗") \(q.title) — \(q.note)")
            _ = quarantineList(d)
            let b = Quarantine.restore(id: v.id, dataDir: dir)
            out("\(b.ok ? "✓" : "✗") \(b.title) — \(b.note)")
        }
        out("")

        banner("Screenshot — one capture from the simulated phone (the permission is its own)")
        Consent.grantScreenshots(dataDir: dir)
        let shot = await Screenshots.take(serial: device.serial, model: device.displayName,
                                          folder: shotFolder, adb: adb, dataDir: dir,
                                          consent: Consent.allowsScreenshots(dataDir: dir))
        if shot.ok {
            var line = "✓ Saved — \(FileDisplay.homeTilde(shot.path!)) (\(fmtBytes(shot.bytes))"
            if let w = shot.width, let h = shot.height { line += " · \(w)×\(h)" }
            out(line + ")")
            out("  The audit log has the capture on record; the manifest has one line for it.")
        } else {
            out("✗ \(shot.note)")
        }
        out("  There is no interval or watch mode for this: one command, one shot,")
        out("  so a screen is never captured without someone asking for that shot.")
        out("")

        banner("Wireless — pairing with the simulated phone (no cable from here on)")
        Consent.grantAnalysis(dataDir: dir)
        fake.mdnsOutput = "\tadb-2027-drrobot-a1b2c3d4._adb-tls-pairing._tcp.\t192.168.1.42:37123\n\tadb-2027-drrobot-e5f6a7b8._adb-tls-connect._tcp.\t192.168.1.42:41559\n"
        fake.expectedPairingCode = "483209"
        let w = await Wireless.pair(adb: adb, code: "483209", addr: nil, dataDir: dir)
        out("\(w.ok ? "✓" : "✗") \(w.note)")
        if let serial = w.serial {
            out("  The phone is now listed as \(serial) — every command works over the network,")
            out("  and both commands are in the audit log.")
        }
        out("  The honest note, as always: wireless debugging left on is what finding")
        out("  D10 watches for — Settings → Developer options → Wireless debugging → off.")
        out("")

        banner("Something's wrong — triage on the simulated phone")
        let v = Triage.verdict(r.checkup, symptom: .displayBroken)
        out("  Asked about: \(v.symptom.displayName)")
        out("  \(v.headline)")
        for e in v.evidence.prefix(4) { out("  · \(e)") }
        out("  …")
        if let first = v.recentChanges.first {
            out("  · Recent change: \(first.label) — \(first.kind) \(first.whenText), "
                + (first.isSideloaded ? "outside the Play Store" : "from a store"))
        }
        out("  The saved report carries this verdict with the evidence and next steps;")
        out("  for a screen that looks broken, the last step is the one-picture test:")
        out("  saved picture fine but the glass broken — display hardware, a repair,")
        out("  not an attack. And the honest limit is printed with every verdict:")
        out("  \(v.caveat)")
        out("")

        banner("What Dr Robot changed on the simulated phone (restore list)")
        let records = DebloatStore(dataDir: dir).records(forSerial: device.serial)
        if records.isEmpty { out("  (nothing)") }
        for rec in records {
            let verb = rec.action == .disable ? "turned off" : "removed"
            out("  • \(rec.name) [\(rec.packageID)] — \(verb)")
        }
        out("\nDEMO complete. The temporary data it used has been removed.")
        return 0
    }

    // MARK: files

    /// The file check. Read-only; the permission for it is its own, and is checked in the engine.
    func files(_ a: Args) async -> Int32 {
        let dir = dataDir(a)
        // An action is never a scan. These options carry a value, so they are read, not looked up as flags.
        if a.value("--quarantine") != nil || a.value("--restore") != nil { return fileActions(a, dir: dir) }

        var folders = FileScan.defaultFolders()
        if a.has("--no-defaults") { folders = [] }
        folders += a.list("--folder").map { FileDisplay.expandTilde($0) }
        for f in folders where !FileManager.default.fileExists(atPath: f) {
            err("Folder not found: \(f)")
            return 2
        }
        guard !folders.isEmpty else {
            err("No folders to check. Add --folder DIR or drop --no-defaults.")
            return 2
        }
        if !Consent.allowsReadingFiles(dataDir: dir) {
            guard a.has("--consent") else {
                out(Consent.filesText)
                out("")
                out("To allow it: DrRobot consent --files    (or add --consent to this command)")
                return 4
            }
            Consent.grantFiles(dataDir: dir)
        }
        let r = await FileScan.run(folders: folders, startupItems: !a.has("--no-startup"),
                                   mountImages: !a.has("--no-mount"), dataDir: dir, progress: err)
        printFileScan(r)
        return 0
    }

    func printFileScan(_ r: FileScanResult) {
        let startup = r.startupChecked == 0 ? "startup items not checked" : "\(r.startupItems.count) of \(r.startupChecked) startup items flagged"
        out("Files: \(r.scanned) checked (\(sizeText(r.bytes))) · \(r.flagged.count) need a look · "
            + "\(startup) · \(r.unchecked.count) could not be checked · \(Int(r.durationSeconds)) s")
        out("Folders: " + r.folders.map { FileDisplay.homeTilde($0) }.joined(separator: ", "))
        if r.skippedTrees > 0 { out("Not entered: \(r.skippedTrees) folders of tool-managed libraries (such as node_modules or venv) — they hold generated code, not saved files.") }
        if r.cancelled { out("Stopped early — the rest was not checked.") }
        out("")
        if r.flagged.isEmpty && r.startupItems.isEmpty {
            out("Nothing suspicious was found by these checks. That is not a guarantee — Dr Robot is not an antivirus.")
            out("")
        }
        if !r.flagged.isEmpty {
            out("NEEDS A LOOK (\(r.flagged.count))")
            for v in r.flagged {
                out("  \(badge(v.severity))  \(v.name)")
                out("        \(v.displayPath)")
                out("        Says it is \(v.claimed) · really \(v.actual)")
                if let src = v.source { out("        \(src.prefix(1).uppercased() + src.dropFirst())") }
                for sig in v.signals { out("        • \(sig.title). \(sig.detail)") }
                if v.canQuarantine {
                    out("        Move it out of the way: DrRobot files --quarantine \(v.id)   (can be restored)")
                } else {
                    out("        Dr Robot will not move this one — it belongs to the system.")
                }
                out("")
            }
        }
        if !r.startupItems.isEmpty {
            out("STARTS AUTOMATICALLY (\(r.startupItems.count) flagged of \(r.startupChecked) checked)")
            for item in r.startupItems {
                out("  \(badge(item.severity))  \(item.label)")
                out("        \(item.displayPath)")
                if !item.command.isEmpty { out("        Runs: \(item.command)") }
                for sig in item.signals { out("        • \(sig.title). \(sig.detail)") }
                if item.canQuarantine {
                    out("        Move it out of the way: DrRobot files --quarantine \(item.id)   (can be restored)")
                } else {
                    out("        It belongs to the system — removing it needs an administrator. It keeps running until you log out.")
                }
                out("")
            }
        }
        if !r.unchecked.isEmpty {
            out("COULD NOT BE CHECKED (\(r.unchecked.count))")
            for u in r.unchecked.prefix(30) { out("  • \(u)") }
            if r.unchecked.count > 30 { out("  … and \(r.unchecked.count - 30) more — see the report") }
            out("")
        }
        if !r.warnings.isEmpty {
            out("NOTES")
            for w in r.warnings { out("  • \(w)") }
            out("")
        }
        if let d = r.diff {
            let first = !d.new.isEmpty && d.persisting.isEmpty && d.resolved.isEmpty
                && d.regressed.isEmpty && d.reopened.isEmpty
            let nothing = d.new.isEmpty && d.persisting.isEmpty && d.resolved.isEmpty && d.regressed.isEmpty && d.reopened.isEmpty
            out(first ? "First file check of this Mac — everything above is new."
                : nothing ? "Nothing new since the last file check."
                : "Since the last file check: \(d.summary)")
        }
        out("Nothing was changed. A file is moved only when you name it: DrRobot files --quarantine <id>.")
        if let p = r.reportPath { out("Report: \(FileDisplay.homeTilde(p))") }
    }

    /// Sizes people read: bytes for tiny files, otherwise the engine's units.
    func sizeText(_ bytes: Int64) -> String { FileDisplay.size(bytes) }

    func fileActions(_ a: Args, dir: String) -> Int32 {
        var failed: Int32 = 0
        for id in a.list("--quarantine") {
            let o = Quarantine.move(id: id, dataDir: dir)
            out("\(o.ok ? "✓" : "✗") \(o.title) — \(o.note)")
            if !o.ok { failed = 1 }
        }
        for id in a.list("--restore") {
            let o = Quarantine.restore(id: id, dataDir: dir)
            out("\(o.ok ? "✓" : "✗") \(o.title) — \(o.note)")
            if !o.ok { failed = 1 }
        }
        return failed
    }

    func quarantineList(_ a: Args) -> Int32 {
        let records = Quarantine.records(dataDir: dataDir(a))
        if records.isEmpty {
            out("Quarantine is empty. Files moved here with `DrRobot files --quarantine` are listed here until they are put back.")
            return 0
        }
        out("IN QUARANTINE (\(records.count)) — nothing here is deleted")
        out("")
        for r in records {
            out("  \(r.name)")
            out("        was at \(FileDisplay.homeTilde(r.originalPath)) · moved \(fmtDate(r.date)) · \(sizeText(r.size))")
            out("        why: \(r.reason)")
            out("        put it back: DrRobot files --restore \(r.id)")
            out("")
        }
        return 0
    }

    // MARK: screenshot

    /// One screenshot of the phone's screen, saved on this Mac. Read-only on
    /// the phone; its permission is separate from reading, and is checked in
    /// the engine. One command, one shot — there is deliberately no watch or
    /// interval mode: a background capture of someone's screen is not a thing
    /// Dr Robot does.
    func screenshot(_ a: Args) async -> Int32 {
        let dir = dataDir(a)
        var folder = Screenshots.defaultFolder()
        if let f = a.value("--out") {
            folder = FileDisplay.expandTilde(f)
        }
        if !Consent.allowsScreenshots(dataDir: dir) {
            guard a.has("--consent") else {
                out(Consent.screenshotsText)
                out("")
                out("To allow it: DrRobot consent --screenshots    (or add --consent to this command)")
                return 4
            }
            Consent.grantScreenshots(dataDir: dir)
        }
        let adb = Adb()
        guard adb.isAvailable else { err(Adb.installHint); return 1 }
        let (device, note) = await Engine.pickDevice(adb, serial: a.value("--serial"))
        guard let device else { err(note ?? "no phone connected"); return 3 }
        guard device.state == .ready else {
            err("The phone is \(device.state.rawValue) — accept the USB-debugging prompt on it, then try again.")
            return 3
        }
        err("Capturing the screen of \(device.displayName)…")
        let model = device.model.isEmpty ? device.product : device.displayName
        let o = await Screenshots.take(serial: device.serial, model: model, folder: folder,
                                       adb: adb, dataDir: dir,
                                       consent: Consent.allowsScreenshots(dataDir: dir))
        if o.ok {
            var line = "✓ Screenshot saved — \(FileDisplay.homeTilde(o.path!)) (\(fmtBytes(o.bytes))"
            if let w = o.width, let h = o.height { line += " · \(w)×\(h)" }
            out(line + ")")
            return 0
        }
        err(o.note)
        return 1
    }

    // MARK: triage

    /// "Was I hacked?" — one command: the checkup's evidence, the recent-changes
    /// timeline, and a plain-word verdict. Read-only, like every checkup. With
    /// --with-shot it ends with the differential: one picture while the phone
    /// shows the problem, then the user's own comparison of saved picture
    /// against glass — software against hardware — recorded in the audit log.
    func triage(_ a: Args) async -> Int32 {
        let dir = dataDir(a)
        if Consent.level(dataDir: dir) == .none {
            guard a.has("--consent") else {
                out(Consent.analysisText)
                out("\nRe-run with --consent to acknowledge this once.")
                return 4
            }
            Consent.grantAnalysis(dataDir: dir)
        }
        guard let symptom = Triage.Symptom.matching(a.value("--symptom")) else {
            err("Unknown symptom. Use one of: "
                + Triage.Symptom.allCases.map { $0.flag }.joined(separator: ", ") + ".")
            return 2
        }
        let adb = Adb()
        guard adb.isAvailable else { err(Adb.installHint); return 1 }
        let (device, note) = await Engine.pickDevice(adb, serial: a.value("--serial"))
        guard let device else { err(note ?? "no phone connected"); return 3 }

        let r = await Engine.triage(adb: adb, device: device, symptom: symptom, dataDir: dir,
                                    progress: { self.err($0) }, redactReport: a.has("--redact"))
        guard device.state == .ready else {
            err("The phone is \(device.state.rawValue) — accept the USB-debugging prompt on it, then try again.")
            return 3
        }
        guard let v = r.checkup.triage else { err("The checkup did not finish — nothing was concluded."); return 1 }

        out("")
        out("Dr Robot triage — \(device.displayName)")
        out("Asked about: \(symptom.displayName)")
        out("")
        out(v.headline)
        for e in v.evidence { out("  · \(e)") }
        if !v.recentChanges.isEmpty {
            out("")
            out("What changed in the last 3 days:")
            for ch in v.recentChanges {
                out("  · \(ch.label) [\(ch.packageID)] — \(ch.kind) \(ch.whenText), "
                    + (ch.isSideloaded ? "outside the Play Store" : "Play Store or Galaxy Store"))
            }
        }
        out("")
        out("Next steps:")
        for s in v.nextSteps { out("  \(s)") }
        out("")
        out(v.caveat)
        if let report = r.reportPath {
            out("")
            out("Report saved — \(FileDisplay.homeTilde(report))")
        }

        // The differential: only with --with-shot, and only when the user can
        // actually answer the prompts — piped input degrades to a hint instead
        // of a half-run.
        guard a.has("--with-shot") else { return 0 }
        guard Consent.allowsScreenshots(dataDir: dir) else {
            out("")
            out(Consent.screenshotsText)
            out("\nTo allow it: DrRobot consent --screenshots — then run this command again.")
            return 4
        }
        out("")
        out("Make the phone show the problem now — then press Return to take the picture.")
        guard readLine() != nil else {
            out("No interactive input here — run `DrRobot screenshot` on the side, open the picture, and compare by hand.")
            return 0
        }
        let model = device.model.isEmpty ? device.product : device.displayName
        let sessionID = r.sessionDir.map { ($0 as NSString).lastPathComponent }
        let o = await Screenshots.take(serial: device.serial, model: model,
                                       folder: a.value("--out").map(FileDisplay.expandTilde) ?? Screenshots.defaultFolder(),
                                       adb: adb, dataDir: dir,
                                       consent: Consent.allowsScreenshots(dataDir: dir), sessionID: sessionID)
        guard o.ok, let path = o.path else { err(o.note); return 1 }
        out("Saved the picture — \(FileDisplay.homeTilde(path))")
        out("")
        out("Open it, hold it next to the phone, and answer one question:")
        out("  broken — the picture shows the problem too")
        out("  fine   — the picture looks OK while the phone does not")
        out("  black  — the picture came out black")
        out("(Type your answer and press Return; empty skips.)")
        let typed = readLine()?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        let picked: Triage.DifferentialAnswer?
        switch typed {
        case "broken", "b": picked = .brokenInCapture
        case "fine", "f", "ok", "clean": picked = .fineInCapture
        case "black", "k", "empty": picked = .blackCapture
        default: picked = nil
        }
        if let picked {
            Triage.recordDifferential(serial: device.serial, dataDir: dir, sessionID: sessionID, answer: picked)
            out("")
            out(picked.interpretation)
        }
        return 0
    }

    // MARK: wifi

    /// The Wi-Fi connection: what the network offers, pairing with the code the
    /// phone's own screen shows, and reconnecting a phone paired earlier. Status
    /// reads nothing about any phone; pairing and connecting lead to reading, so
    /// they sit behind the same analysis permission as everything else.
    func wifi(_ a: Args) async -> Int32 {
        let dir = dataDir(a)
        let wantsPair = a.has("--pair")
        let connectAddr = a.value("--connect")
        if wantsPair || connectAddr != nil {
            if Consent.level(dataDir: dir) == .none {
                guard a.has("--consent") else {
                    out(Consent.analysisText)
                    out("\nRe-run with --consent to acknowledge this once.")
                    return 4
                }
                Consent.grantAnalysis(dataDir: dir)
            }
            // Argument shapes are checked here so a typo never reaches the phone.
            if wantsPair {
                let code = a.value("--code") ?? ""
                guard code.count == 6, code.allSatisfy({ $0.isNumber }) else {
                    err("The pairing code is the six digits the phone shows under Wireless debugging → Pair device.")
                    return 2
                }
            }
            if let bad = [connectAddr, a.value("--addr")].compactMap({ $0 }).first(where: { Wireless.validAddr($0) == nil }) {
                err("That address does not look like host:port — the phone's pairing screen shows it as, for example, 192.168.1.42:37123 (got: \(bad.prefix(80))).")
                return 2
            }
        }
        let adb = Adb()
        guard adb.isAvailable else { err(Adb.installHint); return 1 }

        if wantsPair {
            let o = await Wireless.pair(adb: adb, code: a.value("--code") ?? "",
                                        addr: a.value("--addr"), dataDir: dir)
            guard o.ok else { err(o.note); return 3 }
            out("✓ \(o.note)")
            if let serial = o.serial { out("  The phone is now listed as \(serial) — every command works on it, cable or no cable.") }
            out("")
            out("One honest note: wireless debugging left on is what finding D10 watches for.")
            out("When you are done: Settings → Developer options → Wireless debugging → off.")
            return 0
        }
        if let addr = connectAddr {
            let o = await Wireless.connect(adb: adb, addr: addr, dataDir: dir)
            guard o.ok else { err(o.note); return 3 }
            out("✓ \(o.note)")
            return 0
        }

        // Status: the Mac's side, the phones already reached, and what the
        // network is advertising right now.
        let (devices, _) = await adb.listDevices()
        let wireless = devices.filter { $0.serial.contains(":") }
        out("This Mac's Wi-Fi: \(await MacWifi.currentNetworkName() ?? "unknown (Ethernet, or macOS would not say)")")
        if wireless.isEmpty {
            out("No phone connected over Wi-Fi yet.")
        } else {
            out("Connected over Wi-Fi:")
            for d in wireless { out("  \(d.serial)\t\(d.state.rawValue)\t\(d.displayName)") }
        }
        let d = await Wireless.discover(adb: adb)
        guard d.mdnsWorking else {
            out("Network discovery: \(d.note ?? "unavailable")")
            return 0
        }
        if d.pairing.isEmpty && d.connectable.isEmpty {
            out("The network shows no phones right now. On the phone: Settings → Developer options → Wireless debugging → Pair device with pairing code — and check it is on the same Wi-Fi as this Mac (guest networks and hotspots usually block this).")
        } else {
            if !d.pairing.isEmpty {
                out("Waiting to be paired (open a pairing screen on the phone to see this):")
                for s in d.pairing { out("  \(s.addr)  \(s.name)") }
                out("  → pair with the code the phone shows: DrRobot wifi --pair CODE")
            }
            if !d.connectable.isEmpty {
                out("Already paired, ready to connect:")
                for s in d.connectable { out("  \(s.addr)  \(s.name)") }
                out("  → DrRobot wifi --connect \(d.connectable[0].addr)")
            }
        }
        return 0
    }

    // MARK: consent

    func consent(_ a: Args) -> Int32 {
        let dir = dataDir(a)
        if a.has("--revoke") {
            Consent.revokeModify(dataDir: dir)
            out("Dr Robot may no longer change phones. Reading is still allowed.")
            return 0
        }
        if a.has("--revoke-files") {
            Consent.revokeFiles(dataDir: dir)
            out("Dr Robot may no longer check files on this Mac. Nothing else changes.")
            return 0
        }
        if a.has("--revoke-screenshots") {
            Consent.revokeScreenshots(dataDir: dir)
            out("Dr Robot may no longer take screenshots of phones. Nothing else changes.")
            return 0
        }
        if a.has("--screenshots") {
            out(Consent.screenshotsText)
            Consent.grantScreenshots(dataDir: dir)
            out("\nSaved. Dr Robot may now take a screenshot when you ask for one — one at a time, never in the background.")
            return 0
        }
        if a.has("--files") {
            out(Consent.filesText)
            Consent.grantFiles(dataDir: dir)
            out("\nSaved. Dr Robot may now check files on this Mac — it still asks before moving any.")
            return 0
        }
        if a.has("--modify") {
            out(Consent.analysisText)
            out("")
            out(Consent.modifyText)
            Consent.grantModify(dataDir: dir)
            out("\nSaved. Dr Robot may now change phones — after asking each time.")
            return 0
        }
        out("Current permission for phones: \(Consent.level(dataDir: dir).rawValue)")
        out("Current permission for files on this Mac: \(Consent.allowsReadingFiles(dataDir: dir) ? "granted" : "not given")")
        out("Current permission for screenshots: \(Consent.allowsScreenshots(dataDir: dir) ? "granted" : "not given")")
        out("Use `DrRobot consent --modify` to allow changes, `DrRobot consent --revoke` to withdraw,")
        out("`DrRobot consent --files` to allow the file check, `DrRobot consent --revoke-files` to withdraw it,")
        out("`DrRobot consent --screenshots` to allow screenshots, `DrRobot consent --revoke-screenshots` to withdraw them.")
        return 0
    }
}

/// Argument list → flags, valued options and positionals. A valued option must
/// be followed by a non-flag token, or it is reported as unknown.
struct Args {
    var values: [String: String] = [:]
    var flags: Set<String> = []
    var positional: [String] = []
    var unknown: [String] = []

    init(_ raw: [String], optionsWithValue: Set<String>) {
        var i = 0
        while i < raw.count {
            let t = raw[i]
            if t.hasPrefix("--") {
                if optionsWithValue.contains(t) {
                    if i + 1 < raw.count, !raw[i + 1].hasPrefix("--") {
                        values[t] = raw[i + 1]
                        i += 1
                    } else {
                        unknown.append(t + " (missing value)")
                    }
                } else if Cli.knownFlags.contains(t) {
                    flags.insert(t)
                } else {
                    unknown.append(t)
                }
            } else {
                positional.append(t)
            }
            i += 1
        }
    }

    func value(_ name: String) -> String? { values[name] }
    func has(_ name: String) -> Bool { flags.contains(name) }

    /// A comma-separated valued option as a list.
    func list(_ name: String) -> [String] {
        (values[name] ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}
