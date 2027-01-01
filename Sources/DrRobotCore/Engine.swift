import Foundation

/// The high-level flows the CLI and the GUI both call: checkup → evaluate →
/// ledger → report, and fix → plan → apply → ledger.
public enum Engine {

    public struct Result: Sendable {
        public var checkup: Checkup
        public var diff: LedgerDiff?
        public var sessionDir: String?
        public var reportPath: String?
    }

    /// Picks the phone to work on: the given serial, or the first ready one.
    public static func pickDevice(_ adb: Adb, serial: String?) async -> (device: AndroidDevice?, note: String?) {
        let (devices, note) = await adb.listDevices()
        if let serial {
            guard let d = devices.first(where: { $0.serial == serial }) else {
                return (nil, "no phone with serial \(serial) is connected")
            }
            return (d, d.state == .ready ? nil : "the phone is \(d.state.rawValue) — accept the USB-debugging prompt on it")
        }
        if let ready = devices.first(where: { $0.state == .ready }) { return (ready, nil) }
        if let other = devices.first { return (other, "the phone is \(other.state.rawValue) — accept the USB-debugging prompt on it") }
        return (nil, note ?? "no phone connected")
    }

    /// A full checkup pass: collect (read-only), score, evaluate, ledger, save, report.
    public static func checkup(adb: Adb, device: AndroidDevice, full: Bool, dataDir: String,
                               progress: @escaping (String) -> Void = { _ in },
                               save: Bool = true, redactReport: Bool = false) async -> Result {
        Paths.ensure(dataDir)
        var c = await Collector.run(adb: adb, device: device, full: full, progress: progress)
        progress("Scoring apps and evaluating findings…")
        c.risks = Indicators.evaluate(c)
        let history = DebloatStore(dataDir: dataDir).load()
        c.findings = Rules.evaluate(c, history: history)

        var r = Result(checkup: c, diff: nil, sessionDir: nil, reportPath: nil)
        guard device.state == .ready else { return r }

        let store = IssueStore(dataDir: dataDir, serial: c.device.serial)
        r.diff = store.sync(c.findings)
        if save {
            r.sessionDir = SessionStore.save(c, dataDir: dataDir)
            c.sessionDir = r.sessionDir
            r.reportPath = Report.write(c, diff: r.diff, plan: nil, dataDir: dataDir, redact: redactReport)
        }
        r.checkup = c
        return r
    }

    /// The "Something's wrong" flow: a checkup plus the plain-word verdict for
    /// the question the user is actually asking. Read-only, like every
    /// checkup. The verdict is attached before the session is saved, so the
    /// report answers "was I hacked?" alongside the findings that back it up.
    public static func triage(adb: Adb, device: AndroidDevice, symptom: Triage.Symptom, full: Bool = false,
                             dataDir: String, progress: @escaping (String) -> Void = { _ in },
                             redactReport: Bool = false) async -> Result {
        var r = await checkup(adb: adb, device: device, full: full, dataDir: dataDir,
                              progress: progress, save: false, redactReport: redactReport)
        progress("Weighing the evidence…")
        r.checkup.triage = Triage.verdict(r.checkup, symptom: symptom)
        guard device.state == .ready, let diff = r.diff else { return r }
        // The same save tail as Engine.checkup — the verdict rides along.
        r.sessionDir = SessionStore.save(r.checkup, dataDir: dataDir)
        r.checkup.sessionDir = r.sessionDir
        r.reportPath = Report.write(r.checkup, diff: diff, plan: nil, dataDir: dataDir, redact: redactReport)
        return r
    }

    /// Builds the plan for the latest (or given) checkup.
    public static func plan(for c: Checkup, mode: FixMode, selected: Set<String>? = nil,
                            only: [String] = [], skip: [String] = []) -> FixPlan {
        var fixes = c.allFixes
        if !only.isEmpty { fixes = fixes.filter { only.contains($0.id) } }
        if !skip.isEmpty { fixes = fixes.filter { !skip.contains($0.id) } }
        return FixPlan.build(fixes: fixes, mode: mode, selected: selected,
                             debloatAction: Debloat.defaultAction(for: mode))
    }

    /// Applies a plan's executable part and records what it fixed in the ledger.
    public static func apply(plan: FixPlan, serial: String, adb: Adb, dataDir: String,
                             consent: Consent.Level, deviceManaged: Bool,
                             yes: Set<String> = [],
                             progress: @escaping (String) -> Void = { _ in }) async -> [Executor.Outcome] {
        // The group confirmation (`--apply`) covers the automatic fixes; each "needs your OK"
        // fix must also be named explicitly.
        let chosen = plan.automatic + plan.needsOK.filter { yes.contains($0.id) }
        guard !deviceManaged else {
            return chosen.map {
                Executor.Outcome(fixID: $0.id, title: $0.title, cls: $0.cls, rule: $0.rule, subject: $0.subject,
                                 ok: false, verified: nil,
                                 note: "This phone is managed by an organization — Dr Robot only diagnoses it.",
                                 undoAvailable: !$0.undo.isEmpty)
            }
        }
        let outcomes = await Executor.apply(chosen, serial: serial, adb: adb, dataDir: dataDir,
                                            consent: consent, progress: progress)
        let fixed = outcomes.filter { $0.applied }.map { $0.fixID }
        IssueStore(dataDir: dataDir, serial: serial).markFixed(fixIDs: fixed)
        return outcomes
    }
}
