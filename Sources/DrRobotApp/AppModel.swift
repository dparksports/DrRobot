import Combine
import Foundation
import SwiftUI
import DrRobotCore

enum ConsentKind { case analysis, modify, files, screenshots }

/// What a "Move to quarantine" confirmation is about: a flagged file, or a startup item.
enum FileTarget: Equatable {
    case file(FileVerdict)
    case startup(StartupItem)

    var id: String {
        switch self {
        case .file(let v): return v.id
        case .startup(let i): return i.id
        }
    }
    var name: String {
        switch self {
        case .file(let v): return v.name
        case .startup(let i): return i.label
        }
    }
    var canQuarantine: Bool {
        switch self {
        case .file(let v): return v.canQuarantine
        case .startup(let i): return i.canQuarantine
        }
    }
}

/// The single source of state for every screen. All engine calls go through
/// here, on the main actor; progress from the collector arrives on a background
/// thread and is hopped back with `DispatchQueue.main`, as DataHog does.
@MainActor
final class AppModel: ObservableObject {

    @Published var consent: Consent.Level
    @Published var adbAvailable: Bool
    @Published var devices: [AndroidDevice] = []
    @Published var selectedSerial: String?
    @Published var usbDetectedName: String?
    @Published var selectedBrand: Adb.AndroidBrand = .samsung
    /// Which sidebar screen is showing.
    @Published var section: RootView.Section? = .overview
    @Published var busy = false
    @Published var progress = ""
    @Published var fullDiagnosisComplete = false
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
    // Files on this Mac.
    /// The last scan, as it was saved — loaded at launch, replaced by each new check.
    @Published var fileScan: FileScanResult?
    /// Which of the standard folders (Downloads, Documents, Desktop) are checked.
    @Published var fileFolders: Set<String> = []
    /// Folders the user added.
    @Published var extraFolders: [String] = []
    @Published var fileQuarantine: [QuarantineRecord] = []
    @Published var showFilesConsent = false
    // Screenshots of the phone.
    /// Saved shots, newest first — loaded from the manifest at launch, so the
    /// history is there before any capture this session.
    @Published var shots: [Shot] = []
    /// Where new shots go.
    @Published var shotFolder: String
    @Published var showScreenshotsConsent = false
    // "Something's wrong" — the triage flow.
    /// What the user came here with; the answer is framed around it.
    @Published var triageSymptom: Triage.Symptom = .displayBroken
    /// The verdict of the last triage run; nil until then.
    @Published var triage: Triage.Verdict?
    /// The session the last triage run saved — shots taken for it are linked to it.
    @Published var triageSessionID: String?
    /// The shot taken during the differential, and the user's own comparison of it.
    @Published var triageShotPath: String?
    @Published var triageDifferential: Triage.DifferentialAnswer?
    // Phone Storage Analyzer.
    @Published var storageAnalysis: StorageAnalysis?
    /// The Wi-Fi this Mac is on, when macOS is willing to say.
    @Published var wifiMacName: String?
    /// In-memory-only Wi-Fi QR payload & password for helping the phone join this Mac's Wi-Fi.
    @Published var wifiSavedNetworks: [String] = []
    @Published var wifiSelectedSSID: String = ""
    @Published var wifiShareSSID: String?
    @Published var wifiShareQRPayload: String?
    @Published var wifiShareError: String?
    @Published var wifiShowManualFallback = false
    @Published var wifiPasswordCopied = false
    @Published var wifiSharePasswordText: String?
    @Published var pendingWifiKeychainSSID: String?
    @Published var phoneImportedSSID: String = ""
    @Published var phoneWifiShareOpened = false
    private var wifiSharePassword: String?

    let dataDir: String
    private var poll: Task<Void, Never>?

    static let modeKey = "fixMode"
    static let fileFoldersKey = "fileFolders"
    static let extraFoldersKey = "fileExtraFolders"
    static let shotFolderKey = "screenshotFolder"

    init(dataDir: String = Paths.dataDir()) {
        self.dataDir = dataDir
        consent = Consent.level(dataDir: dataDir)
        mode = FixMode(rawValue: UserDefaults.standard.string(forKey: AppModel.modeKey) ?? "") ?? .defaultMode
        adbAvailable = Adb.bin() != nil
        // The file check stands on its own: the last scan and anything waiting in quarantine are
        // there from the first moment, phone or no phone.
        fileFolders = Set(UserDefaults.standard.stringArray(forKey: AppModel.fileFoldersKey) ?? FileScan.defaultFolders())
        extraFolders = UserDefaults.standard.stringArray(forKey: AppModel.extraFoldersKey) ?? []
        fileScan = FileSessionStore.latest(dataDir: dataDir)
        fileQuarantine = Quarantine.records(dataDir: dataDir)
        // Same for the shot history: from the manifest, before any phone is attached.
        shotFolder = UserDefaults.standard.string(forKey: AppModel.shotFolderKey) ?? Screenshots.defaultFolder()
        shots = Screenshots.history(dataDir: dataDir)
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
    var filesAllowed: Bool { Consent.allowsReadingFiles(dataDir: dataDir) }
    /// Screenshot consent is its own permission: a shot shows messages, photos, notifications.
    var shotsAllowed: Bool { Consent.allowsScreenshots(dataDir: dataDir) }
    /// Worth a badge in the sidebar: the urgent and important findings of the last file check.
    var fileAlertCount: Int { fileScan?.alerts.count ?? 0 }
    /// The standard folders switched on, then the added ones. Only folders that exist.
    var foldersToCheck: [String] {
        FileScan.defaultFolders().filter { fileFolders.contains($0) }
            + extraFolders.filter { FileManager.default.fileExists(atPath: $0) }
    }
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
                if list.isEmpty {
                    if let usb = await Adb.detectUsbAndroid() {
                        self.usbDetectedName = usb.name
                        self.selectedBrand = usb.brand
                    } else {
                        self.usbDetectedName = nil
                    }
                } else {
                    self.usbDetectedName = nil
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
        case .files: Consent.grantFiles(dataDir: dataDir)
        case .screenshots: Consent.grantScreenshots(dataDir: dataDir)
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
        fullDiagnosisComplete = false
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
        if full {
            fullDiagnosisComplete = true
            message = nil
        } else {
            message = r.checkup.findings.isEmpty ? "Nothing to worry about." : nil
        }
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

    // MARK: files on this Mac

    func toggleFolder(_ path: String, on: Bool) {
        if on { fileFolders.insert(path) } else { fileFolders.remove(path) }
        rememberFolders()
    }

    func addFolder(_ url: URL) {
        let path = FileDisplay.standard(url.path)
        // A standard folder is switched on with its own checkbox, not added twice.
        if FileScan.defaultFolders().contains(path) { fileFolders.insert(path) } else if !extraFolders.contains(path) { extraFolders.append(path) }
        rememberFolders()
    }

    func removeFolder(_ path: String) {
        extraFolders.removeAll { $0 == path }
        rememberFolders()
    }

    private func rememberFolders() {
        UserDefaults.standard.set(Array(fileFolders), forKey: AppModel.fileFoldersKey)
        UserDefaults.standard.set(extraFolders, forKey: AppModel.extraFoldersKey)
    }

    func scanFiles() async {
        guard !busy else { return }
        guard filesAllowed else { showFilesConsent = true; return }
        let folders = foldersToCheck
        guard !folders.isEmpty else { errorMessage = "Choose at least one folder to check."; return }
        busy = true
        progress = "Looking in " + FileDisplay.homeTilde(folders[0]) + "…"
        let r = await FileScan.run(folders: folders, dataDir: dataDir,
                                   progress: { text in DispatchQueue.main.async { self.progress = text } })
        fileScan = r
        busy = false
        if r.denied { showFilesConsent = true; return }
        refreshQuarantine()
        message = r.flagged.isEmpty && r.startupItems.isEmpty
            ? "Nothing suspicious was found by these checks." : "\(r.flagged.count) file(s) need a look."
    }

    /// Moves one file or startup item the user has already confirmed on screen.
    func quarantine(_ target: FileTarget) {
        guard !busy, target.canQuarantine else { return }
        busy = true
        progress = "Moving to quarantine…"
        let o: FileActionOutcome
        switch target {
        case .file(let v): o = Quarantine.move(v, dataDir: dataDir)
        case .startup(let i): o = Quarantine.move(i, dataDir: dataDir)
        }
        busy = false
        refreshQuarantine()
        if o.ok {
            fileScan?.flagged.removeAll { $0.id == o.id }
            fileScan?.startupItems.removeAll { $0.id == o.id }
            message = "Moved to quarantine. Nothing was deleted — put it back any time."
        } else {
            errorMessage = o.note
        }
    }

    func restore(_ record: QuarantineRecord) {
        guard !busy else { return }
        let o = Quarantine.restore(id: record.id, dataDir: dataDir)
        refreshQuarantine()
        if o.ok { message = "Back where it was: " + record.name } else { errorMessage = o.note }
    }

    func refreshQuarantine() {
        fileQuarantine = Quarantine.records(dataDir: dataDir)
    }

    // MARK: screenshots

    /// Takes one screenshot of the connected phone. Every shot is one deliberate press — there is
    /// no timer or background capture — and the engine refuses without the screenshots consent.
    func takeScreenshot() async {
        guard !busy else { return }
        guard shotsAllowed else { showScreenshotsConsent = true; return }
        guard let device = currentDevice else { errorMessage = "No phone is connected."; return }
        guard device.state == .ready else { errorMessage = "Accept the USB-debugging prompt on the phone, then try again."; return }
        busy = true
        progress = "Taking screenshot…"
        defer { busy = false }
        let r = await Screenshots.capture(adb: Adb(), device: device, folder: shotFolder, dataDir: dataDir)
        if r.ok, let path = r.path {
            shots = Screenshots.history(dataDir: dataDir)
            message = "Saved: " + (path as NSString).lastPathComponent
        } else {
            errorMessage = r.note
        }
    }

    /// Changes where new shots are saved. Existing shots stay where they are.
    func setShotFolder(_ path: String) {
        shotFolder = path
        UserDefaults.standard.set(path, forKey: AppModel.shotFolderKey)
    }

    func revealShotFolderInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: shotFolder)])
    }

    func revealShotInFinder(_ shot: Shot) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: shot.path)])
    }

    // MARK: triage — "Something's wrong"

    /// "Was I hacked?" — the read-only checkup plus the plain-word verdict for
    /// the question the user is actually asking. Sets the same fields a plain
    /// checkup does, so every other screen stays in sync.
    func runTriage() async {
        guard !busy else { return }
        guard consent.allowsReading else { showAnalysisConsent = true; return }
        guard let device = currentDevice else { errorMessage = "No phone is connected."; return }
        guard device.state == .ready else { errorMessage = "Accept the USB-debugging prompt on the phone, then try again."; return }
        busy = true
        progress = "Starting…"
        defer { busy = false }
        let r = await Engine.triage(adb: Adb(), device: device, symptom: triageSymptom, dataDir: dataDir,
                                    progress: { text in DispatchQueue.main.async { self.progress = text } })
        checkup = r.checkup
        diff = r.diff
        reportPath = r.reportPath
        triage = r.checkup.triage
        triageSessionID = r.sessionDir.map { ($0 as NSString).lastPathComponent }
        triageDifferential = nil
        triageShotPath = nil
        rebuildPlan()
        refreshIssues()
        refreshDebloatHistory()
        message = r.checkup.triage?.headline
    }

    /// One picture while the phone shows the problem — the differential step of
    /// triage. Same deliberate press as every shot; linked to the triage session.
    func captureForTriage() async {
        guard !busy else { return }
        guard shotsAllowed else { showScreenshotsConsent = true; return }
        guard let device = currentDevice else { errorMessage = "No phone is connected."; return }
        guard device.state == .ready else { errorMessage = "Accept the USB-debugging prompt on the phone, then try again."; return }
        busy = true
        progress = "Taking screenshot…"
        defer { busy = false }
        let r = await Screenshots.capture(adb: Adb(), device: device, folder: shotFolder,
                                          dataDir: dataDir, sessionID: triageSessionID)
        if r.ok, let path = r.path {
            shots = Screenshots.history(dataDir: dataDir)
            triageShotPath = path
            message = "Saved: " + (path as NSString).lastPathComponent
        } else {
            errorMessage = r.note
        }
    }

    /// Records the user's own comparison of the saved picture with the glass —
    /// the human judgment no model is asked to make here.
    func recordDifferential(_ answer: Triage.DifferentialAnswer) {
        guard let serial else { return }
        Triage.recordDifferential(serial: serial, dataDir: dataDir, sessionID: triageSessionID, answer: answer)
        triageDifferential = answer
        message = answer.interpretation
    }

    // MARK: - Wi-Fi QR Sharing

    /// User-initiated: loads saved Wi-Fi networks on this Mac so the user can
    /// confirm which network to share, then loads its Keychain password if available.
    func shareMacWifi() async {
        guard !busy else { return }
        wifiShareError = nil
        wifiPasswordCopied = false
        busy = true
        progress = "Reading saved Wi-Fi networks on this Mac…"
        defer { busy = false }

        let current = await MacWifi.currentNetworkName()
        let preferred = await MacWifi.preferredNetworks()
        var merged: [String] = []
        if let current { merged.append(current) }
        for n in preferred where !merged.contains(n) { merged.append(n) }
        wifiSavedNetworks = merged

        if let current {
            wifiMacName = current
            wifiSelectedSSID = current
            await loadPasswordAndShare(ssid: current)
        } else if let first = merged.first {
            wifiSelectedSSID = first
            wifiShowManualFallback = false
            wifiShareError = "Confirm which Wi-Fi network to send to your phone, then click Share Selected Network."
        } else {
            wifiShowManualFallback = true
            wifiShareError = "Could not find saved Wi-Fi networks on this Mac. Enter your Wi-Fi name and password below:"
        }
    }

    func loadPasswordAndShare(ssid: String, confirmedKeychain: Bool = false) async {
        let clean = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            wifiShowManualFallback = true
            return
        }
        // If already saved in Dr Robot's user Keychain, skip any prompt.
        if let saved = MacWifi.loadSavedPassword(ssid: clean) {
            applySharedWifi(ssid: clean, password: saved)
            return
        }
        // Explain why macOS will ask for the user's Mac password before triggering System Keychain.
        if !confirmedKeychain {
            pendingWifiKeychainSSID = clean
            return
        }
        wifiShareError = nil
        wifiPasswordCopied = false
        busy = true
        progress = "Waiting for Keychain permission for “\(clean)”…"
        defer { busy = false }

        guard let pw = await MacWifi.wifiPassword(ssid: clean) else {
            wifiShareSSID = clean
            wifiShowManualFallback = true
            wifiShareError = "Could not read the password for “\(clean)” from Keychain. Enter it below to generate the QR code:"
            return
        }
        applySharedWifi(ssid: clean, password: pw)
    }

    func applySharedWifi(ssid: String, password: String) {
        let cleanSSID = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSSID.isEmpty, !password.isEmpty else { return }
        MacWifi.savePassword(ssid: cleanSSID, password: password)
        wifiShareError = nil
        wifiShowManualFallback = false
        wifiShareSSID = cleanSSID
        wifiSharePassword = password
        wifiSharePasswordText = password
        wifiShareQRPayload = MacWifi.qrPayload(ssid: cleanSSID, password: password)
        copyWifiPasswordToPasteboard()
    }

    func forgetSavedWifi(ssid: String) {
        MacWifi.deleteSavedPassword(ssid: ssid)
        clearSharedWifi()
        message = "Forgot saved password for “\(ssid)”."
    }

    func openPhoneWifiToImport() async {
        guard !busy, let serial = selectedSerial, ready else {
            errorMessage = "Connect and authorize a phone over USB first."
            return
        }
        busy = true
        progress = "Opening Wi-Fi Settings on phone…"
        defer { busy = false }
        let res = await Wireless.openPhoneWifiForShare(adb: Adb(), serial: serial, dataDir: dataDir)
        if let ssid = res.ssid, !ssid.isEmpty {
            phoneImportedSSID = ssid
        }
        phoneWifiShareOpened = true
        if !res.opened {
            errorMessage = "Could not open Wi-Fi Settings automatically — open Settings → Wi-Fi on your phone."
        }
    }

    func saveAndJoinImportedWifi(ssid: String, password: String, joinNow: Bool) async {
        let cleanSSID = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSSID.isEmpty, !password.isEmpty else { return }
        MacWifi.savePassword(ssid: cleanSSID, password: password)
        if joinNow {
            busy = true
            progress = "Joining “\(cleanSSID)” on this Mac…"
            defer { busy = false }
            let res = await MacWifi.joinNetwork(ssid: cleanSSID, password: password)
            if res.ok {
                wifiMacName = cleanSSID
                message = res.note
            } else {
                errorMessage = res.note
            }
        } else {
            message = "Saved “\(cleanSSID)” to your login Keychain for future use."
        }
    }

    func copyWifiNameToPasteboard() {
        guard let ssid = wifiShareSSID, !ssid.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(ssid, forType: .string)
        message = "Copied Wi-Fi name “\(ssid)”"
    }

    func copyWifiPasswordToPasteboard() {
        guard let pw = wifiSharePassword, !pw.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(pw, forType: .string)
        wifiPasswordCopied = true
    }

    func openPhoneWifiSettings() async {
        guard !busy, let serial = selectedSerial, ready else { return }
        let ok = await Wireless.openWifiSettingsOnPhone(adb: Adb(), serial: serial)
        if ok {
            message = "Opened Wi-Fi Settings on the phone."
        } else {
            errorMessage = "Could not open Wi-Fi Settings on the phone."
        }
    }

    func openSystemUpdateOnPhone() async {
        guard !busy, let serial = selectedSerial, ready else { return }
        let ok = await Wireless.openSystemUpdateOnPhone(adb: Adb(), serial: serial, dataDir: dataDir)
        if ok {
            message = "Opened System Update on the phone — tap Download & install there to apply pending updates."
        } else {
            errorMessage = "Could not open System Update automatically. Open Settings → System → System update on the phone."
        }
    }

    func openSecuritySettingsOnPhone() async {
        guard !busy, let serial = selectedSerial, ready else { return }
        let ok = await Wireless.openSecuritySettingsOnPhone(adb: Adb(), serial: serial, dataDir: dataDir)
        if ok {
            message = "Opened Security & Play System Update on the phone."
        } else {
            errorMessage = "Could not open Security Settings on the phone."
        }
    }

    func clearSharedWifi() {
        wifiSavedNetworks = []
        wifiSelectedSSID = ""
        wifiShareSSID = nil
        wifiSharePassword = nil
        wifiSharePasswordText = nil
        wifiShareQRPayload = nil
        wifiShareError = nil
        wifiShowManualFallback = false
        wifiPasswordCopied = false
    }

    /// Sends the in-memory Mac Wi-Fi credentials to a USB-ready phone.
    func joinPhoneToMacWifiOverUSB() async {
        guard !busy, let serial = selectedSerial, ready,
              let ssid = wifiShareSSID, let pw = wifiSharePassword else { return }
        busy = true
        progress = "Sending “\(ssid)” to phone over USB…"
        defer { busy = false }
        let o = await Wireless.joinMacWifiOverUSB(adb: Adb(), serial: serial, ssid: ssid, password: pw, dataDir: dataDir)
        if o.ok { message = o.note } else { errorMessage = o.note }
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
    func viewFullDiagnosis() {
        fullDiagnosisComplete = false
        section = .findings
    }
    func copySetupSteps() {
        let lines = selectedBrand.setupSteps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        let text = "How to turn on USB debugging (\(selectedBrand.rawValue)):\n\(lines)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        message = "Copied \(selectedBrand.rawValue) setup steps to clipboard."
    }

    // MARK: - Phone Storage Analyzer & Pruning

    func analyzePhoneStorage() async {
        guard !busy else { return }
        guard consent.allowsReading else { showAnalysisConsent = true; return }
        guard let serial = selectedSerial, ready else {
            errorMessage = "Connect and authorize a phone first."
            return
        }
        busy = true
        progress = "Scanning phone storage and largest files…"
        defer { busy = false }
        storageAnalysis = await StorageAnalyzer.analyze(adb: Adb(), serial: serial)
    }

    func clearCachesFromStorage() async {
        guard !busy, let serial = selectedSerial, ready else { return }
        guard consent.allowsModifying else { showModifyConsent = true; return }
        busy = true
        progress = "Clearing temporary app caches…"
        defer { busy = false }
        let res = await StorageAnalyzer.clearAppCaches(adb: Adb(), serial: serial, dataDir: dataDir)
        if res.ok {
            message = res.note
            storageAnalysis = await StorageAnalyzer.analyze(adb: Adb(), serial: serial)
        } else {
            errorMessage = res.note
        }
    }

    func prunePhoneFile(_ file: StorageFile, saveToMacFirst: Bool) async {
        guard !busy, let serial = selectedSerial, ready else { return }
        guard consent.allowsModifying else { showModifyConsent = true; return }

        var backupFolder: String? = nil
        if saveToMacFirst {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.prompt = "Save Here & Remove from Phone"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            backupFolder = url.path
        }

        busy = true
        progress = saveToMacFirst ? "Copying “\(file.name)” to Mac…" : "Removing “\(file.name)” from phone…"
        defer { busy = false }
        let res = await StorageAnalyzer.pruneFile(adb: Adb(), serial: serial, remotePath: file.path,
                                                saveToMacFolder: backupFolder, dataDir: dataDir)
        if res.ok {
            message = res.note
            storageAnalysis = await StorageAnalyzer.analyze(adb: Adb(), serial: serial)
        } else {
            errorMessage = res.note
        }
    }

    func movePhoneFileToSD(_ file: StorageFile, sdMountPath: String) async {
        guard !busy, let serial = selectedSerial, ready else { return }
        guard consent.allowsModifying else { showModifyConsent = true; return }
        busy = true
        progress = "Moving “\(file.name)” to SD card…"
        defer { busy = false }
        let res = await StorageAnalyzer.moveFileToSDCard(adb: Adb(), serial: serial, remotePath: file.path,
                                                         sdMountPath: sdMountPath, dataDir: dataDir)
        if res.ok {
            message = res.note
            storageAnalysis = await StorageAnalyzer.analyze(adb: Adb(), serial: serial)
        } else {
            errorMessage = res.note
        }
    }

    func openAppStorage(_ packageID: String) async {
        guard let serial = selectedSerial, ready else { return }
        let ok = await StorageAnalyzer.openAppStorageOnPhone(adb: Adb(), serial: serial, packageID: packageID)
        if !ok { errorMessage = "Could not open app storage settings on the phone." }
    }

    /// The phone's transport: the real adb when it exists.
    private func adbForPhone() -> Adb { Adb() }
}
