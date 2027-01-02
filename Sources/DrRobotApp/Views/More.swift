import SwiftUI
import UniformTypeIdentifiers
import DrRobotCore

struct MalwareView: View {
    @EnvironmentObject var model: AppModel
    @PlainState private var confirm: AppRisk? = nil

    var body: some View {
        Page("Malware") {
            whatItLooksForCard
            if model.checkup == nil {
                Card {
                    Text("Check the phone first — Dr Robot scores each app you installed once it has read them.")
                        .foregroundStyle(Theme.paperSecondaryInk)
                }
            } else {
                Card(title: "How to read this") {
                    Text("Dr Robot looks at every app you installed yourself and adds up what it is allowed to do. One permission is normal; several powerful ones together — on an app with no icon, or one that did not come from the Play Store — is how trojans work.")
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(model.checkup?.userPackages.count ?? 0) user-installed apps checked.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if model.notableRisks.isEmpty {
                    Card {
                        Label("No app holds a worrying combination of rights.", systemImage: "checkmark.shield.fill")
                            .foregroundStyle(.green).font(.title3)
                    }
                }
                ForEach(model.notableRisks) { risk in
                    riskCard(risk)
                }
                Card {
                    Text("What Dr Robot cannot see")
                        .font(.headline)
                    Text("Dr Robot sees user-installed apps and their permissions. It cannot see inside the phone's system software — a firmware-level implant needs a rooted or reflashed phone to rule out. Phones with a locked bootloader and verified boot, like most phones as sold, rarely carry one.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .alert("Uninstall this app for good?",
               isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })) {
            Button("Cancel", role: .cancel) { confirm = nil }
            Button("Uninstall", role: .destructive) {
                if let r = confirm, let p = model.checkup?.package(r.packageID) {
                    Task {
                        await model.apply([Recipes.uninstallApp(p.packageID, label: p.packageID,
                                                               reason: "Dr Robot's review flagged its permissions.")])
                    }
                }
                confirm = nil
            }
        } message: {
            Text(confirm.map { "It is removed together with all of its data. This cannot be undone.\n\n" + $0.signals.joined(separator: "\n") } ?? "")
        }
    }

    var whatItLooksForCard: some View {
        let signals: [(String, String)] = [
            ("+40", "Device-administrator rights (can lock/erase the phone and resist uninstall)"),
            ("+40", "Accessibility service (can see and control the screen)"),
            ("+25", "SMS access — READ_SMS / SEND_SMS / RECEIVE_SMS (can read 2FA codes)"),
            ("+20", "No launcher icon (runs invisibly)"),
            ("+20", "Screen overlays — SYSTEM_ALERT_WINDOW (fake login screens)"),
            ("+15", "Sideloaded from outside Google Play or Galaxy Store"),
            ("+15", "Notification listener (can read every notification)"),
            ("+15", "Call log access — READ_CALL_LOG / WRITE_CALL_LOG / PROCESS_OUTGOING_CALLS"),
            ("+15", "App installer rights — REQUEST_INSTALL_PACKAGES"),
            ("+10", "Audio recording — RECORD_AUDIO"),
            ("+10", "Old target SDK (< 23, skips modern runtime permission prompts)"),
            ("+5",  "Contacts access — READ_CONTACTS"),
            ("+15", "Trojan combination bonus (powerful rights on an invisible or sideloaded app)")
        ]
        return Card(title: "What Dr Robot looks for", bookmarkAccent: Theme.coralAccent) {
            Text("Scores every enabled user-installed app and flags Medium (25+), High (45+), and Critical (70+):")
                .font(.callout)
                .foregroundStyle(Theme.paperSecondaryInk)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(signals.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .top, spacing: 8) {
                        Text(item.0)
                            .font(.callout.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(Theme.coralAccent)
                            .frame(width: 36, alignment: .trailing)
                        Text(item.1)
                            .font(.callout)
                            .foregroundStyle(Theme.paperInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    func riskCard(_ risk: AppRisk) -> some View {
        Card {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.shield.fill")
                    .foregroundStyle(levelColor(risk.level))
                    .font(.title2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(risk.packageID).font(.headline).textSelection(.enabled)
                    Text("\(risk.level.rawValue.capitalized) risk · score \(risk.score)")
                        .font(.callout).foregroundStyle(levelColor(risk.level))
                }
                Spacer()
                if let p = model.checkup?.package(risk.packageID) {
                    Text(p.displayName == risk.packageID ? "" : p.displayName)
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                ForEach(risk.signals, id: \.self) { s in
                    Text("• " + s).font(.callout)
                }
            }
            HStack {
                Button("Open on phone") { Task { await model.openAppInfo(risk.packageID) } }
                    .disabled(!model.ready || model.busy)
                Button("Uninstall…", role: .destructive) { confirm = risk }
                    .disabled(model.busy || !model.ready || model.isManaged)
            }
        }
    }

    func levelColor(_ level: RiskLevel) -> Color {
        switch level {
        case .critical: return .red
        case .high: return .orange
        case .medium: return Color(red: 0.70, green: 0.47, blue: 0)
        case .low: return .secondary
        }
    }
}

struct IssuesView: View {
    @EnvironmentObject var model: AppModel
    @PlainState private var showAll = false

    var shown: [Issue] {
        let all = model.issues
        return showAll ? all : all.filter { $0.state != .resolved }
    }

    var body: some View {
        Page("Issues") {
            if model.checkup == nil {
                Card {
                    Text("Check the phone first — Dr Robot tracks every issue it finds across checkups.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Card(title: "Your issue history") {
                    Text("Every issue Dr Robot finds is remembered for this phone. When one is fixed, goes away, or comes back after a system update, it shows up here.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Toggle("Also show issues that went away", isOn: $showAll)
                        .toggleStyle(.checkbox)
                }
                if model.issues.isEmpty {
                    Card { Text("No issues tracked yet.").foregroundStyle(.secondary) }
                }
                ForEach(shown) { issue in
                    IssueRow(issue: issue)
                }
            }
        }
    }
}

struct IssueRow: View {
    @EnvironmentObject var model: AppModel
    let issue: Issue

    var body: some View {
        Card {
            HStack(alignment: .top, spacing: 10) {
                SeverityBadge(severity: issue.severity)
                VStack(alignment: .leading, spacing: 3) {
                    Text(issue.title).fontWeight(.medium)
                        .strikethrough(issue.state == .resolved || issue.state == .dismissed)
                    HStack(spacing: 8) {
                        Text(issue.state.title).font(.caption.weight(.semibold)).foregroundStyle(stateColor)
                        Text("first seen \(fmtDate(issue.firstSeen)) · last seen \(fmtDate(issue.lastSeen)) · \(issue.timesSeen)×")
                            .font(.caption).foregroundStyle(.secondary)
                        if issue.regressions > 0 {
                            Text("came back \(issue.regressions)×").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                        }
                    }
                    ForEach(issue.lastEvidence.prefix(3), id: \.self) { e in
                        Text("• " + e).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if issue.state == .open {
                    Button("Dismiss") { model.dismiss(issue) }
                        .help("Keep tracking it, but stop showing it as open")
                }
            }
        }
    }

    var stateColor: Color {
        switch issue.state {
        case .open: return .orange
        case .fixed: return .green
        case .resolved: return .secondary
        case .dismissed: return .secondary
        }
    }
}

struct ReportView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Page("Report") {
            if model.checkup == nil {
                Card {
                    Text("Check the phone first — a report is written for every checkup.")
                        .foregroundStyle(.secondary)
                }
            } else {
                Card(title: "Share this report") {
                    Text("The report is a plain Markdown file. The copy you save has the phone's serial number masked — safe to send to whoever is helping you.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button {
                            save()
                        } label: {
                            Label("Save a redacted copy…", systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        Button {
                            model.revealReportInFinder()
                        } label: {
                            Label("Show full report in Finder", systemImage: "folder")
                        }
                    }
                }
                Card {
                    Text(model.reportMarkdown)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    func save() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "DrRobot-report.md"
        panel.allowedContentTypes = [.plainText]
        panel.message = "Save a copy with the phone's serial number masked."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if model.saveRedactedReport(to: url) {
            model.message = "Saved " + url.lastPathComponent
        } else {
            model.errorMessage = "The report could not be saved."
        }
    }
}
