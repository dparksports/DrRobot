import Foundation

/// Runs one checkup: every read-only source, parsed into a `Checkup`.
/// Nothing here writes to the phone.
public enum Collector {

    public struct Source: Sendable {
        public let name: String
        public let cmd: [String]
        public let timeout: TimeInterval
        let fullOnly: Bool

        init(_ name: String, _ cmd: [String], timeout: TimeInterval = 60, fullOnly: Bool = false) {
            self.name = name
            self.cmd = cmd
            self.timeout = timeout
            self.fullOnly = fullOnly
        }
    }

    /// `settings get <namespace> <key>` — an allow-list, never a dump of every setting.
    public static let settingKeys: [(namespace: String, key: String, fullOnly: Bool)] = [
        (namespace: "secure", key: "enabled_accessibility_services", fullOnly: false),
        (namespace: "secure", key: "accessibility_enabled", fullOnly: false),
        (namespace: "secure", key: "enabled_notification_listeners", fullOnly: false),
        (namespace: "global", key: "package_verifier_enable", fullOnly: false),
        (namespace: "global", key: "verifier_verify_adb_installs", fullOnly: false),
        (namespace: "global", key: "package_verifier_user_consent", fullOnly: false),
        (namespace: "global", key: "adb_enabled", fullOnly: false),
        (namespace: "global", key: "adb_wifi_enabled", fullOnly: false),
        (namespace: "global", key: "airplane_mode_on", fullOnly: false),
        (namespace: "global", key: "private_dns_mode", fullOnly: true),
        (namespace: "global", key: "low_power", fullOnly: true),
    ]

    /// The quick checkup: security posture, battery, memory, storage, crashes.
    static let baseSources: [Source] = [
        Source("packages", ["pm", "list", "packages", "-f", "-i", "-U"], timeout: 120),
        Source("system_packages", ["pm", "list", "packages", "-s"]),
        Source("third_party", ["pm", "list", "packages", "-3"]),
        Source("disabled", ["pm", "list", "packages", "-d"]),
        Source("launcher", ["cmd", "package", "query-activities", "--brief",
                            "-a", "android.intent.action.MAIN", "-c", "android.intent.category.LAUNCHER"]),
        Source("device_policy", ["dumpsys", "device_policy"]),
        Source("overlay_ops", ["cmd", "appops", "query-op", "SYSTEM_ALERT_WINDOW", "allow"]),
        Source("install_ops", ["cmd", "appops", "query-op", "REQUEST_INSTALL_PACKAGES", "allow"]),
        Source("background_ops", ["cmd", "appops", "query-op", "RUN_ANY_IN_BACKGROUND", "ignore"]),
        Source("battery", ["dumpsys", "battery"], timeout: 30),
        Source("thermal", ["dumpsys", "thermalservice"], timeout: 30),
        Source("meminfo", ["cat", "/proc/meminfo"], timeout: 30),
        Source("meminfo_dump", ["dumpsys", "meminfo"], timeout: 120),
        Source("storage", ["df", "-k", "/data"], timeout: 30),
        Source("dropbox", ["dumpsys", "dropbox"]),
        Source("logcat_crash", ["logcat", "-b", "crash", "-d", "-v", "threadtime"], timeout: 90),
    ]

    /// The full checkup adds background-activity and network sources (larger, slower).
    static let fullSources: [Source] = [
        Source("batterystats", ["dumpsys", "batterystats"], timeout: 240, fullOnly: true),
        Source("alarms", ["dumpsys", "alarm"], timeout: 120, fullOnly: true),
        Source("jobs", ["dumpsys", "jobscheduler"], timeout: 120, fullOnly: true),
        Source("connectivity", ["dumpsys", "connectivity"], fullOnly: true),
        Source("vpn", ["dumpsys", "vpn_management"], timeout: 30, fullOnly: true),
        Source("pm_help", ["pm", "help"], timeout: 30, fullOnly: true),
    ]

    public static func sources(full: Bool) -> [Source] { baseSources + (full ? fullSources : []) }

    public static func run(adb: Adb, device: AndroidDevice, full: Bool = false,
                           progress: @escaping (String) -> Void = { _ in }) async -> Checkup {
        let started = Date()
        progress("Reading device information…")
        let dev = await adb.deviceInfo(device)
        var c = Checkup(device: dev, full: full, startedAt: started)
        guard dev.state == .ready else {
            c.warnings.append(dev.state == .unauthorized
                ? "The phone is waiting for you to accept the USB-debugging prompt — nothing could be read."
                : "The phone is \(dev.state.rawValue) — nothing could be read.")
            return c
        }
        let serial = dev.serial

        for s in sources(full: full) {
            progress("Reading \(s.name)…")
            let r = await adb.capture(serial, s.cmd, timeout: s.timeout)
            c.raw[s.name] = r.text
            c.sourceSizes[s.name] = r.text.utf8.count
            if !r.ok {
                c.missingSources.append(s.name)
                if let n = r.note { c.warnings.append("\(s.name): \(n)") }
            }
        }

        for k in settingKeys where full || !k.fullOnly {
            let name = "setting_\(k.namespace)_\(k.key)"
            let r = await adb.capture(serial, ["settings", "get", k.namespace, k.key], timeout: 20)
            c.raw[name] = r.text
            c.settings["\(k.namespace)/\(k.key)"] = r.ok ? trim(r.text) : "null"
            if !r.ok { c.missingSources.append(name) }
        }

        parsePackages(&c)

        progress("Reading app details…")
        let users = c.userPackages.filter { $0.enabled }
        for pkg in users {
            let r = await adb.capture(serial, ["dumpsys", "package", pkg.packageID], timeout: 60)
            c.raw["pkg_" + pkg.packageID] = r.text
            if !r.ok { continue }
            let d = ParseHardware.packageDetails(r.text)
            guard let i = c.packages.firstIndex(where: { $0.packageID == pkg.packageID }) else { continue }
            c.packages[i].versionName = d.versionName ?? pkg.versionName
            c.packages[i].targetSDK = d.targetSDK
            c.packages[i].installer = pkg.installer ?? d.installer
            c.packages[i].requestedPermissions = d.requested
            c.packages[i].grantedPermissions = d.granted
            c.packages[i].firstInstall = d.firstInstall
            c.packages[i].lastUpdate = d.lastUpdate
        }
        // Core packages that are turned off: only the "disabled by the user" state is a problem
        // worth flagging, and only `dumpsys package` tells the states apart.
        for pkg in c.packages.filter({ !$0.enabled && BloatProfile.neverTouch.contains($0.packageID) }) {
            let r = await adb.capture(serial, ["dumpsys", "package", pkg.packageID], timeout: 60)
            guard r.ok, let i = c.packages.firstIndex(where: { $0.packageID == pkg.packageID }) else { continue }
            c.packages[i].enabledState = ParseHardware.packageDetails(r.text).enabledState
        }

        progress("Analyzing…")
        parse(&c)
        c.durationSeconds = Date().timeIntervalSince(started)
        return c
    }

    // MARK: parsing

    static func parsePackages(_ c: inout Checkup) {
        let installed = Adb.parsePackages(c.raw["packages"] ?? "")
        let systemIDs = Set(Adb.parsePackageIDs(c.raw["system_packages"] ?? ""))
        let thirdIDs = Set(Adb.parsePackageIDs(c.raw["third_party"] ?? ""))
        let disabledIDs = Set(Adb.parsePackageIDs(c.raw["disabled"] ?? ""))
        let launcher = Adb.parseLauncherComponents(c.raw["launcher"] ?? "")
        c.launcherPackages = launcher

        c.packages = installed.map { p in
            var p = p
            if systemIDs.contains(p.packageID) { p.system = true }
            else if thirdIDs.contains(p.packageID) { p.system = false }
            p.enabled = !disabledIDs.contains(p.packageID)
            p.hasLauncher = launcher.contains(p.packageID)
            p.profile = BloatProfile.entry(for: p.packageID)
            return p
        }
    }

    static func parse(_ c: inout Checkup) {
        func raw(_ name: String) -> String { c.raw[name] ?? "" }

        let policy = ParseSecurity.devicePolicy(raw("device_policy"))
        c.admins = policy.admins
        c.deviceOwner = policy.deviceOwner
        c.profileOwner = policy.profileOwner

        c.accessibilityServices = ParseSecurity.components(c.settings["secure/enabled_accessibility_services"] ?? "null")
        c.accessibilityEnabled = ParseSecurity.isOn(c.settings["secure/accessibility_enabled"])
        c.notificationListeners = ParseSecurity.components(c.settings["secure/enabled_notification_listeners"] ?? "null")
        c.overlayAllowed = ParseSecurity.packageList(raw("overlay_ops"))
        c.installAllowed = ParseSecurity.packageList(raw("install_ops"))
        c.backgroundRestricted = ParseSecurity.packageList(raw("background_ops"))

        c.battery = ParseHardware.battery(raw("battery"))
        c.thermalStatus = ParseHardware.thermal(raw("thermal"))
        c.memory = Adb.parseMeminfo(raw("meminfo"))
        c.rssByProcess = Adb.parseMeminfoRSS(raw("meminfo_dump"))
        c.storage = ParseHardware.storage(raw("storage"))
        c.supportsCacheClear = c.full ? raw("pm_help").contains("--cache-only") : c.supportsCacheClear

        let box = ParseSecurity.dropbox(raw("dropbox"))
        c.anrCount = box.byTag.filter { $0.key.contains("anr") }.values.reduce(0, +)
        c.crashes = ParseSecurity.crashes(raw("logcat_crash"))

        if c.full {
            c.powerUsers = ParseHardware.powerUsers(raw("batterystats"))
            c.alarms = ParseHardware.alarms(raw("alarms"))
            let jobs = ParseHardware.jobs(raw("jobs"))
            // Component names on the job line beat uid mapping — use them when present.
            var components: [String: String] = [:]
            for line in lines(raw("jobs")) where line.hasPrefix("JOB #") {
                guard let m = Rx("^JOB #(\\w+)/(-?\\d+): \\S+ (\\S+)").first(in: line),
                      let pkg = ParseHardware.package(ofJobComponent: m[3]) else { continue }
                components[m[1], default: pkg] = pkg
            }
            c.jobs = jobs.map { JobStat(uidString: $0.uidString, packageID: components[$0.uidString], registered: $0.registered) }
            let vpn = ParseSecurity.vpn(c.missingSources.contains("vpn") ? nil : raw("vpn"),
                                        connectivity: raw("connectivity"))
            c.vpnPackage = vpn.package
        }

        // uid → package, for the sources that only speak in uids.
        var byUID: [String: String] = [:]
        for p in c.packages {
            guard let uid = p.uid else { continue }
            let key = Adb.uidString(uid)
            if byUID[key] == nil || !p.system { byUID[key] = p.packageID }
        }
        c.powerUsers = c.powerUsers.map { var u = $0; u.packageID = byUID[u.uidString]; return u }
        c.alarms = c.alarms.map { var a = $0; a.packageID = byUID[a.uidString]; return a }
        c.jobs = c.jobs.map { var j = $0; if j.packageID == nil { j.packageID = byUID[j.uidString] }; return j }

        // Join per-process RSS → packages (process name ≙ package; sandboxed
        // processes carry the package before the first ':').
        for i in c.packages.indices {
            let id = c.packages[i].packageID
            if let kb = c.rssByProcess[id] {
                c.packages[i].memoryKB = kb
            } else if let prefix = c.rssByProcess.first(where: { $0.key.hasPrefix(id + ":") })?.value {
                c.packages[i].memoryKB = prefix
            }
        }
        if c.device.totalRAMKB == 0, c.memory.totalKB > 0 { c.device.totalRAMKB = c.memory.totalKB }
    }
}
