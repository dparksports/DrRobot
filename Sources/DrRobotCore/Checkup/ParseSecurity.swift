import Foundation

/// Pure parsers for security-relevant sources. Each takes raw text and never
/// throws; unrecognized output yields empty results (which yields no finding).
public enum ParseSecurity {

    // MARK: device policy (`dumpsys device_policy`)

    public static func devicePolicy(_ text: String) -> (admins: [DeviceAdmin], deviceOwner: String?, profileOwner: String?) {
        var admins: [DeviceAdmin] = []
        var current: DeviceAdmin?
        var collectingPolicies = false
        var inUser0 = false

        let rawLines = text.components(separatedBy: .newlines)
        for raw in rawLines {
            let indent = raw.prefix(while: { $0 == " " }).count
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }

            // Only the personal space's admins matter; work-profile admins sit under another heading.
            if indent == 2, line.hasPrefix("Enabled Device Admins") {
                if let c = current { admins.append(c) }
                current = nil
                collectingPolicies = false
                inUser0 = line.contains("(User 0") || line.contains("(user 0")
                continue
            }
            // A new admin: `    com.samsung.android.kgclient/.agent.KGDeviceAdminReceiver:`
            if indent == 4, inUser0, let m = Rx("^([A-Za-z0-9_.]+)/\\S*:$").first(in: line) {
                if let c = current { admins.append(c) }
                current = DeviceAdmin(component: String(m[0].dropLast()), packageID: m[1])
                collectingPolicies = false
                continue
            }
            guard current != nil else { continue }
            if let m = Rx("^uid=(\\d+)").first(in: line) { current?.uid = Int(m[1]) }
            if line == "policies:" { collectingPolicies = true; continue }
            if collectingPolicies {
                if Rx("^[a-z][a-z-]+(, [a-z-]+)*$").test(line) {
                    current?.policies += line.components(separatedBy: ", ")
                } else {
                    collectingPolicies = false
                }
            }
        }
        if let c = current { admins.append(c) }
        admins = admins.filter { !$0.packageID.isEmpty }

        // Owners: an `admin=ComponentInfo{pkg/…}` under a Device/Profile Owner heading.
        var deviceOwner: String? = nil
        if let m = Rx("Device Owner:[\\s\\S]{0,600}?admin=ComponentInfo\\{([^/}]+)").first(in: text) {
            deviceOwner = m[1]
        } else if let m = Rx("Device Owner Type: (\\d+)").first(in: text), m[1] != "-1" {
            deviceOwner = "unknown (type \(m[1]))"
        }
        var profileOwner: String? = nil
        if let m = Rx("Profile Owner[\\s\\S]{0,600}?admin=ComponentInfo\\{([^/}]+)").first(in: text) {
            profileOwner = m[1]
        } else if let m = Rx("Has PO:[ \\t]*(\\S.*)$").first(in: text) {
            profileOwner = m[1]
        }
        return (admins, deviceOwner, profileOwner)
    }

    // MARK: component lists from settings

    /// `settings get secure enabled_accessibility_services` → `null`, or a
    /// colon-separated list of flattened components.
    public static func components(_ text: String) -> [String] {
        text.components(separatedBy: ":").map { trim($0) }
            .filter { !$0.isEmpty && $0 != "null" && $0.contains("/") }
    }

    /// The package half of a flattened component: `com.foo/.Service` → `com.foo`.
    public static func package(ofComponent c: String) -> String {
        guard let slash = c.firstIndex(of: "/") else { return c }
        return String(c[..<slash])
    }

    /// `settings get …` → is this "on"? (`1`, `true`.)
    public static func isOn(_ value: String?) -> Bool {
        guard let v = value?.lowercased() else { return false }
        return v == "1" || v == "true"
    }

    /// `settings get …` → is this explicitly "off"? (`0`, `false` — not "null".)
    public static func isOff(_ value: String?) -> Bool {
        guard let v = value?.lowercased() else { return false }
        return v == "0" || v == "false"
    }

    // MARK: app-ops (`cmd appops query-op <OP> <mode>`)

    /// Every package-like token at the start of a line, de-duplicated.
    public static func packageList(_ text: String) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for line in lines(text) {
            guard let m = Rx("^([A-Za-z][A-Za-z0-9_]*(?:\\.[A-Za-z0-9_]+)+)").first(in: line) else { continue }
            if seen.insert(m[1]).inserted { out.append(m[1]) }
        }
        return out
    }

    /// `cmd appops get <pkg> <OP>` → the op's current mode, when it is stated.
    public static func appOpMode(_ text: String, op: String) -> String? {
        if let m = Rx("(?:^|\\n)\\s*" + Rx.escape(op) + ": (\\w+)").first(in: text) { return m[1] }
        if let m = Rx("Uid mode: (\\w+)").first(in: text) { return m[1] }
        if let m = Rx("Default mode: (\\w+)").first(in: text) { return m[1] }
        return nil
    }

    // MARK: drop box (`dumpsys dropbox`)

    public struct Dropbox: Sendable, Equatable {
        public struct Entry: Sendable, Equatable {
            public var date: String
            public var tag: String
        }
        public var total = 0
        public var byTag: [String: Int] = [:]
        public var recent: [Entry] = []
    }

    public static func dropbox(_ text: String) -> Dropbox {
        var d = Dropbox()
        for line in lines(text) {
            guard let m = Rx("^(\\d{4}-\\d{2}-\\d{2} \\d{2}:\\d{2}:\\d{2}) (\\S+)(.*)$").first(in: line) else { continue }
            d.total += 1
            d.byTag[m[2], default: 0] += 1
            if d.recent.count < 40 { d.recent.append(Dropbox.Entry(date: m[1], tag: m[2])) }
        }
        return d
    }

    // MARK: crash buffer (`logcat -b crash -d`)

    /// Counts crashes per process: Java crashes from the `FATAL EXCEPTION` /
    /// `Process: <pkg>` pair, native ones from the `>>> pkg <<<` tombstone header.
    public static func crashes(_ text: String) -> [CrashStat] {
        var java: [String: Int] = [:]
        var native: [String: Int] = [:]
        var awaitingProcess = false
        for line in lines(text) {
            if line.contains("FATAL EXCEPTION") { awaitingProcess = true; continue }
            if awaitingProcess, let m = Rx("Process: ([A-Za-z0-9_.]+)").first(in: line) {
                java[m[1], default: 0] += 1
                awaitingProcess = false
                continue
            }
            if let m = Rx(">>> ([A-Za-z0-9_.]+) <<<").first(in: line) {
                native[m[1], default: 0] += 1
            }
        }
        var out: [String: CrashStat] = [:]
        for (pkg, n) in java { out[pkg, default: CrashStat(packageID: pkg)].javaCrashes = n }
        for (pkg, n) in native { out[pkg, default: CrashStat(packageID: pkg)].nativeCrashes = n }
        return out.values.sorted { $0.total > $1.total }
    }

    // MARK: VPN

    /// `dumpsys vpn_management` names the current VPN app; `dumpsys connectivity`
    /// only reveals a tun interface.
    public static func vpn(_ vpnManagement: String?, connectivity: String?) -> (package: String?, tunInterface: String?) {
        var pkg: String? = nil
        if let v = vpnManagement, let m = Rx("mPackage=([A-Za-z0-9_.]+)").first(in: v) { pkg = m[1] }
        var tun: String? = nil
        for text in [vpnManagement, connectivity].compactMap({ $0 }) {
            if let m = Rx("\\btun[0-9A-Za-z_-]*\\b").first(in: text) { tun = m[0]; break }
        }
        return (pkg, tun)
    }
}

extension Rx {
    /// Escapes literal text for use inside a pattern.
    static func escape(_ s: String) -> String {
        NSRegularExpression.escapedPattern(for: s)
    }
}
