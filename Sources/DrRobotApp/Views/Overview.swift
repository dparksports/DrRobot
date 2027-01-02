import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import DrRobotCore

struct OverviewView: View {
    @EnvironmentObject var model: AppModel
    @PlainState private var showSpecs = false
    @PlainState private var confirmSystemUpdate = false

    var body: some View {
        Page("Overview") {
            if model.busy {
                ScanningDoctorCard(progress: model.progress)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
            if !model.adbAvailable || model.currentDevice == nil || !model.ready {
                SetupView()
                WifiCard()
                macFilesPointer
            }
            if let c = model.checkup {
                healthHeroCard(c)
                vitalsGridCard(c)
                securityUpdateCard(c)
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
                        HStack(spacing: 12) {
                            Button {
                                Task { await model.checkup(full: false) }
                            } label: {
                                Label("Quick check", systemImage: "play.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)

                            Button {
                                Task { await model.checkup(full: true) }
                            } label: {
                                Label("Full diagnosis", systemImage: "stethoscope")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                        }
                        .padding(.top, 4)
                    }
                }
            }
        }
        .alert("Open System Update on your phone?", isPresented: $confirmSystemUpdate) {
            Button("Cancel", role: .cancel) {}
            Button("Open Update Screen") {
                Task { await model.openSystemUpdateOnPhone() }
            }
        } message: {
            Text("Dr Robot will open the phone's official System Update screen so you can confirm and install any pending Android or security updates. Keep the phone plugged in and on Wi-Fi.")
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

    func securityUpdateCard(_ c: Checkup) -> some View {
        let patch = c.device.securityPatch.isEmpty ? "Unknown" : c.device.securityPatch
        let storageOK = (c.storage?.freeBytes ?? 0) >= 3_000_000_000
        let batteryOK = (c.battery?.level ?? 100) >= 30

        return Card(title: "Security update", bookmarkAccent: Theme.slateLow) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Current security patch: \(patch)")
                    .font(.headline)
                    .foregroundStyle(Theme.paperInk)

                HStack(spacing: 16) {
                    Label(storageOK ? "Storage ready" : "Low storage (<3 GB free)",
                          systemImage: storageOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(storageOK ? Theme.tealHealthy : Theme.amberWarning)

                    Label(batteryOK ? "Battery ready" : "Low battery (<30%)",
                          systemImage: batteryOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(batteryOK ? Theme.tealHealthy : Theme.amberWarning)
                }

                HStack(spacing: 10) {
                    Button {
                        confirmSystemUpdate = true
                    } label: {
                        Label("Apply Pending Security Updates…", systemImage: "arrow.down.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.busy || !model.ready)

                    Button("Play System Update") {
                        Task { await model.openSecuritySettingsOnPhone() }
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.busy || !model.ready)
                }
            }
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
                     detail: usbConnectionHint)

            if !model.ready {
                brandGuideBox
            }

            Divider()
            SetupRow(done: model.ready,
                     title: "USB debugging switched on and allowed",
                     detail: model.devices.contains(where: { $0.state == .unauthorized })
                        ? "Phone detected! Unlock your phone and tap “Allow” on the USB debugging popup."
                        : "Follow the 3 steps above, then Dr Robot will connect automatically.",
                     action: ("Check again", { Task { await model.checkup(full: false) } }))
        }
    }

    private var usbConnectionHint: String {
        if model.devices.contains(where: { $0.state == .unauthorized }) {
            return "Phone is plugged in — unlock it and tap “Allow” on the USB debugging prompt."
        }
        if let usbName = model.usbDetectedName {
            return "Detected \(usbName) on USB, but USB debugging is OFF (or Samsung Auto Blocker is blocking USB data)."
        }
        if model.devices.isEmpty {
            return "No Android phone detected on USB yet. If plugged in, try another port or cable (some cables are charge-only)."
        }
        return "Phone connected."
    }

    private var brandGuideBox: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Phone brand", selection: $model.selectedBrand) {
                ForEach(Adb.AndroidBrand.allCases) { b in
                    Text(b.rawValue).tag(b)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            ForEach(Array(model.selectedBrand.setupSteps.enumerated()), id: \.offset) { i, step in
                HStack(alignment: .top, spacing: 8) {
                    Text("\(i + 1).")
                        .font(.callout.weight(.bold))
                        .foregroundStyle(Theme.coralAccent)
                    Text(step)
                        .font(.callout)
                        .foregroundStyle(Theme.paperInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 10) {
                Button("Copy 3-step guide") { model.copySetupSteps() }
                    .buttonStyle(.bordered)
                Button("Or connect over Wi-Fi →") { model.section = .wifi }
                    .buttonStyle(.bordered)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.paperWell.opacity(0.65)))
    }
}

/// The no-cable option: pair the phone over the same Wi-Fi this Mac is on.
/// The code always comes off the phone's own screen — nobody pairs from a
/// distance — and the honest note about switching wireless debugging off is
/// part of the card: it is exactly the state finding D10 watches for.
struct WifiCard: View {
    @EnvironmentObject var model: AppModel
    @PlainState private var code = ""
    @PlainState private var manualAddr = ""
    /// Which pairing offer is chosen, when the network shows several.
    @PlainState private var pickedAddr: String = ""
    @PlainState private var fallbackSSID: String = ""
    @PlainState private var fallbackPassword: String = ""
    @PlainState private var showPlainPassword = false

    var body: some View {
        Card(title: "Connect over Wi-Fi — no cable", bookmarkAccent: Theme.tealHealthy) {
            HStack(spacing: 12) {
                Button("Find phones on this network…") {
                    Task { await model.searchWifi() }
                }
                .disabled(model.busy || !model.adbAvailable)

                Button {
                    Task { await model.shareMacWifi() }
                } label: {
                    Label("Join This Mac's Wi-Fi…", systemImage: "qrcode")
                }
                .disabled(model.busy)
                .help("Show a QR code so your Android phone can join this Mac's Wi-Fi network (asks Keychain once)")
            }

            if let name = model.wifiMacName {
                Text("This Mac is on “\(name)”")
                    .font(.callout).foregroundStyle(Theme.paperSecondaryInk)
            }

            if !model.wifiSavedNetworks.isEmpty {
                networkSelectorView
            }

            if let err = model.wifiShareError {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(Theme.amberWarning)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if model.wifiShowManualFallback {
                manualWifiShareForm
            }

            if let qrPayload = model.wifiShareQRPayload, let ssid = model.wifiShareSSID {
                sharedWifiQRView(ssid: ssid, payload: qrPayload)
            }

            if !model.adbAvailable {
                Text("Install Google's platform-tools above first — Wi-Fi pairing goes through it too.")
                    .font(.callout).foregroundStyle(Theme.paperSecondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            } else if model.wifiSearched {
                searchResult
            }

            Text("Pairing authorizes this Mac the same way tapping “Allow” on the USB prompt does — the code always comes off the phone's own screen, so nobody pairs from a distance. One honest note: wireless debugging left on is what finding D10 watches for. When you are done: Settings → Developer options → Wireless debugging → off.")
                .font(.caption).foregroundStyle(Theme.paperSecondaryInk)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    var networkSelectorView: some View {
        HStack(spacing: 10) {
            Picker("Wi-Fi network", selection: $model.wifiSelectedSSID) {
                ForEach(model.wifiSavedNetworks, id: \.self) { ssid in
                    Text(ssid == model.wifiMacName ? "\(ssid) (current)" : ssid).tag(ssid)
                }
                Text("Other network…").tag("__other__")
            }
            .frame(maxWidth: 280)

            Button("Share Selected Network") {
                if model.wifiSelectedSSID == "__other__" {
                    model.wifiShowManualFallback = true
                    model.wifiShareError = nil
                } else {
                    Task { await model.loadPasswordAndShare(ssid: model.wifiSelectedSSID) }
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.busy || model.wifiSelectedSSID.isEmpty)
        }
    }

    var manualWifiShareForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                TextField("Wi-Fi name (SSID)", text: Binding(
                    get: { fallbackSSID.isEmpty ? (model.wifiShareSSID ?? "") : fallbackSSID },
                    set: { fallbackSSID = $0 }
                ))
                .frame(maxWidth: 200)

                SecureField("Wi-Fi password", text: $fallbackPassword)
                    .frame(maxWidth: 200)

                Button("Generate QR & Copy") {
                    let ssid = fallbackSSID.isEmpty ? (model.wifiShareSSID ?? "") : fallbackSSID
                    model.applySharedWifi(ssid: ssid, password: fallbackPassword)
                }
                .buttonStyle(.borderedProminent)
                .disabled((fallbackSSID.isEmpty && (model.wifiShareSSID ?? "").isEmpty) || fallbackPassword.isEmpty)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.paperWell.opacity(0.65)))
    }

    func sharedWifiQRView(ssid: String, payload: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            if let img = makeQRImage(payload) {
                Image(nsImage: img)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 164, height: 164)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(.white))
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Join “\(ssid)”")
                    .font(.headline)
                Text("Scan this QR code with Camera or Settings → Wi-Fi → Add network (QR icon). On low-end phones without QR scanning, use Send via USB or type the details below:")
                    .font(.callout)
                    .foregroundStyle(Theme.paperSecondaryInk)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("Network: \(ssid)")
                            .font(.callout.weight(.semibold))
                            .textSelection(.enabled)
                        Button("Copy Name") { model.copyWifiNameToPasteboard() }
                            .controlSize(.small)
                    }
                    if let pw = model.wifiSharePasswordText {
                        HStack(spacing: 8) {
                            Text("Password: \(showPlainPassword ? pw : String(repeating: "•", count: min(14, max(8, pw.count))))")
                                .font(.callout.monospaced())
                                .textSelection(.enabled)
                            Button(showPlainPassword ? "Hide" : "Show") { showPlainPassword.toggle() }
                                .controlSize(.small)
                        }
                    }
                }

                if model.wifiPasswordCopied {
                    Label("Password copied to clipboard — ready to paste.", systemImage: "doc.on.clipboard.fill")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(Theme.tealHealthy)
                }

                HStack(spacing: 8) {
                    if model.ready {
                        Button("Send via USB") {
                            Task { await model.joinPhoneToMacWifiOverUSB() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.busy)

                        Button("Open Wi-Fi Settings") {
                            Task { await model.openPhoneWifiSettings() }
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.busy)
                    }
                    Button("Copy Password") { model.copyWifiPasswordToPasteboard() }
                        .buttonStyle(.bordered)
                    Button("Hide") {
                        showPlainPassword = false
                        model.clearSharedWifi()
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.paperWell.opacity(0.65)))
    }

    private func makeQRImage(_ string: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "H"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let rep = NSCIImageRep(ciImage: scaled)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }

    @ViewBuilder var searchResult: some View {
        if !model.wifiMDNSWorking {
            manualPairing
            Text("This network hides new devices — some Wi-Fis, VPNs and guest networks block discovery. Pair by hand: the phone's pairing screen shows an address like 192.168.1.42:37123 — type it and the code below.")
                .font(.callout).foregroundStyle(Theme.paperSecondaryInk)
                .fixedSize(horizontal: false, vertical: true)
        } else if model.wifiPairing.isEmpty && model.wifiConnectable.isEmpty {
            Text("No phone is showing itself on this network. On the phone: Settings → Developer options → Wireless debugging → Pair device with pairing code — and check it is on the same Wi-Fi as this Mac (guest networks and hotspots usually block this). Or type the address by hand:")
                .font(.callout).foregroundStyle(Theme.paperSecondaryInk)
                .fixedSize(horizontal: false, vertical: true)
            manualPairing
        } else {
            discoveredPairing
            if !model.wifiConnectable.isEmpty {
                ForEach(model.wifiConnectable) { s in
                    HStack(spacing: 12) {
                        Image(systemName: "wifi").foregroundStyle(Theme.tealHealthy)
                        Text("\(s.addr) — paired earlier, ready to connect").font(.callout)
                        Spacer()
                        Button("Connect") {
                            Task { await model.connectWifi(addr: s.addr) }
                        }
                        .disabled(model.busy)
                    }
                }
            }
        }
    }

    /// One or several pairing offers: the six-digit code field, with a picker
    /// when the network cannot decide for us.
    var discoveredPairing: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Waiting to be paired. Open Wireless debugging → Pair device with pairing code on the phone, and type its six digits:")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 12) {
                TextField("123456", text: $code)
                    .frame(width: 90)
                    .monospacedDigit()
                if model.wifiPairing.count > 1 {
                    Picker("Phone", selection: $pickedAddr) {
                        Text("Choose a phone…").tag("")
                        ForEach(model.wifiPairing) { s in
                            Text(s.addr).tag(s.addr)
                        }
                    }
                    .frame(maxWidth: 260)
                }
                Button("Pair & connect") {
                    let addr = model.wifiPairing.count == 1 ? model.wifiPairing[0].addr : (pickedAddr.isEmpty ? nil : pickedAddr)
                    Task { await model.pairWifi(code: code, addr: addr) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.busy || code.trimmingCharacters(in: .whitespaces).count < 6
                          || (model.wifiPairing.count > 1 && pickedAddr.isEmpty))
            }
        }
    }

    /// Discovery is off the table — the address and code both come from the
    /// phone's pairing screen, typed here.
    var manualPairing: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                TextField("192.168.1.42:37123", text: $manualAddr)
                    .frame(maxWidth: 220)
                TextField("123456", text: $code)
                    .frame(width: 90)
                    .monospacedDigit()
                Button("Pair & connect") {
                    Task { await model.pairWifi(code: code, addr: manualAddr) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.busy || manualAddr.isEmpty || code.trimmingCharacters(in: .whitespaces).count < 6)
            }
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
