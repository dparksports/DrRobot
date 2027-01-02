import Foundation
import Security

/// Connecting to a phone over the same Wi-Fi network as this Mac — Android's
/// wireless debugging, made into plain words: the phone advertises itself on
/// the network (mDNS does not cross routers, so finding it *is* the proof the
/// two ends share a network), the person holding the phone reads out the
/// six-digit pairing code from its own screen, and from then on adb talks
/// without a cable. Everything downstream — checkup, triage, fixes, watch —
/// already works on any transport, so this module only has to open the door.
///
/// The honest loop is part of the deal: wireless debugging left on is exactly
/// the state finding D10 flags, so every pairing answer ends by saying how to
/// switch it off again. Pairing authorizes this Mac the same way the phone's
/// USB-debugging prompt does — the code comes off the phone's own screen, so
/// nobody pairs from a distance. Both commands land in the audit log, like
/// everything else Dr Robot does to reach a phone.
public enum Wireless {

    public struct Outcome: Sendable {
        public let ok: Bool
        /// The `host:port` that was paired/connected to, when one was used.
        public let addr: String?
        /// The phone's serial in `adb devices` — the `host:port` itself, set
        /// only once the phone is verified listed and ready.
        public let serial: String?
        public let note: String
    }

    /// One service the network is advertising: a phone waiting to be paired,
    /// or a phone already paired that can be connected to directly.
    public struct Service: Sendable, Equatable, Identifiable {
        public let name: String
        public let addr: String
        public let isPairing: Bool
        public var id: String { name + "@" + addr }
    }

    // MARK: discovery

    /// Pure parser for `adb mdns services`. The pairing lines look like
    /// `adb-3050…-c65df092._adb-tls-pairing._tcp.\t192.168.1.42:37123`; the
    /// address is the last whitespace-separated token, the name the token
    /// carrying `_tcp.`. Anything else is noise and skipped.
    public static func parseServices(_ text: String) -> (pairing: [Service], connectable: [Service]) {
        var pairing: [Service] = [], connectable: [Service] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            let isPairing = line.contains("._adb-tls-pairing._tcp.")
            let isConnect = line.contains("._adb-tls-connect._tcp.")
            guard isPairing || isConnect else { continue }
            let toks = line.components(separatedBy: .whitespaces).filter { !$0.isEmpty }
            guard toks.count >= 2, validAddr(toks.last!) != nil else { continue }
            let name = toks.first { $0.contains("_tcp.") } ?? toks[0]
            let s = Service(name: name, addr: toks.last!, isPairing: isPairing)
            if isPairing { pairing.append(s) } else { connectable.append(s) }
        }
        return (pairing, connectable)
    }

    /// Two services of the same phone share the `adb-<device-id>` prefix of
    /// their names; the trailing `-<hash>` is per-service. Pairing and talking
    /// happen on different ports, and this is how one maps to the other.
    public static func deviceKey(_ name: String) -> String {
        let base = name.components(separatedBy: "._adb-tls-").first ?? name
        return base.components(separatedBy: "-").dropLast().joined(separator: "-")
    }

    /// Asks the network what is out there. `mdnsWorking: false` means adb's
    /// discovery is unavailable (some networks and VPNs block mDNS) — pairing
    /// is still possible, but the address has to be typed by hand.
    public static func discover(adb: Adb) async -> (pairing: [Service], connectable: [Service],
                                                     mdnsWorking: Bool, note: String?) {
        do {
            let r = try await adb.transport.run(["mdns", "services"], timeout: 30)
            guard r.ok else {
                return ([], [], false, "adb's network discovery is not available here — some networks, VPNs and guest Wi-Fis block it. Pairing still works: read the address from the phone's pairing screen and name it with --addr.")
            }
            let (pairing, connectable) = parseServices(r.out)
            return (pairing, connectable, true, nil)
        } catch {
            return ([], [], false, error is AdbError ? Adb.installHint : "adb unreachable or timed out")
        }
    }

    // MARK: pairing

    /// The whole pairing flow: validate the code → find the address (given,
    /// or the one phone advertising itself) → `adb pair` → `adb connect` →
    /// verify the phone shows up in `adb devices`. Every refusal is audited.
    public static func pair(adb: Adb, code: String, addr givenAddr: String?, dataDir: String) async -> Outcome {
        let audit = Audit(dataDir: dataDir)
        func refuse(_ note: String) -> Outcome {
            audit.record(AuditEvent(serial: "wifi", fixID: "wifi-pair", phase: "wireless",
                                    command: nil, exitCode: nil, ok: false, verified: nil, note: note))
            return Outcome(ok: false, addr: nil, serial: nil, note: note)
        }

        let digits = code.trimmingCharacters(in: .whitespaces)
        guard digits.count == 6, digits.allSatisfy({ $0.isNumber }) else {
            return refuse("The pairing code is the six digits the phone shows under Wireless debugging → Pair device — none was given, or it does not look like one.")
        }

        var addr = givenAddr
        if addr == nil {
            let d = await discover(adb: adb)
            guard d.mdnsWorking else { return refuse(d.note ?? "nothing is advertising a pairing on this network") }
            guard d.pairing.count == 1 else {
                if d.pairing.isEmpty {
                    return refuse("No phone is waiting to pair on this network. On the phone: Settings → Developer options → Wireless debugging → Pair device with pairing code — then try again. Make sure the phone is on the same Wi-Fi as this Mac; guest networks and hotspots usually block it.")
                }
                return refuse("Several phones are waiting to pair. Name one with --addr, one of: "
                              + d.pairing.map { $0.addr }.joined(separator: ", ") + ".")
            }
            addr = d.pairing[0].addr
        }
        guard let target = validAddr(addr) else {
            return refuse("That address does not look like host:port — the pairing screen on the phone shows it as, for example, 192.168.1.42:37123.")
        }

        // The pair itself. A wrong or stale code is the everyday failure — the
        // phone generates a fresh code each time the pairing screen is opened.
        let pairArgs = ["pair", target, digits]
        let pairResult = try? await adb.transport.run(pairArgs, timeout: 30)
        audit.record(AuditEvent(serial: target, fixID: "wifi-pair", phase: "wireless",
                                command: pairArgs, exitCode: pairResult?.code, ok: pairResult?.ok ?? false,
                                verified: pairResult?.ok ?? false,
                                note: pairResult?.ok == true ? "paired with \(target)"
                                     : "the phone refused the code — open the pairing screen again for a fresh one"))
        guard pairResult?.ok == true else {
            return Outcome(ok: false, addr: target, serial: nil,
                           note: "Pairing failed — the code is only valid while the phone's pairing screen is open. Open it again, and use the new code.")
        }
        // The pairing port only takes the pairing. Commands go to the same
        // phone's connect service — re-list the network now that the phone is
        // paired, and match it by its device id. No connect service visible →
        // the pairing port itself is the honest best effort.
        var connectAddr = target
        let again = await discover(adb: adb)
        let key = again.pairing.first { $0.addr == target }.map { deviceKey($0.name) }
            ?? again.connectable.first { $0.addr == target }.map { deviceKey($0.name) }
        if let key, let match = again.connectable.first(where: { deviceKey($0.name) == key }) {
            connectAddr = match.addr
        }
        return await connectAndVerify(adb: adb, addr: connectAddr, dataDir: dataDir, audit: audit)
    }

    /// Reconnects a phone paired earlier — the everyday path once the pairing
    /// is done, e.g. after a network change or a phone reboot.
    public static func connect(adb: Adb, addr givenAddr: String, dataDir: String) async -> Outcome {
        let audit = Audit(dataDir: dataDir)
        guard let addr = validAddr(givenAddr) else {
            audit.record(AuditEvent(serial: "wifi", fixID: "wifi-connect", phase: "wireless",
                                    command: nil, exitCode: nil, ok: false, verified: nil,
                                    note: "not a host:port address: \(givenAddr.prefix(120))"))
            return Outcome(ok: false, addr: nil, serial: nil,
                           note: "That address does not look like host:port — adb lists paired phones as, for example, 192.168.1.42:41559.")
        }
        return await connectAndVerify(adb: adb, addr: addr, dataDir: dataDir, audit: audit)
    }

    /// `adb connect`, then the proof: the phone is listed and ready. Audits the
    /// command either way — a command that ran but did not achieve what it
    /// meant is worth a line, the same as a refused one.
    private static func connectAndVerify(adb: Adb, addr: String, dataDir: String, audit: Audit) async -> Outcome {
        let args = ["connect", addr]
        let r = try? await adb.transport.run(args, timeout: 30)
        audit.record(AuditEvent(serial: addr, fixID: "wifi-connect", phase: "wireless",
                                command: args, exitCode: r?.code, ok: r?.ok ?? false,
                                verified: nil, note: String(trim(r?.out ?? r?.err ?? "").prefix(200))))
        guard r?.ok == true else {
            return Outcome(ok: false, addr: addr, serial: nil,
                           note: "Could not connect: \(trim(r?.err ?? r?.out ?? "adb unreachable").prefix(200))")
        }
        let (devices, _) = await adb.listDevices()
        let found = devices.first { $0.serial == addr && $0.state == .ready }
        let verified = found != nil
        audit.record(AuditEvent(serial: addr, fixID: "wifi-connect", phase: "wireless-verify",
                                command: ["devices", "-l"], exitCode: 0, ok: true, verified: verified,
                                note: verified ? "listed and ready" : "the command ran but the phone is not listed — is Wireless debugging still switched on?"))
        guard verified else {
            return Outcome(ok: false, addr: addr, serial: nil,
                           note: "The pairing took, but the phone is not showing up over Wi-Fi. Switch Wireless debugging off and on again on the phone, and check both ends are on the same network.")
        }
        return Outcome(ok: true, addr: addr, serial: found!.serial,
                       note: "Connected over Wi-Fi — no cable needed from here on.")
    }

    /// `host:port`, with a real port. Anything else is refused before a single
    /// command runs.
    public static func validAddr(_ s: String?) -> String? {
        guard let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        guard let colon = s.lastIndex(of: ":"), colon != s.startIndex else { return nil }
        let host = String(s[s.startIndex..<colon])
        let port = String(s[s.index(after: colon)...])
        guard !host.isEmpty, port.count <= 5, let p = Int(port), (1...65_535).contains(p) else { return nil }
        return s
    }
}

/// The Mac's own side of the "same Wi-Fi" story: the network this Mac is on,
/// when macOS is willing to say. Reading it is a local, read-only `networksetup`
/// query; when macOS refuses (or the Mac is on Ethernet) the answer is simply
/// "unknown" and the pairing flow still works — the network itself proves the
/// match when mDNS finds the phone.
public enum MacWifi {

    /// Pure parser for `networksetup -listallhardwareports`: the `Device:` line
    /// after `Hardware Port: Wi-Fi` (`en0`, usually). Tolerant of the localized
    /// port names newer macOS prints — anything else falls back to `en0`.
    public static func wifiDevice(in text: String) -> String? {
        var sawWiFi = false
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Hardware Port:") {
                sawWiFi = line.dropFirst("Hardware Port:".count).trimmingCharacters(in: .whitespaces)
                    .localizedLowercase.contains("wi-fi")
            } else if sawWiFi, line.hasPrefix("Device:") {
                let dev = line.dropFirst("Device:".count).trimmingCharacters(in: .whitespaces)
                return dev.isEmpty ? nil : dev
            }
        }
        return nil
    }

    /// Pure parser for `networksetup -getairportnetwork <dev>`:
    /// `Current Wi-Fi Network: HomeNet`. Nil when not on Wi-Fi or `<redacted>`.
    public static func parseAirportNetwork(_ text: String) -> String? {
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Current Wi-Fi Network:") {
                let name = line.dropFirst("Current Wi-Fi Network:".count).trimmingCharacters(in: .whitespaces)
                if name.isEmpty || name == "<redacted>" { return nil }
                return name
            }
        }
        return nil
    }

    /// The network this Mac is on, or nil when macOS will not say (Ethernet,
    /// or the query came back empty). No-throw and local-only.
    public static func currentNetworkName() async -> String? {
        let bin = "/usr/sbin/networksetup"
        guard FileManager.default.isExecutableFile(atPath: bin) else { return nil }
        guard let ports = try? await Shell.run(bin, ["-listallhardwareports"], timeout: 10), ports.ok else { return nil }
        let dev = wifiDevice(in: ports.out) ?? "en0"
        guard let net = try? await Shell.run(bin, ["-getairportnetwork", dev], timeout: 10), net.ok else { return nil }
        return parseAirportNetwork(net.out)
    }

    /// Pure parser for `networksetup -listpreferredwirelessnetworks <dev>`.
    public static func parsePreferredNetworks(_ text: String) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("Preferred networks on ") || line == "<redacted>" { continue }
            if seen.insert(line).inserted { out.append(line) }
        }
        return out
    }

    /// Saved Wi-Fi network names on this Mac, in preference order.
    public static func preferredNetworks() async -> [String] {
        let bin = "/usr/sbin/networksetup"
        guard FileManager.default.isExecutableFile(atPath: bin) else { return [] }
        guard let ports = try? await Shell.run(bin, ["-listallhardwareports"], timeout: 10), ports.ok else { return [] }
        let dev = wifiDevice(in: ports.out) ?? "en0"
        guard let r = try? await Shell.run(bin, ["-listpreferredwirelessnetworks", dev], timeout: 10), r.ok else { return [] }
        return parsePreferredNetworks(r.out)
    }

    /// Reads the saved Wi-Fi password for `ssid` from Dr Robot's own user Keychain
    /// entry first (no admin prompt), falling back to macOS System Keychain.
    public static func wifiPassword(ssid: String) async -> String? {
        if let cached = loadSavedPassword(ssid: ssid) { return cached }
        let bin = "/usr/bin/security"
        guard FileManager.default.isExecutableFile(atPath: bin), !ssid.isEmpty else { return nil }
        guard let r = try? await Shell.run(bin, ["find-generic-password", "-ga", ssid, "-w"], timeout: 30),
              r.ok else { return nil }
        let pw = r.out.trimmingCharacters(in: .newlines)
        guard !pw.isEmpty else { return nil }
        savePassword(ssid: ssid, password: pw)
        return pw
    }

    private static let keychainService = "local.drrobot.wifi"

    /// Saves `password` for `ssid` in the user's own login Keychain so future
    /// devices can reuse it without re-prompting for System Keychain access.
    public static func savePassword(ssid: String, password: String) {
        guard !ssid.isEmpty, !password.isEmpty, let data = password.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: ssid,
        ]
        let attrs: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            SecItemAdd(addQuery as CFDictionary, nil)
        }
    }

    public static func loadSavedPassword(ssid: String) -> String? {
        guard !ssid.isEmpty else { return nil }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: ssid,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let pw = String(data: data, encoding: .utf8),
              !pw.isEmpty else { return nil }
        return pw
    }

    public static func deleteSavedPassword(ssid: String) {
        guard !ssid.isEmpty else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: ssid,
        ]
        SecItemDelete(query as CFDictionary)
    }

    /// Connects this Mac to `ssid` using `networksetup -setairportnetwork`.
    public static func joinNetwork(ssid: String, password: String) async -> (ok: Bool, note: String) {
        let bin = "/usr/sbin/networksetup"
        guard FileManager.default.isExecutableFile(atPath: bin) else {
            return (false, "networksetup is unavailable on this Mac.")
        }
        let ports = try? await Shell.run(bin, ["-listallhardwareports"], timeout: 10)
        let dev = ports.flatMap { wifiDevice(in: $0.out) } ?? "en0"
        guard let r = try? await Shell.run(bin, ["-setairportnetwork", dev, ssid, password], timeout: 25),
              r.ok,
              !r.out.localizedLowercase.contains("failed"),
              !r.out.localizedLowercase.contains("could not find") else {
            return (false, "Saved “\(ssid)” to Keychain, but macOS could not join it right now. Check the password or join from the Wi-Fi menu.")
        }
        savePassword(ssid: ssid, password: password)
        return (true, "Saved “\(ssid)” and connected this Mac to it.")
    }

    /// Standard Android/ZXing `WIFI:` QR payload. Escapes `\`, `;`, `,`, `:`, `"`.
    public static func qrPayload(ssid: String, password: String) -> String {
        func esc(_ s: String) -> String {
            var out = ""
            for ch in s {
                if ["\\", ";", ",", ":", "\""].contains(ch) { out.append("\\") }
                out.append(ch)
            }
            return out
        }
        return "WIFI:T:WPA;S:\(esc(ssid));P:\(esc(password));;"
    }
}

extension Wireless {
    /// Sends the Mac's Wi-Fi credentials to a USB-connected Android 11+ phone
    /// via `cmd wifi connect-network`. Turns Wi-Fi ON first and retries WPA3
    /// if WPA2 is rejected. Password is never written to the audit log or UI.
    public static func joinMacWifiOverUSB(adb: Adb, serial: String, ssid: String, password: String, dataDir: String) async -> Outcome {
        let audit = Audit(dataDir: dataDir)
        _ = await adb.shell(serial, ["cmd", "wifi", "set-wifi-enabled", "enabled"], timeout: 10)

        var lastOut = ""
        var lastCode: Int32 = 1
        for security in ["wpa2", "wpa3"] {
            guard let r = await adb.shell(serial, ["cmd", "wifi", "connect-network", ssid, security, password], timeout: 20) else {
                return Outcome(ok: false, addr: nil, serial: serial, note: "Could not reach the phone over USB — scan the QR code above instead.")
            }
            lastCode = r.code
            lastOut = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = lastOut.localizedLowercase
            if r.ok && !lower.contains("error") && !lower.contains("fail") && !lower.contains("exception") && !lower.contains("unknown command") {
                let note = "Asked the phone to join “\(ssid)” over USB (\(security.uppercased()))."
                audit.record(AuditEvent(serial: serial, fixID: "wifi-join", phase: "wireless",
                                        command: ["cmd", "wifi", "connect-network", ssid, security, "<redacted>"], exitCode: r.code, ok: true, verified: nil, note: note))
                return Outcome(ok: true, addr: nil, serial: serial, note: note)
            }
        }

        let safeDetail = lastOut
            .replacingOccurrences(of: password, with: "<redacted>")
            .components(separatedBy: .newlines)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? ""
        let detailSuffix = safeDetail.isEmpty ? "" : " (\(safeDetail))"
        let note = "The phone could not join automatically over USB\(detailSuffix) — scan the QR code or use Copy Name / Copy Password + Open Wi-Fi Settings."
        audit.record(AuditEvent(serial: serial, fixID: "wifi-join", phase: "wireless",
                                command: ["cmd", "wifi", "connect-network", ssid, "wpa2/wpa3", "<redacted>"], exitCode: lastCode, ok: false, verified: nil, note: note))
        return Outcome(ok: false, addr: nil, serial: serial, note: note)
    }

    /// Opens Android's System Update screen over USB (falling back to About Phone
    /// on OEMs that hide SYSTEM_UPDATE_SETTINGS).
    public static func openSystemUpdateOnPhone(adb: Adb, serial: String, dataDir: String) async -> Bool {
        let audit = Audit(dataDir: dataDir)
        for action in ["android.settings.SYSTEM_UPDATE_SETTINGS", "android.settings.DEVICE_INFO_SETTINGS"] {
            if let r = await adb.shell(serial, ["am", "start", "-a", action], timeout: 10),
               r.ok,
               !r.out.localizedLowercase.contains("error:"),
               !r.out.localizedLowercase.contains("unable to resolve") {
                audit.record(AuditEvent(serial: serial, fixID: "system-update", phase: "triage",
                                        command: ["am", "start", "-a", action], exitCode: r.code, ok: true, verified: nil, note: "Opened \(action) on phone."))
                return true
            }
        }
        return false
    }

    /// Opens Android's Security & Play System Update screen over USB.
    public static func openSecuritySettingsOnPhone(adb: Adb, serial: String, dataDir: String) async -> Bool {
        let audit = Audit(dataDir: dataDir)
        guard let r = await adb.shell(serial, ["am", "start", "-a", "android.settings.SECURITY_SETTINGS"], timeout: 10),
              r.ok,
              !r.out.localizedLowercase.contains("error:") else {
            return false
        }
        audit.record(AuditEvent(serial: serial, fixID: "security-settings", phase: "triage",
                                command: ["am", "start", "-a", "android.settings.SECURITY_SETTINGS"], exitCode: r.code, ok: true, verified: nil, note: "Opened SECURITY_SETTINGS on phone."))
        return true
    }

    /// Opens Android's Wi-Fi Settings screen over USB so users on low-end phones
    /// without QR camera scanning can tap the network and paste/type the password.
    public static func openWifiSettingsOnPhone(adb: Adb, serial: String) async -> Bool {
        guard let r = await adb.shell(serial, ["am", "start", "-a", "android.settings.WIFI_SETTINGS"], timeout: 10) else {
            return false
        }
        return r.ok
    }

    /// Reads the phone's currently connected Wi-Fi SSID from `cmd wifi status`.
    public static func phoneWifiSSID(adb: Adb, serial: String) async -> String? {
        let res = await adb.capture(serial, ["cmd", "wifi", "status"], timeout: 10)
        guard res.ok else { return nil }
        for raw in res.text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            // Formats: `Wifi is connected to "HomeNet"` or `SSID: "HomeNet"`
            if let range = line.range(of: "connected to \"") {
                let rest = line[range.upperBound...]
                if let end = rest.firstIndex(of: "\"") {
                    let s = String(rest[..<end])
                    if !s.isEmpty && s != "<unknown ssid>" { return s }
                }
            }
            if line.hasPrefix("SSID:") {
                let s = line.dropFirst("SSID:".count)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                if !s.isEmpty && s != "<unknown ssid>" { return s }
            }
        }
        return nil
    }

    /// Reads the phone's active Wi-Fi SSID and opens Wi-Fi Settings so the user
    /// can tap the gear icon → Share (QR code) to view the password.
    public static func openPhoneWifiForShare(adb: Adb, serial: String, dataDir: String) async -> (opened: Bool, ssid: String?) {
        let ssid = await phoneWifiSSID(adb: adb, serial: serial)
        let opened = await openWifiSettingsOnPhone(adb: adb, serial: serial)
        Audit(dataDir: dataDir).record(AuditEvent(serial: serial, fixID: "wifi-import", phase: "wireless",
                                                  command: ["am", "start", "-a", "android.settings.WIFI_SETTINGS"],
                                                  exitCode: opened ? 0 : 1, ok: opened, verified: nil,
                                                  note: "Opened phone Wi-Fi Settings for credential import."))
        return (opened, ssid)
    }
}
