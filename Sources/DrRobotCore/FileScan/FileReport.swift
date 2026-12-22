import Foundation

/// Markdown report for a file scan.
public extension Report {
    static func writeFiles(_ r: FileScanResult, dataDir: String, redact: Bool = false) -> String? {
        Paths.ensure(dataDir + "/reports")
        // Two scans can finish in the same second; neither may overwrite the other's report.
        let base = dataDir + "/reports/files_" + r.key + "_" + Paths.stamp(r.startedAt)
        var path = base + ".md"
        var n = 2
        while FileManager.default.fileExists(atPath: path) {
            path = base + "-" + String(n) + ".md"
            n += 1
        }
        guard let text = filesMarkdown(r, redact: redact).data(using: .utf8) else { return nil }
        return FileManager.default.createFile(atPath: path, contents: text, attributes: [.posixPermissions: 0o600]) ? path : nil
    }

    static func filesMarkdown(_ r: FileScanResult, redact: Bool = false) -> String {
        var s = ""
        // File names are personal: the copy meant for sharing shows the home folder as ~.
        func line(_ t: String = "") { s += (redact ? t.replacingOccurrences(of: NSHomeDirectory(), with: "~") : t) + "\n" }

        line("# Dr Robot file check — \(r.key == FileScan.key ? "this Mac" : r.key)")
        line()
        line("**Checked:** \(Paths.iso(r.startedAt)) · \(Int(r.durationSeconds)) s · Dr Robot \(r.version)")
        line("**Folders:** " + r.folders.map { FileDisplay.homeTilde($0) }.joined(separator: ", "))
        line("**Files:** \(r.scanned) (\(FileDisplay.size(r.bytes))) · \(r.startupChecked) startup items checked")
        if r.skippedTrees > 0 {
            line("**Not entered:** \(r.skippedTrees) folders of tool-managed libraries (such as node_modules or venv).")
        }
        if r.cancelled { line("**Stopped early** — the rest was not checked.") }
        line()

        var counts: [Severity: Int] = [:]
        for v in r.flagged { counts[v.severity, default: 0] += 1 }
        line("## Summary")
        line()
        line("| Urgent | Important | Should fix | Minor | Worth knowing |")
        line("|---:|---:|---:|---:|---:|")
        line("| \(counts[.critical] ?? 0) | \(counts[.high] ?? 0) | \(counts[.medium] ?? 0) | \(counts[.low] ?? 0) | \(counts[.info] ?? 0) |")
        line()
        if r.flagged.isEmpty && r.startupItems.isEmpty {
            line("Nothing suspicious was found by these checks. That is not a guarantee: Dr Robot looks at what files are and what they contain, not for specific known malware.")
            line()
        }

        line("## Needs a look (\(r.flagged.count))")
        line()
        if r.flagged.isEmpty {
            line("No files were flagged.")
            line()
        }
        for v in r.flagged {
            line("### \(v.name) — \(v.severity.badge)")
            line()
            line("- Where: `\(v.displayPath)`")
            line("- Says it is \(v.claimed) · really \(v.actual)")
            if let src = v.source { line("- \(src.prefix(1).uppercased() + src.dropFirst())") }
            if !v.canQuarantine { line("- Dr Robot will not move this one (it belongs to the system).") }
            for sig in v.signals {
                line("- **\(sig.title).** \(sig.detail)")
            }
            line("- What to do: \(FileRules.advice(v.signals[0].rule))")
            line()
        }

        line("## Starts automatically (\(r.startupItems.count) flagged of \(r.startupChecked) checked)")
        line()
        if r.startupItems.isEmpty {
            line("Nothing was flagged among the programs set to launch by themselves.")
            line()
        }
        for item in r.startupItems {
            line("### \(item.label) — \(item.severity.badge)")
            line()
            if let p = item.programPath { line("- Program: `\(p)`") }
            for sig in item.signals {
                line("- **\(sig.title).** \(sig.detail)")
            }
            line()
        }

        line("## Could not be checked (\(r.unchecked.count))")
        line()
        for u in r.unchecked { line("- \(u)") }
        if r.unchecked.isEmpty { line("Everything was checked.") }
        line()

        line("## Notes")
        line()
        for w in r.warnings { line("- \(w)") }
        if r.warnings.isEmpty { line("No notes.") }
        line()

        line("## What was read")
        line()
        line("The names, sizes and types of \(r.scanned) files in the folders above, and the first part of the contents of each — "
             + "enough to tell what it really is. Nothing was uploaded, opened or changed. "
             + "Dr Robot is not an antivirus: it does not recognize specific malware by name.")
        line()
        return s
    }
}
