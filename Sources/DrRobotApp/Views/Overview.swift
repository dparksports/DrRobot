import SwiftUI
import DrRobotCore

struct OverviewView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Page("Overview") {
            if !model.adbAvailable || model.currentDevice == nil || !model.ready {
                SetupView()
                macFilesPointer
            }
            if let c = model.checkup {
                deviceCard(c)
                scoreCard(c)
                if let d = model.diff { changesCard(d) }
                if !c.warnings.isEmpty {
                    Card(title: "Notes on this checkup") {
                        ForEach(c.warnings, id: \.self) { w in
                            Text("• " + w).font(.callout).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if !c.findings.isEmpty { topFindings(c) }
            } else if model.ready {
                Card {
                    Text("Dr Robot has not checked this phone yet.").font(.title3)
                    Text("A quick check takes about half a minute and changes nothing on the phone.")
                        .foregroundStyle(.secondary)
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

    func fact(_ label: String, _ value: String) -> some View {
        LabeledContent(label) { Text(value).textSelection(.enabled) }
    }

    func deviceCard(_ c: Checkup) -> some View {
        let d = c.device
        let loader = d.bootloaderLocked.map { $0 ? "locked" : "unlocked" } ?? "unknown"
        return Card(title: d.displayName) {
            VStack(alignment: .leading, spacing: 6) {
                fact("Android", "\(d.androidVersion) (API \(d.apiLevel))")
                fact("Security patch", d.securityPatch.isEmpty ? "unknown" : d.securityPatch)
                fact("Software integrity", "verified boot \(d.verifiedBootState.isEmpty ? "unknown" : d.verifiedBootState) · bootloader \(loader)\(d.suPresent ? " · rooted" : "")")
                if c.memory.totalKB > 0 { fact("Memory", "\(fmtKB(c.memory.availableKB)) available of \(fmtKB(c.memory.totalKB))") }
                if let s = c.storage {
                    fact("Storage", String(format: "%@ free of %@ (%.0f%% used)", fmtBytes(s.freeBytes), fmtBytes(s.totalBytes), s.usedFraction * 100))
                }
                if let b = c.battery { fact("Battery", batteryText(b)) }
                fact("Checked", fmtDate(c.startedAt) + " · \(c.full ? "full" : "quick") check")
            }
        }
    }

    func batteryText(_ b: BatteryInfo) -> String {
        let level = b.level.map { "\($0)%" } ?? "?"
        var text = "\(level) · health \(b.health.isEmpty ? "unknown" : b.health)"
        if let t = b.temperatureC { text += String(format: " · %.1f°C", t) }
        return text
    }

    func scoreCard(_ c: Checkup) -> some View {
        Card(title: "At a glance") {
            HStack(spacing: 10) {
                ForEach(Severity.allCases.reversed(), id: \.self) { s in
                    let n = c.findings.filter { $0.severity == s }.count
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(n)).font(.system(size: 26, weight: .semibold, design: .rounded))
                        Text(s.badge).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(SeverityBadge(severity: s).color.opacity(n > 0 ? 0.14 : 0.04)))
                    .accessibilityElement(children: .combine)
                }
            }
            if c.findings.isEmpty {
                Text("Nothing to worry about — no issues found in this checkup.")
                    .font(.title3).foregroundStyle(.green)
            }
        }
    }

    func changesCard(_ d: LedgerDiff) -> some View {
        // Nothing to compare with yet — listing every finding as "new" would only repeat the card below.
        let first = !d.new.isEmpty && d.persisting.isEmpty && d.resolved.isEmpty
            && d.regressed.isEmpty && d.reopened.isEmpty
        return Card(title: first ? "First checkup of this phone" : "Since the last checkup") {
            if first {
                Text("Nothing to compare it with yet. From the next check on, this is where Dr Robot shows what is new, what went away and what came back.")
                    .foregroundStyle(.secondary)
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
                    Text(i.title)
                }
            }
        }
    }

    func topFindings(_ c: Checkup) -> some View {
        Card(title: "What was found") {
            ForEach(c.findings.prefix(6)) { f in
                HStack(alignment: .top, spacing: 10) {
                    SeverityBadge(severity: f.severity)
                    Text(f.title)
                }
            }
            if c.findings.count > 6 {
                Text("and \(c.findings.count - 6) more — see Findings in the sidebar.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Button("Review fixes") { model.goToFixes() }
                .buttonStyle(.borderedProminent).controlSize(.large).padding(.top, 4)
        }
    }
}

extension OverviewView {
    /// The file check needs no phone — say so where someone without one is looking.
    var macFilesPointer: some View {
        Card {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: RootView.Section.files.symbol)
                    .font(.title2).foregroundStyle(.teal)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("No phone at hand? Check this Mac instead.").font(.headline)
                    Text("Dr Robot can look through Downloads, Documents and Desktop for files that are not what they seem, and at what starts automatically. It changes nothing until you say so.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button("Open Mac files") { model.section = .files }
            }
        }
    }
}

/// Everything a first-time user needs, one row per step, each with its way forward.
struct SetupView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Card(title: "Getting connected") {
            SetupRow(done: model.consent.allowsReading,
                     title: "Dr Robot may read the phone",
                     detail: "Dr Robot reads the phone over USB and keeps everything on this Mac. Nothing is uploaded.",
                     action: ("Review", { model.showAnalysisConsent = true }))
            Divider()
            SetupRow(done: model.adbAvailable,
                     title: "Google's platform-tools (adb)",
                     detail: "Dr Robot talks to Android phones through Google's official adb tool. It is not bundled. Install it once, straight from Google — Dr Robot checks the download against the checksum Google publishes.",
                     action: ("Install from Google", { Task { await model.installPlatformTools() } }))
            if !model.adbAvailable {
                HStack {
                    Button("Open Google's download page") { model.openDownloadPage() }
                    Text("or download it yourself to ~/Android/platform-tools").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.leading, 36)
            }
            Divider()
            SetupRow(done: !model.devices.isEmpty,
                     title: "Phone connected by USB",
                     detail: "Plug the phone in with its cable. Then turn on developer options: Settings → About phone → Software information → tap Build number seven times.")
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
                    Card {
                        Text("Nothing to worry about — no issues found in this checkup.").font(.title3)
                    }
                }
                ForEach(Severity.allCases.reversed().filter { s in c.findings.contains { $0.severity == s } }, id: \.self) { s in
                    let items = c.findings.filter { $0.severity == s }
                    Card(title: "\(s.badge) (\(items.count))") {
                        ForEach(items) { FindingRow(finding: $0) }
                    }
                }
            } else {
                Card { Text("Check the phone first — the Findings tab fills in as soon as Dr Robot has read it.").foregroundStyle(.secondary) }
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
                Text(finding.whatItMeans).fixedSize(horizontal: false, vertical: true)
                if !finding.evidence.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(finding.evidence, id: \.self) { e in
                            Text("• " + e).font(.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if !finding.whatYouCanDo.isEmpty {
                    Text("What you can do: " + finding.whatYouCanDo).font(.callout)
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
                    Text(finding.title).fontWeight(.medium)
                    if let e = finding.evidence.first {
                        Text(e).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
        }
        .accessibilityLabel("\(finding.severity.label): \(finding.title)")
    }
}
