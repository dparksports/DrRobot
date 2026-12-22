import Combine
import Foundation
import SwiftUI
import DrRobotCore

enum ConsentKind { case analysis, modify }

/// The single source of state for every screen. All engine calls go through
/// here, on the main actor; progress from the collector arrives on a background
/// thread and is hopped back with `DispatchQueue.main`, as DataHog does.
@MainActor
final class AppModel: ObservableObject {

    @Published var consent: Consent.Level
    @Published var adbAvailable: Bool
    @Published var devices: [AndroidDevice] = []
    @Published var selectedSerial: String?
    /// Which sidebar screen is showing.
    @Published var section: RootView.Section? = .overview
    @Published var busy = false
    @Published var progress = ""
    @Published var checkup: Checkup?
    @Published var diff: LedgerDiff?
    @Published var reportPath: String?
    @Published var plan: FixPlan?
    @Published var mode: FixMode
    @Published var customSelection: Set<String> = []
    @Published var outcomes: [Executor.Outcome] = []
    /// Fixes applied this session that still have a reverse on record.
    @Published var appliedFixes: [Fix] = []
    @Published var issues: [Issue] = []
    @Published var debloatRecords: [DebloatRecord] = []
    @Published var message: String?
    @Published var errorMessage: String?
    @Published var showAnalysisConsent = false
    @Published var showModifyConsent = false
    @Published var installingTools = false

    let dataDir: String
    private var poll: Task<Void, Never>?

    static let modeKey = "fixMode"

    init(dataDir: String = Paths.dataDir()) {
        self.dataDir = dataDir
        consent = Consent.level(dataDir: dataDir)
        mode = FixMode(rawValue: UserDefaults.standard.string(forKey: AppModel.modeKey) ?? "") ?? .defaultMode
        adbAvailable = Adb.bin() != nil
        if consent == .none { showAnalysisConsent = true }
        startPolling()
    }

    deinit { poll?.cancel() }

    // MARK: derived state

    var currentDevice: AndroidDevice? {
        devices.first { $0.serial == selectedSerial }
            ?? devices.first { $0.state == .ready }
            ?? devices.first
    }
    var serial: String? { currentDevice?.serial }
    var ready: Bool { currentDevice?.state == .ready }
    /// True once a fix needs permission the user has not given yet.
    var canModify: Bool { consent.allowsModifying }
    var isManaged: Bool { checkup?.deviceOwner != nil }
    var openIssueCount: Int { issues.filter { $0.state == .open }.count }
    var notableRisks: [AppRisk] { Indicators.notable(checkup?.risks ?? []) }

    // MARK: devices

    private func startPolling() {
        poll = Task { [weak self] in
            while !Task.isCancelled {
                let adb = Adb()
                let (list, _) = await adb.listDevices()
                guard let self else { return }
                self.devices = list
                self.adbAvailable = adb.isAvailable
                if self.selectedSerial == nil || !list.contains(where: { $0.serial == self.selectedSerial }) {
                    self.selectedSerial = list.first { $0.state == .ready }?.serial ?? list.first?.serial
                }
                try? await Task.sleep(nanoseconds: 8_000_000_000)
            }
        }
    }

    // MARK: consent

    func grant(_ kind: ConsentKind) {
        switch kind {
        case .analysis: Consent.grantAnalysis(dataDir: dataDir)
        case .modify: Consent.grantModify(dataDir: dataDir)
        }
        consent = Consent.level(dataDir: dataDir)
    }

    func revokeModify() {
        Consent.revokeModify(dataDir: dataDir)
        consent = Consent.level(dataDir: dataDir)
        message = "Dr Robot may no longer change phones. Reading is still allowed."
    }

    // MARK: checkup

    func checkup(full: Bool) async {
        guard !busy else { return }
        guard consent.allowsReading else { showAnalysisConsent = true; return }
        guard let device = currentDevice else { errorMessage = "No phone is connected."; return }
        guard device.state == .ready else { errorMessage = "Accept the USB-debugging prompt on the phone, then try again."; return }
        busy = true
        progress = "Starting…"
        defer { busy = false }
        let r = await Engine.checkup(adb: Adb(), device: device, full: full, dataDir: dataDir,
                                     progress: { text in DispatchQueue.main.async { self.progress = text } })
        checkup = r.checkup
        diff = r.diff
        reportPath = r.reportPath
        rebuildPlan()
        refreshIssues()
        refreshDebloatHistory()
        message = r.checkup.findings.isEmpty ? "Nothing to worry about." : nil
    }

    func rebuildPlan() {
        guard let c = checkup else { plan = nil; return }
        plan = Engine.plan(for: c, mode: mode, selected: mode == .custom ? customSelection : nil)
    }

    func setMode(_ m: FixMode) {
        mode = m
        UserDefaults.standard.set(m.rawValue, forKey: AppModel.modeKey)
        rebuildPlan()
    }

    func toggleCustom(_ id: String) {
        setCustom(id, on: !customSelection.contains(id))
    }

    /// A checkbox reports the value it wants, so take it rather than flipping.
    func setCustom(_ id: String, on: Bool) {
        if on { customSelection.insert(id) } else { customSelection.remove(id) }
        rebuildPlan()
    }

    // MARK: fixes

    /// Runs fixes the user has already confirmed on screen. Re-checks the phone afterwards so
    /// every number on screen reflects the new state.
    func apply(_ fixes: [Fix]) async {
        guard !fixes.isEmpty, let c = checkup else { return }
        guard canModify else { showModifyConsent = true; return }
        guard !busy else { return }
        busy = true
        progress = "Applying…"
        let results = await Executor.apply(fixes, serial: c.device.serial, adb: adbForPhone(), dataDir: dataDir,
                                           consent: consent,
                                           progress: { text in DispatchQueue.main.async { self.progress = text } })
        outcomes = results + outcomes
        let okIDs = Set(results.filter { $0.applied }.map { $0.fixID })
        appliedFixes = fixes.filter { okIDs.contains($0.id) && !$0.undo.isEmpty } + appliedFixes
        IssueStore(dataDir: dataDir, serial: c.device.serial).markFixed(fixIDs: Array(okIDs))
        busy = false
        await checkup(full: c.full)
        message = results.allSatisfy { $0.ok } ? "Done — \(results.filter { $0.applied }.count) change(s) made." : nil
        if !results.allSatisfy({ $0.ok }) {
            errorMessage = results.filter { !$0.ok }.map { "\($0.title): \($0.note)" }.joined(separator: "\n")
        }
    }

    func undo(_ fix: Fix) async {
        guard let c = checkup, canModify else { if !canModify { showModifyConsent = true }; return }
        guard !busy else { return }
        busy = true
        progress = "Undoing…"
        let o = await Executor.undo(fix, serial: c.device.serial, adb: adbForPhone(), dataDir: dataDir, consent: consent)
        outcomes = [o] + outcomes
        appliedFixes.removeAll { $0.id == fix.id }
        busy = false
        await checkup(full: c.full)
        if !o.ok { errorMessage = o.note }
    }

    func undo(record: DebloatRecord) async {
        guard !busy, canModify else { if !canModify { showModifyConsent = true }; return }
        busy = true
        progress = "Undoing…"
        let o = await Executor.undo(record: record, adb: adbForPhone(), dataDir: dataDir, consent: consent)
        outcomes = [o] + outcomes
        refreshDebloatHistory()
        busy = false
        if let c = checkup { await checkup(full: c.full) }
        if !o.ok { errorMessage = o.note }
    }

    func openAppInfo(_ packageID: String) async {
        guard let serial else { return }
        _ = await Adb().openAppInfo(serial, packageID: packageID)
    }

    func refreshIssues() {
        guard let c = checkup else { issues = []; return }
        issues = IssueStore(dataDir: dataDir, serial: c.device.serial).load()
    }

    func refreshDebloatHistory() {
        guard let c = checkup else { debloatRecords = []; return }
        debloatRecords = DebloatStore(dataDir: dataDir).records(forSerial: c.device.serial)
    }

    func dismiss(_ issue: Issue) {
        guard let c = checkup else { return }
        IssueStore(dataDir: dataDir, serial: c.device.serial).dismiss(issue.id)
        refreshIssues()
    }

    // MARK: report

    var reportMarkdown: String {
        Report.markdown(checkup ?? Checkup(device: AndroidDevice(serial: "")), diff: diff, plan: plan)
    }

    func saveRedactedReport(to url: URL) -> Bool {
        guard let c = checkup else { return false }
        let text = Report.markdown(c, diff: diff, plan: plan, redact: true)
        return FileManager.default.createFile(atPath: url.path, contents: Data(text.utf8))
    }

    func revealReportInFinder() {
        guard let p = reportPath else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)])
    }

    // MARK: setup

    func installPlatformTools() async {
        installingTools = true
        defer { installingTools = false }
        do {
            try await PlatformToolsInstaller.install { text in DispatchQueue.main.async { self.progress = text } }
            adbAvailable = Adb.bin() != nil
            message = "Google's platform-tools are installed."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func openDownloadPage() { NSWorkspace.shared.open(PlatformTools.pageURL) }

    func goToFixes() { section = .fix }

    /// The phone's transport: the real adb when it exists.
    private func adbForPhone() -> Adb { Adb() }
}
