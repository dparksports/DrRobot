import Foundation

/// Markdown reports: one per checkup, plus a redacted export for sharing with
/// support. Only the serial identifies the phone — nothing else personal is
/// ever collected — so redaction is a single, complete substitution.
public enum Report {

    public static func write(_ c: Checkup, diff: LedgerDiff?, plan: FixPlan?, dataDir: String,
                             redact: Bool = false) -> String? {
        Paths.ensure(dataDir + "/reports")
        let name = (redact ? Redactor.mask(c.device.serial) : c.device.serial) + "_" + Paths.stamp(c.startedAt) + ".md"
        let path = dataDir + "/reports/" + name
        guard let text = markdown(c, diff: diff, plan: plan, redact: redact).data(using: .utf8) else { return nil }
        if FileManager.default.createFile(atPath: path, contents: text, attributes: [.posixPermissions: 0o600]) {
            return path
        }
        return nil
    }

    public static func markdown(_ c: Checkup, diff: LedgerDiff?, plan: FixPlan?, redact: Bool = false) -> String {
        let d = c.device
        let serial = redact ? Redactor.mask(d.serial) : d.serial
        var s = ""
        func line(_ t: String = "") { s += t + "\n" }

        line("# Dr Robot checkup — \(d.displayName)")
        line()
        line("**Checked:** \(Paths.iso(c.startedAt)) · \(Int(c.durationSeconds)) s · \(c.full ? "full" : "quick") checkup · Dr Robot \(c.version)")
        line("**Phone:** \(d.displayName) · Android \(d.androidVersion) (API \(d.apiLevel)) · security patch \(d.securityPatch.isEmpty ? "unknown" : d.securityPatch)")
        let boot = d.verifiedBootState.isEmpty ? "unknown" : d.verifiedBootState
        let loader: String
        if let locked = d.bootloaderLocked { loader = locked ? "locked" : "unlocked" } else { loader = "unknown" }
        line("**Integrity:** verified boot \(boot) · bootloader \(loader)\(d.suPresent ? " · rooted" : "")")
        if d.totalRAMKB > 0 { line("**Memory:** \(fmtKB(d.totalRAMKB)) · \(fmtKB(c.memory.availableKB)) available") }
        line()

        // Scorecard
        var counts: [Severity: Int] = [:]
        for f in c.findings { counts[f.severity, default: 0] += 1 }
        line("## Scorecard")
        line()
        line("| Urgent | Important | Should fix | Minor | Worth knowing |")
        line("|---:|---:|---:|---:|---:|")
        line("| \(counts[.critical] ?? 0) | \(counts[.high] ?? 0) | \(counts[.medium] ?? 0) | \(counts[.low] ?? 0) | \(counts[.info] ?? 0) |")
        line()
        if c.findings.isEmpty {
            line("Nothing to worry about — no issues found in this checkup.")
            line()
        }

        if let diff = diff {
            line("## Changes since the last checkup")
            line()
            line(diff.summary)
            for group in [("New", diff.new), ("Came back", diff.regressed), ("Fix did not hold", diff.reopened)] {
                for i in group.1 where i.severity >= .medium {
                    line("- \(group.0): [\(i.severity.label)] \(i.title)")
                }
            }
            line()
        }

        if !c.warnings.isEmpty {
            line("## Notes on this checkup")
            line()
            for w in c.warnings { line("- \(w)") }
            line()
        }

        // Triage — only present when the checkup ran as "Something's wrong".
        if let t = c.triage {
            line("## Something's wrong — triage")
            line()
            line("**Asked about:** \(t.symptom.displayName)")
            line()
            line("**\(t.headline).**")
            line()
            for e in t.evidence { line("- \(e)") }
            line()
            if !t.recentChanges.isEmpty {
                line("**What changed in the last 3 days**")
                line()
                for ch in t.recentChanges {
                    line("- \(ch.label) [\(ch.packageID)] — \(ch.kind) \(ch.whenText), "
                         + (ch.isSideloaded ? "outside the Play Store" : "Play Store or Galaxy Store"))
                }
                line()
            }
            line("**Next steps**")
            line()
            for s in t.nextSteps { line("- \(s)") }
            line()
            line("_\(t.caveat)_")
            line()
        }

        // Findings
        if !c.findings.isEmpty {
            line("## Findings (\(c.findings.count))")
            line()
            for f in c.findings {
                line("### [\(f.severity.label)] \(f.title)")
                line()
                if !f.whatItMeans.isEmpty { line(f.whatItMeans) ; line() }
                if !f.evidence.isEmpty {
                    line("**Evidence**")
                    line()
                    for e in f.evidence { line("- \(e)") }
                    line()
                }
                if !f.whatYouCanDo.isEmpty { line("**What you can do.** \(f.whatYouCanDo)"); line() }
                let auto = f.fixes.filter { $0.cls != .manual }
                for fix in f.fixes {
                    switch fix.cls {
                    case .manual:
                        line("**Do it yourself — \(fix.title).** \(fix.detail)")
                        for (i, step) in fix.steps.enumerated() { line("\(i + 1). \(step)") }
                    default:
                        let undo = fix.undo.isEmpty ? "cannot be undone" : "can be undone"
                        line("**\(fix.cls == .irreversible ? "Cannot be undone" : "Fix available") — \(fix.title)** (\(undo)). \(fix.detail)")
                        if let caution = fix.cautionNote { line("*Think first: \(caution)*") }
                    }
                    line()
                }
                _ = auto
            }
        }

        // Fix plan
        if let plan = plan {
            line("## Fix plan — \(plan.mode.title) mode")
            line()
            line(plan.mode.blurb)
            line()
            line(plan.summary)
            line()
            for (title, fixes) in [("Runs automatically", plan.automatic), ("Needs your OK", plan.needsOK),
                                   ("Do it yourself", plan.manual), ("Not run in this mode", plan.skipped)] where !fixes.isEmpty {
                line("**\(title) (\(fixes.count))**")
                line()
                for fix in fixes { line("- \(fix.title) — `\(fix.id)`") }
                line()
            }
        }

        // Malware
        let notable = Indicators.notable(c.risks)
        line("## Malware review")
        line()
        if notable.isEmpty {
            line("No user-installed app holds a worrying combination of rights.")
        } else {
            line("| Risk | Score | App | Why |")
            line("|---|---:|---|---|")
            for r in notable {
                line("| \(r.level.rawValue.capitalized) | \(r.score) | \(r.packageID) | \(r.signals.joined(separator: "; ")) |")
            }
        }
        line()
        line("_Dr Robot sees user-installed apps and their permissions. It cannot see inside the phone's system software — a firmware-level implant needs a rooted or reflashed phone to rule out._")
        line()

        // Debloat
        let matches = BloatProfile.matches(in: c.packages)
        line("## Preloaded apps you could turn off (\(matches.count))")
        line()
        if matches.isEmpty {
            line("None of the known preloads are on this phone.")
        } else {
            line("| Category | App | Package | Memory | Think first |")
            line("|---|---|---|---:|---|")
            for p in matches.sorted(by: { ($0.profile?.category.rawValue ?? "") < ($1.profile?.category.rawValue ?? "") }) {
                let mem = p.memoryKB.map { fmtKB($0) } ?? "—"
                line("| \(p.profile?.category.title ?? "") | \(p.displayName) | `\(p.packageID)` | \(mem) | \(p.profile?.caution ?? "") |")
            }
        }
        line()

        // Sources
        line("## What was read")
        line()
        line("\(c.sourceSizes.count) sources, \(fmtBytes(Int64(c.sourceSizes.values.reduce(0, +)))), all read-only. \(c.missingSources.isEmpty ? "All were available." : "Not available: \(c.missingSources.joined(separator: ", ")).")")
        line()
        line("_Serial \(serial). Generated locally by Dr Robot \(c.version); nothing was uploaded._")
        return s
    }
}
