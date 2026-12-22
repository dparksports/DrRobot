import SwiftUI
import DrRobotCore

struct RootView: View {
    @EnvironmentObject var model: AppModel

    enum Section: String, CaseIterable, Identifiable {
        case overview = "Overview", findings = "Findings", fix = "Fix issues"
        case debloat = "Debloat", malware = "Malware", issues = "Issues", report = "Report"
        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .overview: return "stethoscope"
            case .findings: return "list.bullet.clipboard"
            case .fix: return "wrench.and.screwdriver"
            case .debloat: return "shippingbox"
            case .malware: return "shield.lefthalf.filled"
            case .issues: return "clock.arrow.circlepath"
            case .report: return "doc.richtext"
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            List(Section.allCases, selection: $model.section) { s in
                Label(s.rawValue, systemImage: s.symbol)
                    .badge(badge(for: s))
                    .accessibilityLabel(s.rawValue)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 215)
        } detail: {
            detail
                .workIndicator(model)
                .infoBanner(model)
        }
        .toolbar { toolbarContent }
        .sheet(isPresented: $model.showAnalysisConsent) {
            ConsentView(kind: .analysis).environmentObject(model)
        }
        .sheet(isPresented: $model.showModifyConsent) {
            ConsentView(kind: .modify).environmentObject(model)
        }
        .alert("Something needs your attention", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    @ViewBuilder var detail: some View {
        switch model.section ?? .overview {
        case .overview: OverviewView()
        case .findings: FindingsView()
        case .fix: FixView()
        case .debloat: DebloatView()
        case .malware: MalwareView()
        case .issues: IssuesView()
        case .report: ReportView()
        }
    }

    @ToolbarContentBuilder var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .automatic) {
            Picker("Phone", selection: $model.selectedSerial) {
                ForEach(model.devices) { d in
                    Text("\(d.displayName) · \(d.state.rawValue)").tag(Optional(d.serial))
                }
            }
            .frame(minWidth: 230)
            .disabled(model.devices.count < 2)
            .accessibilityLabel("Phone")

            if model.busy || model.installingTools {
                ProgressView().controlSize(.small)
            }

            Button {
                Task { await model.checkup(full: false) }
            } label: {
                Label("Check phone", systemImage: "play.circle.fill")
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(model.busy || !model.ready)
            .help("Quick check — about half a minute, read-only (⌘R)")

            Menu("Full check") {
                Button("Run a full check (a few minutes)") {
                    Task { await model.checkup(full: true) }
                }
            }
            .disabled(model.busy || !model.ready)
            .help("Adds battery, background activity and network detail")

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: model.dataDir)])
            } label: {
                Image(systemName: "folder")
            }
            .help("Show where Dr Robot keeps its reports on this Mac")
        }
    }

    func badge(for s: Section) -> Int {
        guard let c = model.checkup else { return 0 }
        switch s {
        case .findings:
            return c.findings.filter { $0.severity >= .high }.count
        case .fix:
            return model.plan?.executable.count ?? 0
        case .debloat:
            return BloatProfile.matches(in: c.packages).count
        case .malware:
            return model.notableRisks.count
        case .issues:
            return model.openIssueCount
        default:
            return 0
        }
    }
}

/// First-run consent for reading, and the later one before anything is changed.
struct ConsentView: View {
    let kind: ConsentKind
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: kind == .analysis ? "stethoscope.circle.fill" : "wrench.and.screwdriver.circle.fill")
                .font(.system(size: 44)).foregroundStyle(.teal)
            Text(kind == .analysis ? "Welcome to Dr Robot" : "Allow Dr Robot to fix issues?")
                .font(.title2).bold()
            Text(kind == .analysis ? Consent.analysisText : Consent.modifyText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(kind == .analysis ? "What Dr Robot reads" : "What fixing means")
            Text("Only use Dr Robot on a phone you own or have been asked to fix.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Not now") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(kind == .analysis ? "I understand — check my phone" : "Allow changes") {
                    model.grant(kind)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(26)
        .frame(width: 540)
    }
}
