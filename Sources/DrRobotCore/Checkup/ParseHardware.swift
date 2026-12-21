import Foundation

/// Pure parsers for hardware, battery, storage and background-activity sources.
public enum ParseHardware {

    // MARK: battery (`dumpsys battery`)

    public static func battery(_ text: String) -> BatteryInfo? {
        var kv: [String: String] = [:]
        for line in lines(text) {
            guard let idx = line.firstIndex(of: ":") else { continue }
            let key = line[..<idx].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: idx)...].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty, !key.hasPrefix("current battery") { kv[key] = value }
        }
        guard kv["level"] != nil || kv["health"] != nil else { return nil }
        var b = BatteryInfo()
        b.level = kv["level"].flatMap { Int($0) }
        if let h = kv["health"] {
            if let code = Int(h) {
                b.healthCode = code
                b.health = BatteryInfo.healthName(code)
            } else {
                b.health = h.lowercased()
            }
        }
        if let s = kv["status"].flatMap({ Int($0) }) {
            b.status = [1: "unknown", 2: "charging", 3: "discharging", 4: "not charging", 5: "full"][s] ?? "code \(s)"
        }
        b.temperatureC = kv["temperature"].flatMap { Double($0) }.map { $0 / 10 }
        b.technology = kv["technology"]
        // Some builds (Samsung among them) report the cycle count; key names vary.
        for (k, v) in kv where k.contains("cycle") {
            if let n = Rx("(\\d+)").first(in: v).flatMap({ Int($0[1]) }) { b.cycleCount = n }
            else if let n = Int(v) { b.cycleCount = n }
        }
        return b
    }

    // MARK: thermal (`dumpsys thermalservice`)

    /// `Thermal Status: 0 = NOMINAL` → `"0 = NOMINAL"`.
    public static func thermal(_ text: String) -> String? {
        if let m = Rx("Thermal Status:\\s*(\\d+)\\s*=\\s*(\\w+)").first(in: text) { return "\(m[1]) = \(m[2])" }
        if let m = Rx("Thermal Status:\\s*(\\w+)").first(in: text) { return m[1] }
        return nil
    }

    public static func thermalIsNominal(_ status: String?) -> Bool {
        guard let s = status?.uppercased() else { return true }
        return s.contains("NOMINAL") || s.hasPrefix("0")
    }

    // MARK: storage (`df -k /data`)

    public static func storage(_ text: String) -> StorageInfo? {
        let l = lines(text)
        guard l.count >= 2 else { return nil }
        let header = l[0].lowercased()
        let unitlessIsKB = header.contains("1k-blocks") || !header.contains("size")
        let f = l[1].components(separatedBy: .whitespaces).filter { !$0.isEmpty }
        // Filesystem | blocks | Used | Available | Use% | Mounted on
        guard f.count >= 4, let used = parseSize(f[2], unitlessIsKB: unitlessIsKB),
              let avail = parseSize(f[3], unitlessIsKB: unitlessIsKB) else { return nil }
        return StorageInfo(totalBytes: used + avail, usedBytes: used, freeBytes: avail)
    }

    // MARK: power (`dumpsys batterystats`)

    /// The per-app lines of `Estimated power use (mAh)`:
    /// `  UID u0a131: 1587 fg: 954 (…) bg: 142 (…) fgs: 0.0387 (…) cached: 71.7 (…)`
    public static func powerUsers(_ text: String) -> [PowerUser] {
        var out: [PowerUser] = []
        var inSection = false
        for raw in text.components(separatedBy: .newlines) {
            let indent = raw.prefix(while: { $0 == " " }).count
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Estimated power use") { inSection = true; continue }
            guard inSection else { continue }
            if !line.isEmpty && indent < 2 { break }
            guard let m = Rx("^UID (\\w+): ([\\d.]+)(.*)$").first(in: line) else { continue }
            let rest = m[3]
            func part(_ key: String) -> Double? {
                Rx("(?:^|\\s)" + key + ": ([\\d.]+)").first(in: rest).flatMap { Double($0[1]) }
            }
            out.append(PowerUser(uidString: m[1], packageID: nil, mah: Double(m[2]) ?? 0,
                                 foregroundMah: part("fg"), backgroundMah: part("bg"),
                                 foregroundServiceMah: part("fgs")))
        }
        return out.sorted { $0.mah > $1.mah }
    }

    // MARK: alarms (`dumpsys alarm`)

    /// `Pending alarms per uid: [1000:7, u0a124:26, …]`
    public static func alarms(_ text: String) -> [AlarmStat] {
        var out: [AlarmStat] = []
        for m in Rx("(\\w+):(\\d+)").all(in: Rx("Pending alarms per uid: \\[(.*)\\]").first(in: text)?[1] ?? "") {
            if let n = Int(m[2]) { out.append(AlarmStat(uidString: m[1], packageID: nil, pending: n)) }
        }
        return out.sorted { $0.pending > $1.pending }
    }

    // MARK: jobs (`dumpsys jobscheduler`)

    /// Every `JOB #u0a70/1: 101df5d com.samsung.android…/…JobService` — counted
    /// once per job id, per app.
    public static func jobs(_ text: String) -> [JobStat] {
        var seen = Set<String>()
        var counts: [String: Int] = [:]
        for line in lines(text) where line.hasPrefix("JOB #") {
            guard let m = Rx("^JOB #(\\w+)/(-?\\d+): \\S+ (\\S+)").first(in: line) else { continue }
            if !seen.insert(m[1] + "/" + m[2]).inserted { continue }
            counts[m[1], default: 0] += 1
        }
        return counts.map { JobStat(uidString: $0.key, packageID: nil, registered: $0.value) }
            .sorted { $0.registered > $1.registered }
    }

    /// The package half of a job component, tolerating a `Namespace:` prefix:
    /// `DownloadManager:com.android.providers.downloads` → `com.android.providers.downloads`.
    public static func package(ofJobComponent token: String) -> String? {
        var t = token
        if let colon = t.firstIndex(of: ":"), t[t.index(after: colon)...].contains(".") {
            t = String(t[t.index(after: colon)...])
        }
        if let slash = t.firstIndex(of: "/") { t = String(t[..<slash]) }
        return Rx("^[A-Za-z][A-Za-z0-9_]*(?:\\.[A-Za-z0-9_]+)+$").test(t) ? t : nil
    }

    // MARK: connectivity (`dumpsys connectivity`)

    public static func defaultNetwork(_ text: String) -> String? {
        Rx("Active default network: (\\S+)").first(in: text)?[1]
    }

    // MARK: package details (`dumpsys package <pkg>`)

    public struct PackageDetails: Sendable, Equatable {
        public var versionName: String?
        public var targetSDK: Int?
        public var installer: String?
        public var firstInstall: String?
        public var lastUpdate: String?
        public var requested: [String] = []
        public var granted: [String] = []
        /// 0 default, 1 enabled, 2 disabled, 3 disabled by the user, 4 disabled until used.
        public var enabledState: Int?
        public var installedForUser: Bool?
        public var hidden: Bool?

        public init() {}
    }

    public static func packageDetails(_ text: String) -> PackageDetails {
        var d = PackageDetails()
        var section = ""
        for raw in text.components(separatedBy: .newlines) {
            let indent = raw.prefix(while: { $0 == " " }).count
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            if let m = Rx("^Package \\[\\S+\\](.*)$").first(in: line) {
                if let t = Rx("targetSdk=(\\d+)").first(in: m[1]) { d.targetSDK = Int(t[1]) }
                if let v = Rx("versionName=(\\S+)").first(in: m[1]) { d.versionName = v[1] }
                continue
            }
            if let m = Rx("^installerPackageName=(\\S+)$").first(in: line), m[1] != "null" { d.installer = m[1] }
            if let m = Rx("^firstInstallTime=(.+)$").first(in: line) { d.firstInstall = m[1] }
            if let m = Rx("^lastUpdateTime=(.+)$").first(in: line) { d.lastUpdate = m[1] }
            if let m = Rx("^User 0:(.*)$").first(in: line) {
                let f = m[1]
                if let e = Rx("(?:^|\\s)enabled=(\\d)").first(in: f) { d.enabledState = Int(e[1]) }
                if let i = Rx("(?:^|\\s)installed=(\\w+)").first(in: f) { d.installedForUser = i[1] == "true" }
                if let h = Rx("(?:^|\\s)hidden=(\\w+)").first(in: f) { d.hidden = h[1] == "true" }
            }

            switch indent {
            case 2:
                // Section headers sit at exactly two spaces.
                section = line.hasSuffix(":") ? String(line.dropLast()) : ""
            case 4...:
                switch section {
                case "requested permissions":
                    if line.hasPrefix("android.permission.") { d.requested.append(line) }
                case "install permissions":
                    // Normal permissions are granted at install time; they say what an app
                    // asked for, not what the user approved.
                    if let m = Rx("^(android\\.permission\\.\\S+?): granted=(\\w+)").first(in: line),
                       !d.requested.contains(m[1]) {
                        d.requested.append(m[1])
                    }
                case "runtime permissions", "runtime permissions and state":
                    if let m = Rx("^(android\\.permission\\.\\S+?): granted=(\\w+)").first(in: line) {
                        if !d.requested.contains(m[1]) { d.requested.append(m[1]) }
                        if m[2] == "true", !d.granted.contains(m[1]) { d.granted.append(m[1]) }
                    }
                default:
                    break
                }
            default:
                break
            }
        }
        return d
    }
}
