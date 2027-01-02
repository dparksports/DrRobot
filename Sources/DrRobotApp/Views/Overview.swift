import SwiftUI
import DrRobotCore

struct OverviewView: View {
    @EnvironmentObject var model: AppModel
    @PlainState private var showSpecs = false

    var body: some View {
        Page("Overview") {
            if !model.adbAvailable || model.currentDevice == nil || !model.ready {
                SetupView()
                macFilesPointer
            }
            if let c = model.checkup {
                healthHeroCard(c)
                vitalsGridCard(c)
                if let d = model.diff { changesCard(d) }
                if !c.warnings.isEmpty {
                    Card(title: "Notes on this checkup", bookmarkAccent: Theme.amberWarning) {
                        ForEach(c.warnings, id: \.self) { w in
                            Text("• " + w)
                                .font(.callout)
                                .foregroundStyle(Theme.paperInk)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if !c.findings.isEmpty { topFindings(c) }
            } else if model.ready {
                Card(bookmarkAccent: Theme.coralAccent) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Ready for a checkup")
                            .font(.title2.weight(.bold))
                        Text("A quick check takes about half a minute and changes nothing on the phone.")
                            .font(.body)
                            .foregroundStyle(Theme.paperSecondaryInk)
                        Button {
                            Task { await model.checkup(full: false) }
                        } label: {
                            Label("Check my phone", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .padding(.top, 4)
                    }
                }
            }
        }
    }

    // MARK: - Health Verdict Hero

    private func healthScore(_ c: Checkup) -> Int {
        var score = 100
        for f in c.findings {
            switch f.severity {
            case .critical: score -= 28
            case .high: score -= 14
            case .medium: score -= 6
            case .low: score -= 2
            case .info: break
            }
        }
        return max(10, min(100, score))
    }

    private func healthVerdict(_ c: Checkup) -> (headline: String, subtitle: String, color: Color, badge: String) {
        let urgent = c.findings.filter { $0.severity >= .high }.count
        if c.findings.isEmpty {
            return ("Phone looks healthy", "No issues were flagged in this checkup.", Theme.tealHealthy, "Healthy")
        } else if urgent > 0 {
            return ("\(urgent) urgent \(urgent == 1 ? "item needs" : "items need") attention",
                    "\(c.findings.count) total findings · Review fixes or open Findings for details.",
                    Theme.coralAccent, "Action")
        } else {
            return ("Mostly healthy",
                    "\(c.findings.count) minor \(c.findings.count == 1 ? "note" : "notes") found — nothing urgent.",
                    Theme.amberWarning, "Fair")
        }
    }

    func healthHeroCard(_ c: Checkup) -> some View {
        let score = healthScore(c)
        let verdict = healthVerdict(c)
        return Card(bookmarkAccent: verdict.color) {
            HStack(alignment: .center, spacing: 20) {
                HealthGaugeRing(score: score, statusColor: verdict.color, label: verdict.badge)

                VStack(alignment: .leading, spacing: 6) {
                    Text(c.device.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.paperSecondaryInk)
                    Text(verdict.headline)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(Theme.paperInk)
                    Text(verdict.subtitle)
                        .font(.callout)
                        .foregroundStyle(Theme.paperSecondaryInk)
                }

                Spacer(minLength: 8)

                if !c.findings.isEmpty {
                    Button("Review fixes") { model.goToFixes() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                }
            }

            Divider()
                .padding(.vertical, 2)

            SeverityBarChart(findings: c.findings)
        }
    }

    // MARK: - 4-Up System Vitals Grid

    func vitalsGridCard(_ c: Checkup) -> some View {
        let d = c.device
        let columns = [GridItem(.adaptive(minimum: 185), spacing: 12)]

        return Card(title: "System vitals") {
            LazyVGrid(columns: columns, spacing: 12) {
                if let s = c.storage {
                    let pct = Int((s.usedFraction * 100).rounded())
                    VitalMeterTile(
                        icon: "internaldrive",
                        title: "Storage",
                        value: "\(pct)% used",
                        detail: "\(fmtBytes(s.freeBytes)) free of \(fmtBytes(s.totalBytes))",
                        fraction: s.usedFraction,
                        tint: s.usedFraction > 0.88 ? Theme.coralAccent : (s.usedFraction > 0.75 ? Theme.amberWarning : Theme.tealHealthy)
                    )
                }

                if c.memory.totalKB > 0 {
                    let usedRatio = 1.0 - (Double(c.memory.availableKB) / Double(c.memory.totalKB))
                    VitalMeterTile(
                        icon: "memorychip",
                        title: "Memory",
                        value: "\(fmtKB(c.memory.availableKB)) free",
                        detail: "of \(fmtKB(c.memory.totalKB)) total",
                        fraction: usedRatio,
                        tint: usedRatio > 0.85 ? Theme.amberWarning : Theme.tealHealthy
                    )
                }

                if let b = c.battery {
                    let levelVal = b.level.map { "\($0)%" } ?? "—"
                    let levelFrac = b.level.map { Double($0) / 100.0 }
                    let temp = b.temperatureC.map { String(format: " · %.1f°C", $0) } ?? ""
                    VitalMeterTile(
                        icon: "battery.75",
                        title: "Battery",
                        value: levelVal,
                        detail: (b.health.isEmpty ? "Unknown health" : b.health) + temp,
                        fraction: levelFrac,
                        tint: (b.level ?? 100) < 20 ? Theme.coralAccent : Theme.tealHealthy
                    )
                }

                VitalMeterTile(
                    icon: "lock.shield",
                    title: "Security patch",
                    value: d.securityPatch.isEmpty ? "Unknown" : d.securityPatch,
                    detail: "Android \(d.androidVersion)",
                    fraction: nil,
                    tint: d.suPresent ? Theme.coralAccent : Theme.slateLow
                )
            }

            DisclosureGroup("Device & integrity details", isExpanded: $showSpecs) {
                let loader = d.bootloaderLocked.map { $0 ? "locked" : "unlocked" } ?? "unknown"
                VStack(alignment: .leading, spacing: 6) {
                    fact("Android", "\(d.androidVersion) (API \(d.apiLevel))")
                    fact("Software integrity", "verified boot \(d.verifiedBootState.isEmpty ? "unknown" : d.verifiedBootState) · bootloader \(loader)\(d.suPresent ? " · rooted" : "")")
                    fact("Checked", fmtDate(c.startedAt) + " · \(c.full ? "full" : "quick") check")
                }
                .padding(.top, 8)
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(Theme.paperSecondaryInk)
        }
    }

    func fact(_ label: String, _ value: String) -> some View {
        LabeledContent(label) {
            Text(value)
                .foregroundStyle(Theme.paperInk)
                .textSelection(.enabled)
        }
    }

    func changesCard(_ d: LedgerDiff) -> some View {
        let first = !d.new.isEmpty && d.persisting.isEmpty && d.resolved.isEmpty
            && d.regressed.isEmpty && d.reopened.isEmpty
        return Card(title: first ? "First checkup of this phone" : "Since the last checkup") {
            if first {
                Text("Nothing to compare it with yet. From the next check on, this is where Dr Robot shows what is new, what went away and what came back.")
                    .font(.callout)
                    .foregroundStyle(Theme.paperSecondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                changesList(d)
            }
        }
    }

    func changesList(_ d: LedgerDiff) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(d.summary).font(.headline)
            ForEach(d.alerts, id: \.id) { i in
                HStack(alignment: .top, spacing: 8) {
                    SeverityBadge(severity: i.severity)
                    Text(i.title).font(.body)
                }
            }
        }
    }

    func topFindings(_ c: Checkup) -> some View {
        Card(title: "Top findings", bookmarkAccent: Theme.coralAccent) {
            ForEach(c.findings.prefix(5)) { f in
                HStack(alignment: .center, spacing: 10) {
                    SeverityBadge(severity: f.severity)
                    Text(f.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(Theme.paperInk)
                }
            }
            if c.findings.count > 5 {
                Text("and \(c.findings.count - 5) more — open Findings in the sidebar.")
                    .font(.callout)
                    .foregroundStyle(Theme.paperSecondaryInk)
            }
        }
    }
}

extension OverviewView {
    /// The file check needs no phone — say so where someone without one is looking.
    var macFilesPointer: some View {
        Card(bookmarkAccent: Theme.tealHealthy) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: RootView.Section.files.symbol)
                    .font(.title)
                    .foregroundStyle(Theme.tealHealthy)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("No phone at hand? Check this Mac instead.")
                        .font(.headline)
                    Text("Dr Robot can scan Downloads, Documents and Desktop for disguised files and startup items. Nothing changes until you say so.")
                        .font(.callout)
                        .foregroundStyle(Theme.paperSecondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button("Open Mac files") { model.section = .files }
                    .buttonStyle(.bordered)
            }
        }
    }
}

/// Everything a first-time user needs, one row per step, each with its way forward.
struct SetupView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Card(title: "Getting connected", bookmarkAccent: Theme.coralAccent) {
            SetupRow(done: model.consent.allowsReading,
                     title: "Dr Robot may read the phone",
                     detail: "Dr Robot reads the phone over USB and keeps everything on this Mac. Nothing is uploaded.",
                     action: ("Review", { model.showAnalysisConsent = true }))
            Divider()
            SetupRow(done: model.adbAvailable,
                     title: "Google's platform-tools (adb)",
                     detail: "Dr Robot talks to Android phones through Google's official adb tool. Install it once, straight from Google — verified against Google's checksum.",
                     action: ("Install from Google", { Task { await model.installPlatformTools() } }))
            if !model.adbAvailable {
                HStack {
                    Button("Open Google's download page") { model.openDownloadPage() }
                    Text("or download it yourself to ~/Android/platform-tools")
                        .font(.callout)
                        .foregroundStyle(Theme.paperSecondaryInk)
                }
                .padding(.leading, 36)
            }
            Divider()
            SetupRow(done: !model.devices.isEmpty,
                     title: "Phone connected by USB",
                     detail: "Plug the phone in with its cable. Turn on developer options: Settings → About phone → Software information → tap Build number seven times.")
            Divider()
            SetupRow(done: model.ready,
                     title: "USB debugging switched on and allowed",
                     detail: "Settings → Developer options → switch on USB debugging. Unlock the phone and tap “Allow” on the USB-debugging prompt.",
                     action: ("Check again", { Task { await model.checkup(full: false) } }))
        }
    }
}

struct FindingsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Page("Findings") {
            if let c = model.checkup {
                if c.findings.isEmpty {
                    Card(bookmarkAccent: Theme.tealHealthy) {
                        Label("Nothing to worry about — no issues found in this checkup.", systemImage: "checkmark.seal.fill")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Theme.tealHealthy)
                    }
                }
                ForEach(Severity.allCases.reversed().filter { s in c.findings.contains { $0.severity == s } }, id: \.self) { s in
                    let items = c.findings.filter { $0.severity == s }
                    Card(title: "\(s.badge) (\(items.count))", bookmarkAccent: Theme.severityColor(s)) {
                        ForEach(items) { FindingRow(finding: $0) }
                    }
                }
            } else {
                Card {
                    Text("Check the phone first — the Findings tab fills in as soon as Dr Robot has read it.")
                        .font(.callout)
                        .foregroundStyle(Theme.paperSecondaryInk)
                }
            }
        }
    }
}

struct FindingRow: View {
    @EnvironmentObject var model: AppModel
    let finding: Finding
    @PlainState private var open = false

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            VStack(alignment: .leading, spacing: 8) {
                Text(finding.whatItMeans)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                if !finding.evidence.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(finding.evidence, id: \.self) { e in
                            Text("• " + e)
                                .font(.callout)
                                .foregroundStyle(Theme.paperSecondaryInk)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if !finding.whatYouCanDo.isEmpty {
                    Text("What you can do: " + finding.whatYouCanDo)
                        .font(.callout.weight(.medium))
                }
                ForEach(finding.fixes) { fix in
                    Divider()
                    HStack(alignment: .top, spacing: 10) {
                        FixSummary(fix: fix)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if let pkg = fix.openPackage {
                            Button("Open on phone") { Task { await model.openAppInfo(pkg) } }
                                .disabled(!model.ready || model.busy)
                        }
                    }
                }
            }
            .padding(.leading, 6)
            .padding(.bottom, 8)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                SeverityBadge(severity: finding.severity)
                VStack(alignment: .leading, spacing: 2) {
                    Text(finding.title)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.paperInk)
                    if let e = finding.evidence.first {
                        Text(e)
                            .font(.callout)
                            .foregroundStyle(Theme.paperSecondaryInk)
                            .lineLimit(1)
                    }
                }
            }
        }
        .accessibilityLabel("\(finding.severity.label): \(finding.title)")
    }
}
