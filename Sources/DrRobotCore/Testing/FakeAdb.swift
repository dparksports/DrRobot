import Foundation

/// An in-memory stand-in for adb, used by the selftests to exercise the whole
/// engine — including the mutation path — without a phone attached. It speaks
/// exactly the command contract Dr Robot issues and nothing else.
public final class FakeAdb: AdbTransport, @unchecked Sendable {

    public struct Pkg {
        public var path: String
        public var uid: Int
        public var system: Bool
        public var installer: String?
        public var enabled = true
        public var installed = true
        public var launcher = true
        public var versionName = "1.0"
        public var targetSDK = 34
        public var requested: [String] = []
        public var runtime: [String: Bool] = [:]
        /// `dumpsys package` stamps, device-local. The fixed default keeps every
        /// fixture app outside the recent-changes window; a test that wants
        /// "installed yesterday" sets these relative to when it runs.
        public var firstInstall: String?
        public var lastUpdate: String?

        public init(path: String = "/data/app/~~fake==/app-fake==/base.apk", uid: Int = 10100,
                    system: Bool = false, installer: String? = "com.android.vending") {
            self.path = path
            self.uid = uid
            self.system = system
            self.installer = installer
        }
    }

    public var serial = "DRROBOTTEST"
    public var connected = true
    public var props: [String: String] = [:]
    public var packages: [String: Pkg] = [:]
    public var settings: [String: [String: String]] = ["global": [:], "secure": [:]]
    public var appops: [String: [String: String]] = [:]
    public var buckets: [String: String] = [:]
    /// Raw output for read commands, keyed by the joined command:
    /// `dumpsys device_policy`, `cat /proc/meminfo`, `logcat -b crash -d -v threadtime`, …
    public var canned: [String: String] = [:]
    /// `dumpsys` services the fake phone does not have.
    public var missingDumpsys: Set<String> = []
    public var supportsCacheClear = true
    /// Every `adb shell` command the engine issued, in order.
    public var calls: [[String]] = []
    /// The PNG bytes served for `exec-out screencap -p`. A real 24×24 PNG, so
    /// the whole screenshot path can be exercised offline.
    public var screenshotPNG: Data = FakeAdb.makePNG()
    /// When set, `exec-out screencap -p` serves this instead — an adb error,
    /// or empty, to exercise every failure shape.
    public var screencapFailure: ShellDataResult?
    // The wireless-debugging surface: `adb mdns services`, `adb pair`, `adb
    // connect` are host-level commands (no `-s` prefix). All quiet by default,
    // so every existing fixture behaves exactly as before.
    /// Raw `adb mdns services` output served when set; nil → no services advertised.
    public var mdnsOutput: String?
    /// When set, `mdns services` fails like it does on networks that block mDNS.
    public var mdnsUnavailable = false
    /// The six-digit code the fake phone will accept, or nil → pairing always fails.
    public var expectedPairingCode: String?
    /// Set by a successful `connect`, then listed as a second device row.
    public var wirelessAddr: String?

    public init() {}

    /// A small real PNG, rendered once at first use (Foundation-only render
    /// path: it is decoded from a fixed base64 sample).
    static func makePNG() -> Data {
        Data(base64Encoded:
            "iVBORw0KGgoAAAANSUhEUgAAABgAAAAYCAYAAADgdz34AAAAAXNSR0IArs4c6QAAAERlWElmTU0AKgAAAAgAAYdpAAQAAAABAAAAGgAAAAAAA6ABAAMAAAABAAEAAKACAAQAAAABAAAAGKADAAQAAAABAAAAGAAAAADiNXWtAAAAPElEQVRIDWO0XT7pPwMNARMNzQYbPWoBwRAeDaLRICIYAgQVjKai0SAiGAIEFYymotEgIhgCBBXQPBUBADVsAqVB+SJaAAAAAElFTkSuQmCC") ?? Data([0x89, 0x50, 0x4E, 0x47])
    }

    func ok(_ text: String) -> ShellResult { ShellResult(out: text, err: "", code: 0) }
    func fail(_ text: String) -> ShellResult { ShellResult(out: "", err: text + "\n", code: 1) }

    /// The `tail` arguments after a literal `head`, or nil when `cmd` does not match.
    func match(_ cmd: [String], _ head: [String], tail: Int = 0) -> [String]? {
        guard cmd.count == head.count + tail, Array(cmd.prefix(head.count)) == head else { return nil }
        return Array(cmd.dropFirst(head.count))
    }

    // MARK: contract

    public func run(_ args: [String], timeout: TimeInterval) async throws -> ShellResult {
        if args == ["devices", "-l"] {
            let usb = connected ? "\(serial)\tdevice usb:1 product:drrobot model:DrRobot_Test_Phone device:drrobot transport_id:1\n" : ""
            let wifi = connected ? wirelessAddr.map { "\($0)\tdevice product:drrobot model:DrRobot_Test_Phone device:drrobot transport_id:2\n" } ?? "" : ""
            return ShellResult(out: "List of devices attached\n" + usb + wifi, err: "", code: 0)
        }
        if args == ["mdns", "services"] {
            if mdnsUnavailable { return fail("ERROR: mdns daemon unavailable") }
            return ok(mdnsOutput ?? "")
        }
        if let t = match(args, ["pair"], tail: 2) {
            calls.append(args)
            if expectedPairingCode == t[1] { return ok("Successfully paired to \(t[0])") }
            return fail("Failed pairing: paired device rejected the pairing code")
        }
        if let t = match(args, ["connect"], tail: 1) {
            calls.append(args)
            wirelessAddr = t[0]
            return ok("connected to \(t[0])")
        }
        guard args.first == "-s", args.count >= 3 else {
            return ShellResult(out: "", err: "fake adb: unexpected arguments \(args)", code: 2)
        }
        if !connected || args[1] != serial {
            return ShellResult(out: "", err: "adb: device '\(args[1])' not found", code: 1)
        }
        if args[2] == "reboot" { calls.append(["reboot"]); return ok("") }
        guard args[2] == "shell" else { return fail("fake adb: unexpected \(args)") }
        return shell(Array(args.dropFirst(3)))
    }

    public func runData(_ args: [String], timeout: TimeInterval) async throws -> ShellDataResult {
        // Recorded like a `shell` call, so the selftests can count screencaps and
        // prove a capture never issued anything else.
        calls.append(["exec-out"] + Array(args.dropFirst(3)))
        if let f = screencapFailure { return f }
        // `exec-out screencap -p` is the only binary call Dr Robot makes.
        guard args == ["-s", serial, "exec-out", "screencap", "-p"] else {
            return ShellDataResult(data: Data(), err: "fake adb: unexpected arguments \(args)", code: 2)
        }
        guard connected else {
            return ShellDataResult(data: Data(), err: "adb: device '\(serial)' not found", code: 1)
        }
        return ShellDataResult(data: screenshotPNG, err: "", code: 0)
    }

    /// True when the engine issued this exact command at least once.
    public func issued(_ prefix: [String]) -> Bool {
        calls.contains { Array($0.prefix(prefix.count)) == prefix }
    }

    private func shell(_ cmd: [String]) -> ShellResult {
        calls.append(cmd)
        let joined = cmd.joined(separator: " ")
        if let text = canned[joined] { return ok(text) }

        switch cmd.first {
        case "getprop":
            return ok(getprop(cmd))
        case "pm":
            return pm(cmd)
        case "cmd":
            return cmdCmd(cmd)
        case "settings":
            return settingsCmd(cmd)
        case "am":
            if let t = match(cmd, ["am", "set-standby-bucket"], tail: 2) {
                buckets[t[0]] = t[1]
                return ok("")
            }
            if cmd.count >= 3, cmd[1] == "start" { return ok("Starting: Intent { act=\(cmd[3]) }\n") }
            return fail("fake adb: unhandled \(joined)")
        case "command -v su":
            return ok(props["ro.debuggable"] == "1" ? "/system/xbin/su\n" : "")
        case "dumpsys":
            if let t = match(cmd, ["dumpsys", "package"], tail: 1) { return ok(packageDump(t[0])) }
            if cmd.count == 2 {
                return missingDumpsys.contains(cmd[1]) ? fail("Can't find service: \(cmd[1])") : ok("")
            }
            return fail("fake adb: unhandled \(joined)")
        default:
            // Anything else is a read the test did not provide: empty output, success.
            return ok("")
        }
    }

    private func getprop(_ cmd: [String]) -> String {
        if cmd.count == 2, let v = props[cmd[1]] { return v + "\n" }
        return props.keys.sorted().map { "[\($0)]: [\(props[$0] ?? "")]\n\n" }.joined()
    }

    private func pm(_ cmd: [String]) -> ShellResult {
        if cmd.count >= 2, cmd[1] == "list" { return ok(listPackages(Set(cmd.dropFirst(2)))) }
        if let t = match(cmd, ["pm", "disable-user", "--user", "0"], tail: 1) {
            guard var p = packages[t[0]] else { return fail("Unknown package: \(t[0])") }
            p.enabled = false
            packages[t[0]] = p
            return ok("Package \(t[0]) new state: disabled-user\n")
        }
        if let t = match(cmd, ["pm", "enable"], tail: 1) {
            guard var p = packages[t[0]] else { return fail("Unknown package: \(t[0])") }
            p.enabled = true
            packages[t[0]] = p
            return ok("Package \(t[0]) new state: enabled\n")
        }
        if let t = match(cmd, ["pm", "uninstall", "--user", "0"], tail: 1) {
            guard packages[t[0]] != nil else { return fail("Failure [DELETE_FAILED_INTERNAL_ERROR]") }
            packages[t[0]]!.installed = false
            return ok("Success\n")
        }
        if let t = match(cmd, ["pm", "uninstall"], tail: 1) {
            guard packages.removeValue(forKey: t[0]) != nil else { return fail("Failure [DELETE_FAILED_INTERNAL_ERROR]") }
            return ok("Success\n")
        }
        if match(cmd, ["pm", "trim-caches"], tail: 1) != nil { return ok("Bytes freed: 12345678\n") }
        if let t = match(cmd, ["pm", "clear", "--cache-only"], tail: 1) {
            return packages[t[0]] != nil ? ok("Success\n") : fail("Failed")
        }
        if let t = match(cmd, ["pm", "clear"], tail: 1) {
            return packages[t[0]] != nil ? ok("Success\n") : fail("Failed")
        }
        if cmd == ["pm", "help"] {
            return ok(supportsCacheClear ? "  clear [--user USER_ID] [--cache-only] PACKAGE\n"
                                          : "  clear [--user USER_ID] PACKAGE\n")
        }
        return fail("fake adb: unhandled \(cmd.joined(separator: " "))")
    }

    func listPackages(_ flags: Set<String>) -> String {
        var ids = packages.keys.sorted()
        if flags.contains("-s") { ids = ids.filter { packages[$0]!.system } }
        if flags.contains("-3") { ids = ids.filter { !packages[$0]!.system } }
        if flags.contains("-d") { ids = ids.filter { !packages[$0]!.enabled } }
        if flags.contains("-e") { ids = ids.filter { packages[$0]!.enabled } }
        if !flags.contains("-u") { ids = ids.filter { packages[$0]!.installed } }
        return ids.map { id -> String in
            let p = packages[id]!
            guard flags.contains("-f") else { return "package:\(id)" }
            var s = "package:\(p.path)=\(id)"
            if flags.contains("-U") { s += " uid:\(p.uid)" }
            if flags.contains("-i") { s += " installer=\(p.installer ?? "null")" }
            return s
        }.joined(separator: "\n") + (ids.isEmpty ? "" : "\n")
    }

    private func cmdCmd(_ cmd: [String]) -> ShellResult {
        if let t = match(cmd, ["cmd", "appops", "query-op"], tail: 2) {
            let ids = packages.keys.filter { appops[$0]?[t[0]] == t[1] }.sorted()
            return ok(ids.map { "\($0) (\(t[1]))\n" }.joined())
        }
        if let t = match(cmd, ["cmd", "appops", "get"], tail: 2) {
            if let m = appops[t[0]]?[t[1]] { return ok("\(t[1]): \(m)\n") }
            return ok("No operations.\n  Uid mode: default\n")
        }
        if let t = match(cmd, ["cmd", "appops", "set"], tail: 3) {
            appops[t[0], default: [:]][t[1]] = t[2]
            return ok("")
        }
        if let t = match(cmd, ["cmd", "package", "install-existing"], tail: 1) {
            guard packages[t[0]] != nil else { return fail("Package \(t[0]) not installed") }
            packages[t[0]]!.installed = true
            return ok("Package \(t[0]) installed for user: 0\n")
        }
        if cmd.count >= 3, cmd[1] == "package", cmd[2] == "query-activities" {
            let ids = packages.keys.filter { packages[$0]!.installed && packages[$0]!.enabled && packages[$0]!.launcher }
            return ok(ids.sorted().map { "\($0)/.MainActivity\n" }.joined())
        }
        return fail("fake adb: unhandled \(cmd.joined(separator: " "))")
    }

    private func settingsCmd(_ cmd: [String]) -> ShellResult {
        if let t = match(cmd, ["settings", "get"], tail: 2) {
            return ok((settings[t[0]]?[t[1]] ?? "null") + "\n")
        }
        if let t = match(cmd, ["settings", "put"], tail: 3) {
            settings[t[0], default: [:]][t[1]] = t[2]
            return ok("")
        }
        if let t = match(cmd, ["settings", "delete"], tail: 2) {
            settings[t[0]]?[t[1]] = nil
            return ok("Deleted 1 rows\n")
        }
        return fail("fake adb: unhandled \(cmd.joined(separator: " "))")
    }

    /// What `dumpsys package <pkg>` looks like, synthesized from the fake's state.
    func packageDump(_ pkg: String) -> String {
        guard let p = packages[pkg] else { return "" }
        var t = "Package [\(pkg)] versionCode=1 targetSdk=\(p.targetSDK) versionName=\(p.versionName)\n"
        t += "  installerPackageName=\(p.installer ?? "null")\n"
        t += "  firstInstallTime=\(p.firstInstall ?? "2026-01-01 10:00:00")\n"
        t += "  lastUpdateTime=\(p.lastUpdate ?? "2026-01-01 10:00:00")\n"
        if !p.requested.isEmpty {
            t += "  requested permissions:\n" + p.requested.map { "    \($0)\n" }.joined()
        }
        let runtime = p.requested.filter { p.runtime[$0] != nil }
        if !runtime.isEmpty {
            t += "  runtime permissions:\n"
                + runtime.map { "    \($0): granted=\(p.runtime[$0] == true), flags=[ GRANTED_BY_DEFAULT ]\n" }.joined()
        }
        let others = p.requested.filter { p.runtime[$0] == nil }
        if !others.isEmpty {
            t += "  install permissions:\n" + others.map { "    \($0): granted=true\n" }.joined()
        }
        t += "  User 0: ceDataInode=1 installed=\(p.installed) hidden=false stopped=false notLaunched=false enabled=\(p.enabled ? 0 : 3)\n"
        return t
    }
}
