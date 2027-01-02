import Foundation

public enum AdbError: Error, CustomStringConvertible {
    case unavailable
    public var description: String { Adb.installHint }
}

/// How Dr Robot talks to adb. Everything goes through `run`; tests swap in
/// `FakeAdb`, the app uses `RealAdbTransport`.
public protocol AdbTransport: Sendable {
    /// Full argument list after the adb binary — the `-s <serial>` prefix included.
    func run(_ args: [String], timeout: TimeInterval) async throws -> ShellResult
    /// The same, keeping stdout as raw bytes — a screenshot must not pass
    /// through a String. Default: throws, so only transports that can really
    /// stream bytes answer this.
    func runData(_ args: [String], timeout: TimeInterval) async throws -> ShellDataResult
}

public struct RealAdbTransport: AdbTransport {
    public let bin: String
    public init(bin: String) { self.bin = bin }
    public func run(_ args: [String], timeout: TimeInterval) async throws -> ShellResult {
        try await Shell.run(bin, args, timeout: timeout)
    }
    public func runData(_ args: [String], timeout: TimeInterval) async throws -> ShellDataResult {
        try await Shell.runData(bin, args, timeout: timeout)
    }
}

struct UnavailableTransport: AdbTransport {
    func run(_ args: [String], timeout: TimeInterval) async throws -> ShellResult {
        throw AdbError.unavailable
    }
    func runData(_ args: [String], timeout: TimeInterval) async throws -> ShellDataResult {
        throw AdbError.unavailable
    }
}

/// All interaction with the Android Debug Bridge — lifted from DataHog and
/// extended: absolute-path binary, tolerant pure parsers that degrade instead
/// of throwing, generous timeouts via `Shell`.
///
/// Dr Robot only ever runs as the adb shell user (uid 2000) — no root — and
/// only ever targets user 0.
public struct Adb: Sendable {
    public let transport: AdbTransport

    /// `transport` nil → the real adb, if it can be found.
    public init(transport: AdbTransport? = nil) {
        if let transport {
            self.transport = transport
        } else if let bin = Adb.bin() {
            self.transport = RealAdbTransport(bin: bin)
        } else {
            self.transport = UnavailableTransport()
        }
    }

    public var isAvailable: Bool { !(transport is UnavailableTransport) }

    /// Everything users need to get adb, phrased for the setup checklist.
    public static let installHint = """
    Dr Robot uses Google's Android platform-tools (adb) to talk to Android phones. Download \
    the official package from https://developer.android.com/tools/releases/platform-tools and \
    unzip it so that ~/Android/platform-tools/adb exists — or set DRROBOT_ADB to its full path.
    """

    // MARK: binary resolution

    /// Probe order: an explicit override, then the standalone platform-tools
    /// download, Homebrew, SDK paths.
    public static func bin() -> String? {
        let env = ProcessInfo.processInfo.environment
        let home = env["HOME"] ?? NSHomeDirectory()
        let candidates = [
            env["DRROBOT_ADB"] ?? "",
            home + "/Android/platform-tools/adb",
            "/opt/homebrew/bin/adb",
            "/usr/local/bin/adb",
            home + "/Library/Android/sdk/platform-tools/adb",
            "/usr/bin/adb",
        ]
        return candidates.first { !$0.isEmpty && FileManager.default.isExecutableFile(atPath: $0) }
    }

    // MARK: device list

    public func listDevices() async -> (devices: [AndroidDevice], note: String?) {
        do {
            let r = try await transport.run(["devices", "-l"], timeout: 30)
            guard r.ok else { return ([], "adb error: \(trim(r.err).prefix(200))") }
            let (devs, _) = Adb.parseDevices(r.out + "\n" + r.err)
            let note = devs.isEmpty ? "no phone connected — plug it in by USB, or pair it over Wi-Fi: DrRobot wifi --pair" : nil
            return (devs, note)
        } catch {
            return ([], error is AdbError ? Adb.installHint : "adb error: \(error.localizedDescription)")
        }
    }

    public enum AndroidBrand: String, CaseIterable, Identifiable, Sendable {
        case samsung = "Samsung"
        case pixel = "Pixel / Moto"
        case xiaomi = "Xiaomi / Redmi"
        case other = "Other Android"

        public var id: String { rawValue }

        public var setupSteps: [String] {
            switch self {
            case .samsung:
                return [
                    "Open Settings → About phone → Software information and tap Build number 7 times.",
                    "Go back to Settings → Developer options and turn USB debugging ON. (If grayed out, turn OFF Settings → Security & privacy → Auto Blocker.)",
                    "Plug in the USB cable, unlock the phone, and tap Allow on the USB debugging popup."
                ]
            case .pixel:
                return [
                    "Open Settings → About phone and tap Build number 7 times.",
                    "Go to Settings → System → Developer options and turn USB debugging ON.",
                    "Plug in the USB cable, unlock the phone, and tap Allow on the USB debugging popup."
                ]
            case .xiaomi:
                return [
                    "Open Settings → About phone and tap OS version (or MIUI version) 7 times.",
                    "Go to Settings → Additional settings → Developer options and turn USB debugging ON.",
                    "Plug in the USB cable, unlock the phone, and tap Allow on the USB debugging popup."
                ]
            case .other:
                return [
                    "Open Settings → About phone (or Software info) and tap Build number 7 times.",
                    "Open Settings → Developer options (sometimes under System) and turn USB debugging ON.",
                    "Plug in the USB cable, unlock the phone, and tap Allow on the USB debugging popup."
                ]
            }
        }
    }

    /// Checks macOS USB bus (`system_profiler SPUSBDataType`) for a plugged-in
    /// Android phone even when USB debugging is OFF and `adb devices` is empty.
    public static func detectUsbAndroid() async -> (name: String, brand: AndroidBrand)? {
        let bin = "/usr/sbin/system_profiler"
        guard FileManager.default.isExecutableFile(atPath: bin) else { return nil }
        guard let r = try? await Shell.run(bin, ["SPUSBDataType"], timeout: 6), r.ok else { return nil }
        return parseUsbAndroid(r.out)
    }

    /// Pure parser for `system_profiler SPUSBDataType` text.
    public static func parseUsbAndroid(_ text: String) -> (name: String, brand: AndroidBrand)? {
        let known: [(needle: String, label: String, brand: AndroidBrand)] = [
            ("samsung", "Samsung Galaxy", .samsung),
            ("0x04e8", "Samsung phone", .samsung),
            ("pixel", "Google Pixel", .pixel),
            ("google", "Google Android phone", .pixel),
            ("0x18d1", "Google Android phone", .pixel),
            ("motorola", "Motorola phone", .pixel),
            ("0x22b8", "Motorola phone", .pixel),
            ("xiaomi", "Xiaomi / Redmi phone", .xiaomi),
            ("redmi", "Redmi phone", .xiaomi),
            ("0x2717", "Xiaomi phone", .xiaomi),
            ("oneplus", "OnePlus phone", .other),
            ("android", "Android phone", .other),
            ("mtp", "Android phone (MTP)", .other),
        ]
        let lower = text.localizedLowercase
        for k in known where lower.contains(k.needle) {
            return (k.label, k.brand)
        }
        return nil
    }

    /// Pure parser for `adb devices -l`:
    /// `C8TFAKE000001\tdevice usb:… product:Stratus_C8 model:Stratus_C8 device:Stratus_C8 transport_id:2`
    public static func parseDevices(_ text: String) -> ([AndroidDevice], note: String?) {
        var devs: [AndroidDevice] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("List of devices") || line.hasPrefix("*") { continue }
            let toks = line.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            guard toks.count >= 2 else { continue }
            let serial = toks[0]
            let state: AndroidDeviceState
            switch toks[1] {
            case "device": state = .ready
            case "unauthorized": state = .unauthorized
            case "offline": state = .offline
            default: continue // header noise, transport-only lines
            }
            var model = "", product = "", device = ""
            for t in toks.dropFirst(2) {
                if t.hasPrefix("model:") { model = String(t.dropFirst("model:".count)) }
                else if t.hasPrefix("product:") { product = String(t.dropFirst("product:".count)) }
                else if t.hasPrefix("device:") { device = String(t.dropFirst("device:".count)) }
            }
            devs.append(AndroidDevice(serial: serial, model: model, product: product,
                                      device: device, state: state))
        }
        return (devs, nil)
    }

    // MARK: running on a device

    /// One `adb shell` command. Nil when adb itself could not be reached.
    public func shell(_ serial: String, _ cmd: [String], timeout: TimeInterval = 60) async -> ShellResult? {
        guard !cmd.isEmpty else { return nil }
        return try? await transport.run(["-s", serial, "shell"] + cmd, timeout: timeout)
    }

    /// A read-only capture for the checkup. Line endings are normalized.
    public func capture(_ serial: String, _ cmd: [String],
                        timeout: TimeInterval = 60) async -> (text: String, ok: Bool, note: String?) {
        guard let r = await shell(serial, cmd, timeout: timeout) else {
            return ("", false, "adb unreachable or timed out")
        }
        let text = r.out.replacingOccurrences(of: "\r\n", with: "\n")
        if !r.ok { return (text, false, "exit \(r.code): \(trim(r.err).prefix(160))") }
        return (text, true, nil)
    }

    // MARK: screenshot

    /// The exact PNG signature every PNG file starts with.
    public static let pngMagic = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    /// Refuse to save anything smaller than this even with the right signature —
    /// a real phone screen is never a handful of bytes.
    public static let minPNGBytes = 200

    /// True when `data` looks like a PNG worth saving: right signature, sane size.
    public static func looksLikePNG(_ data: Data) -> Bool {
        data.starts(with: pngMagic) && data.count >= minPNGBytes
    }

    /// Width and height from the PNG's IHDR chunk (bytes 16–24), nil when it does not parse.
    public static func pngSize(_ data: Data) -> (width: Int, height: Int)? {
        guard data.count >= 24, data.starts(with: pngMagic) else { return nil }
        let be = { (range: Range<Data.Index>) -> Int in
            var v = 0
            for b in data[range] { v = (v << 8) | Int(b) }
            return v
        }
        let w = be(16..<20), h = be(20..<24)
        return (w > 0 && h > 0 && w <= 1_000_000 && h <= 1_000_000) ? (w, h) : nil
    }

    /// The phone's screen, as PNG bytes. `adb exec-out screencap -p` — exec-out
    /// streams raw bytes (the `shell` path goes through a pty and can corrupt
    /// binary output), and screencap draws straight to the stream, so nothing
    /// is written on the phone. Read-only.
    public func screencap(_ serial: String) async -> (png: Data?, note: String?) {
        do {
            let r = try await transport.runData(["-s", serial, "exec-out", "screencap", "-p"], timeout: 60)
            guard r.ok else { return (nil, "the phone refused: \(String(trim(r.err).prefix(160)))") }
            if r.data.isEmpty {
                return (nil, "the phone sent nothing — if the screen was showing an app that blocks screenshots (banking apps often do), try again with something else on screen")
            }
            guard Adb.looksLikePNG(r.data) else { return (nil, "the phone sent something that is not a picture") }
            return (r.data, nil)
        } catch {
            return (nil, error is AdbError ? Adb.installHint : "adb unreachable or timed out")
        }
    }

    /// Fills in OS/integrity details for an already-listed device. No-throw.
    public func deviceInfo(_ dev: AndroidDevice) async -> AndroidDevice {
        var d = dev
        guard dev.state == .ready else { return d }
        let (text, ok, _) = await capture(dev.serial, ["getprop"], timeout: 30)
        if ok {
            let p = Adb.parseProps(text)
            func prop(_ k: String) -> String { p[k] ?? "" }
            if !prop("ro.product.model").isEmpty { d.model = prop("ro.product.model") }
            d.brand = prop("ro.product.brand")
            d.manufacturer = prop("ro.product.manufacturer")
            d.androidVersion = prop("ro.build.version.release")
            d.apiLevel = prop("ro.build.version.sdk")
            d.securityPatch = prop("ro.build.version.security_patch")
            d.buildTags = prop("ro.build.tags")
            d.verifiedBootState = prop("ro.boot.verifiedbootstate")
            if let locked = Int(prop("ro.boot.flash.locked")) { d.bootloaderLocked = locked == 1 }
            d.debuggable = prop("ro.debuggable") == "1"
        }
        if d.model.isEmpty { d.model = d.product }
        let (mem, _, _) = await capture(dev.serial, ["cat", "/proc/meminfo"], timeout: 30)
        d.totalRAMKB = Adb.parseMeminfo(mem).totalKB
        // One argument with spaces so adb passes the compound command through intact.
        let (su, suOK, _) = await capture(dev.serial, ["command -v su"], timeout: 15)
        d.suPresent = suOK && !trim(su).isEmpty
        return d
    }

    /// Opens an app's info screen on the phone — the universal "do it yourself" deep link.
    public func openAppInfo(_ serial: String, packageID: String) async -> Bool {
        let r = await shell(serial, ["am", "start", "-a", "android.settings.APPLICATION_DETAILS_SETTINGS",
                                     "-d", "package:" + packageID], timeout: 30)
        return r?.ok ?? false
    }

    // MARK: parsers

    /// `getprop` dump: `[ro.product.model]: [SM-S928U1]`, one entry per line pair.
    public static func parseProps(_ text: String) -> [String: String] {
        var out: [String: String] = [:]
        for m in Rx("^\\[(.+?)\\]: \\[(.*)\\]$").all(in: text) {
            out[m[1]] = m[2]
        }
        return out
    }

    /// `pm list packages -f -i -U`:
    /// `package:/data/app/~~hQ0==/pkg-k1==/base.apk=com.example installer=null uid:10123`
    /// The `key=value` suffixes are cut off first — they contain `=` of their
    /// own — then the last remaining `=` separates the path from the package id.
    /// Suffix order varies by Android version; either is accepted.
    public static func parsePackages(_ text: String) -> [AndroidPackage] {
        var out: [AndroidPackage] = []
        for raw in text.components(separatedBy: .newlines) {
            var body = trim(raw)
            guard body.hasPrefix("package:") else { continue }
            body = String(body.dropFirst("package:".count))

            var cut = body.endIndex
            for marker in [" installer=", " uid:"] {
                if let r = body.range(of: marker), r.lowerBound < cut { cut = r.lowerBound }
            }
            let tail = String(body[cut...])
            body = String(body[..<cut])

            var installer: String?
            if let m = Rx("(?:^|\\s)installer=(\\S+)").first(in: tail), m[1] != "null" { installer = m[1] }
            var uid: Int?
            if let m = Rx("(?:^|\\s)uid:(\\d+)").first(in: tail) { uid = Int(m[1]) }

            guard let eq = body.lastIndex(of: "=") else { continue }
            let path = String(body[..<eq])
            let pkg = String(body[body.index(after: eq)...])
            guard Rx("^[A-Za-z0-9_.]+$").test(pkg) else { continue }
            let isSystem = ["/system", "/vendor", "/product", "/odm", "/apex", "/system_ext", "/oem"]
                .contains { path.hasPrefix($0) }
            out.append(AndroidPackage(packageID: pkg, path: path, uid: uid, installer: installer, system: isSystem))
        }
        return out
    }

    /// `pm list packages` with any of `-s / -3 / -d / -e / -u`: `package:com.example`.
    public static func parsePackageIDs(_ text: String) -> [String] {
        lines(text).compactMap { line in
            guard line.hasPrefix("package:") else { return nil }
            let id = trim(String(line.dropFirst("package:".count)))
            return id.isEmpty ? nil : id
        }
    }

    /// `cmd package query-activities --brief -a android.intent.action.MAIN -c android.intent.category.LAUNCHER`
    /// → one `com.example/.MainActivity` per launcher-enabled app.
    public static func parseLauncherComponents(_ text: String) -> Set<String> {
        var out = Set<String>()
        for line in lines(text) where !line.hasPrefix("priority=") {
            guard let slash = line.firstIndex(of: "/") else { continue }
            let pkg = String(line[..<slash])
            if Rx("^[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z0-9_]+)+$").test(pkg) { out.insert(pkg) }
        }
        return out
    }

    /// Pure parser for /proc/meminfo (subset) — kB values.
    public static func parseMeminfo(_ text: String) -> AndroidMemory {
        var m = AndroidMemory()
        for line in text.components(separatedBy: .newlines) {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces)
            let numStr = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: " kB"))
            guard let num = Int64(trim(numStr)) else { continue }
            switch key {
            case "MemTotal": m.totalKB = num
            case "MemAvailable": m.availableKB = num
            case "SwapTotal": m.swapTotalKB = num
            case "SwapFree": m.swapFreeKB = num
            default: break
            }
        }
        return m
    }

    /// Parses the "Total RSS by process:" section of `dumpsys meminfo`:
    /// `   310,211K: com.android.systemui (pid 1497)`
    /// The section runs until the next "Total …" header.
    public static func parseMeminfoRSS(_ text: String) -> [String: Int64] {
        var out: [String: Int64] = [:]
        var inSection = false
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Total RSS by process") { inSection = true; continue }
            guard inSection else { continue }
            if line.hasPrefix("Total ") || line.hasPrefix("---") { inSection = false; continue }
            let toks = line.split(separator: ":", maxSplits: 1)
            guard toks.count == 2, toks[0].hasSuffix("K") else { continue }
            let numStr = toks[0].dropLast().replacingOccurrences(of: ",", with: "")
            guard let kb = Int64(trim(String(numStr))), kb > 0 else { continue }
            let rest = toks[1].trimmingCharacters(in: .whitespaces)
            guard !rest.isEmpty, rest.first != "[" else { continue }
            let name = rest.components(separatedBy: " ").first ?? rest
            out[name, default: 0] += kb
        }
        return out
    }

    /// `10131` → `u0a131`; system uids stay numeric (`1000` → `1000`).
    public static func uidString(_ uid: Int) -> String {
        uid >= 10000 ? "u0a\(uid - 10000)" : String(uid)
    }
}
