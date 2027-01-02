import SwiftUI
import DrRobotCore

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("appearanceMode") private var appearanceMode: AppearanceMode = .system
    @PlainState private var showWifiConnect = false

    enum Section: String, CaseIterable, Identifiable {
        case triage = "Something's wrong"
        case overview = "Overview", storage = "Storage", wifi = "Connect Wi-Fi", findings = "Findings", fix = "Fix issues"
        case debloat = "Debloat", malware = "Malware", issues = "Issues", report = "Report"
        case files = "Mac files"
        case screenshots = "Screenshots"
        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .triage: return "exclamationmark.shield"
            case .overview: return "stethoscope"
            case .storage: return "internaldrive"
            case .wifi: return "wifi"
            case .findings: return "list.bullet.clipboard"
            case .fix: return "wrench.and.screwdriver"
            case .debloat: return "shippingbox"
            case .malware: return "shield.lefthalf.filled"
            case .issues: return "clock.arrow.circlepath"
            case .report: return "doc.richtext"
            case .files: return "folder.badge.questionmark"
            case .screenshots: return "camera"
            }
        }

        static var diagnose: [Section] { [.overview, .storage, .triage, .findings] }
        static var repair: [Section] { [.fix, .debloat, .malware, .issues] }
        static var tools: [Section] { [.wifi, .files, .screenshots, .report] }
    }

    private var deviceSubtitle: String {
        if let d = model.currentDevice {
            return "\(d.displayName) · \(d.state.rawValue)"
        }
        return "No phone connected"
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $model.section) {
                SwiftUI.Section("Diagnose") {
                    ForEach(Section.diagnose) { s in sidebarRow(s) }
                }
                SwiftUI.Section("Repair & Clean") {
                    ForEach(Section.repair) { s in sidebarRow(s) }
                }
                SwiftUI.Section("Mac & Tools") {
                    ForEach(Section.tools) { s in sidebarRow(s) }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 205, ideal: 225)
        } detail: {
            detail
                .navigationTitle(model.section?.rawValue ?? "Dr Robot")
                .navigationSubtitle(deviceSubtitle)
                .workIndicator(model)
                .infoBanner(model)
        }
        .tint(Theme.coralAccent)
        .toolbar { toolbarContent }
        .sheet(isPresented: $model.showAnalysisConsent) {
            ConsentView(kind: .analysis).environmentObject(model)
        }
        .sheet(isPresented: $model.showModifyConsent) {
            ConsentView(kind: .modify).environmentObject(model)
        }
        .sheet(isPresented: $model.showFilesConsent) {
            ConsentView(kind: .files).environmentObject(model)
        }
        .sheet(isPresented: $model.showScreenshotsConsent) {
            ConsentView(kind: .screenshots).environmentObject(model)
        }
        .sheet(isPresented: $showWifiConnect) {
            WifiConnectSheet().environmentObject(model)
        }
        .alert("Something needs your attention", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private func sidebarRow(_ s: Section) -> some View {
        Label(s.rawValue, systemImage: s.symbol)
            .badge(badge(for: s))
            .tag(s)
            .accessibilityLabel(s.rawValue)
    }

    @ViewBuilder var detail: some View {
        switch model.section ?? .overview {
        case .triage: TriageView()
        case .overview: OverviewView()
        case .storage: StorageView()
        case .wifi: Page("Connect Wi-Fi") { WifiCard() }
        case .findings: FindingsView()
        case .fix: FixView()
        case .debloat: DebloatView()
        case .malware: MalwareView()
        case .issues: IssuesView()
        case .report: ReportView()
        case .files: FilesView()
        case .screenshots: ScreenshotsView()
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

            // The one action of the screen showing: the triage check, the phone's check, or the file check.
            if model.section == .triage {
                Button {
                    Task { await model.runTriage() }
                } label: {
                    Label("Run the check", systemImage: "play.circle.fill")
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(model.busy || !model.ready)
                .help("Read the phone and weigh the evidence — read-only (⌘R)")
            } else if model.section == .files {
                Button {
                    Task { await model.scanFiles() }
                } label: {
                    Label("Check files", systemImage: "play.circle.fill")
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(model.busy || model.foldersToCheck.isEmpty)
                .help("Check the folders chosen under Mac files — read-only (⌘R)")
            } else {
                Button {
                    Task { await model.checkup(full: false) }
                } label: {
                    Label("Check phone", systemImage: "play.circle.fill")
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(model.busy || !model.ready)
                .help("Quick check — about half a minute, read-only (⌘R)")

                Button {
                    Task { await model.checkup(full: true) }
                } label: {
                    Label("Full diagnosis", systemImage: "stethoscope")
                }
                .labelStyle(.titleAndIcon)
                .disabled(model.busy || !model.ready)
                .help("Run a full diagnosis — adds battery, background activity and network detail")
            }

            Button {
                showWifiConnect = true
            } label: {
                Label("Connect Wi-Fi", systemImage: "wifi")
            }
            .labelStyle(.titleAndIcon)
            .disabled(model.busy)
            .help("Join this Mac's Wi-Fi or pair/connect over Wi-Fi — only runs when you click")

            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: model.dataDir)])
            } label: {
                Image(systemName: "folder")
            }
            .help("Show where Dr Robot keeps its reports on this Mac")

            Menu {
                Picker("Appearance", selection: $appearanceMode) {
                    ForEach(AppearanceMode.allCases) { m in
                        Label(m.title, systemImage: m.symbol).tag(m)
                    }
                }
            } label: {
                Image(systemName: appearanceMode.symbol)
            }
            .help("Switch between System, Light (Daylight Paper), and Dark (Night Titanium)")
        }
    }

    func badge(for s: Section) -> Int {
        // The file check needs no phone, so its badge stands on its own.
        if s == .files { return model.fileAlertCount }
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
        case .files:
            return model.fileAlertCount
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
            Image(systemName: words.icon)
                .font(.system(size: 44)).foregroundStyle(Theme.coralAccent)
                .accessibilityHidden(true)
            Text(words.title)
                .font(.title2).bold()
            Text(words.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(words.readingLabel)
            Text(words.footnote)
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Not now") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(words.button) {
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

    var words: (icon: String, title: String, text: String, readingLabel: String, footnote: String, button: String) {
        switch kind {
        case .analysis:
            return ("stethoscope.circle.fill", "Welcome to Dr Robot", Consent.analysisText, "What Dr Robot reads",
                    "Only use Dr Robot on a phone you own or have been asked to fix.", "I understand — check my phone")
        case .modify:
            return ("wrench.and.screwdriver.circle.fill", "Allow Dr Robot to fix issues?", Consent.modifyText, "What fixing means",
                    "Only use Dr Robot on a phone you own or have been asked to fix.", "Allow changes")
        case .files:
            return ("folder.badge.questionmark", "Allow Dr Robot to check files on this Mac?", Consent.filesText, "What the file check reads",
                    "Nothing is uploaded. A file is moved only when you name it, and it can be put back.", "Allow the file check")
        case .screenshots:
            return ("camera", "Allow Dr Robot to take screenshots of the phone?", Consent.screenshotsText, "What screenshots show",
                    "Only use Dr Robot on a phone you own or have been asked to fix.", "Allow screenshots")
        }
    }
}

/// Toolbar-triggered Wi-Fi pairing & connect sheet (strictly user-initiated).
struct WifiConnectSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            WifiCard()
                .environmentObject(model)

            HStack {
                Spacer()
                Button("Done") {
                    model.clearSharedWifi()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 580)
        .background(Theme.titaniumGradient)
    }
}
