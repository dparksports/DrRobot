import Foundation
import DrRobotCore

/// Command-line interface. Results go to stdout, progress to stderr. Exit codes:
/// 0 ok · 1 something failed · 2 usage · 3 no phone · 4 consent needed.
struct Cli {

    static let optionsWithValue: Set<String> = [
        "--serial", "--data-dir", "--mode", "--action", "--only", "--skip", "--yes",
        "--interval", "--package", "--out", "--fixtures",
    ]
    static let knownFlags: Set<String> = [
        "--full", "--quick", "--apply", "--consent", "--redact", "--all", "--open",
        "--cautious", "--modify", "--revoke",
    ]

    static let usage = """
    Dr Robot \(AppVersion.current) — Android device doctor (over adb, no root)

    USAGE: DrRobot <command> [options]

    COMMANDS
      devices                 List connected phones
      checkup [--full|--quick]
                              Read the phone and write a report (changes nothing)
      report [--diff]         Print the latest report; --out FILE to save a redacted copy
      fix [--mode M]          Show the fix plan for M; --apply to run it
      debloat [--only LIST]   Show preloaded apps to turn off or remove; --apply to run it
      debloat-undo            Restore apps Dr Robot turned off or removed; --apply to run it
      malware                 Risk review of user-installed apps
      issues [--open|--all]   The issue ledger for a phone
      watch [--interval S]    Re-check whenever a phone connects (Ctrl-C to stop)
      consent --modify        Allow Dr Robot to change phones (remembered); --revoke to withdraw
      demo                    The whole flow on a simulated phone — see the output with no device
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
      --redact                Mask the phone's serial in the report
      --data-dir DIR          Where Dr Robot keeps sessions, the ledger and logs
                              (default: ~/Library/Application Support/DrRobot)

    EXIT CODES  0 ok · 1 failed · 2 usage · 3 no phone · 4 consent needed

    Dr Robot only reads by default, never uploads anything, and only changes a
    phone after you allow it. Use it on phones you own or have been asked to fix.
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
        let command = arguments[0]
        let a = Args(Array(arguments.dropFirst()), optionsWithValue: Cli.optionsWithValue)
        if !a.unknown.isEmpty {
            err("Unknown option(s): \(a.unknown.joined(separator: ", "))\n\nRun `DrRobot help` for usage.")
            return 2
        }
        switch command {
        case "devices": return await devices(a)
        case "checkup": return await checkup(a)
        case "report": return report(a)
        case "fix": return await fix(a)
        case "debloat": return await debloat(a)
        case "debloat-undo": return await debloatUndo(a)
        case "malware": return malware(a)
        case "issues": return issues(a)
        case "watch": return await watch(a)
        case "consent": return consent(a)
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
        defer { try? FileManager.default.removeItem(atPath: dir) }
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

    // MARK: consent

    func consent(_ a: Args) -> Int32 {
        let dir = dataDir(a)
        if a.has("--revoke") {
            Consent.revokeModify(dataDir: dir)
            out("Dr Robot may no longer change phones. Reading is still allowed.")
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
        out("Current permission: \(Consent.level(dataDir: dir).rawValue)")
        out("Use `DrRobot consent --modify` to allow changes, `DrRobot consent --revoke` to withdraw.")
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
