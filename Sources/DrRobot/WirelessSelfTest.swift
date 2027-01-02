import Foundation
import DrRobotCore

/// Wireless pairing, end to end, against the fake phone: the mdns parser, the
/// argument shapes refused before anything runs, the pair → connect → verify
/// sequence with its audit lines, the honest refusals (wrong code, no offers,
/// two offers, mdns-less network), and the CLI's consent-first exit codes.
extension SelfTest {
    static func wirelessChecks(temp: String, check record: (Bool, String, String) -> Void,
                               section: (String) -> Void) async {
        func check(_ cond: Bool, _ name: String, _ detail: String = "") { record(cond, name, detail) }

        section("Wireless")

        // --- parsers -----------------------------------------------------------------
        let mdns = """
        List of MDNS services:
        \tabd-3050-c65df092._adb-tls-pairing._tcp.\t192.168.1.42:37123
        \tabd-3050-8a92ebd2._adb-tls-connect._tcp.\t192.168.1.42:41559
        not a service
        \tbroken._adb-tls-pairing._tcp.\tnot-an-address
        """
        check(Wireless.deviceKey("adb-3050-c65df092._adb-tls-pairing._tcp.") == "adb-3050"
              && Wireless.deviceKey("adb-3050-8a92ebd2._adb-tls-connect._tcp.") == "adb-3050",
              "deviceKey: both services of one phone share the device id")
        let parsed = Wireless.parseServices(mdns)
        check(parsed.pairing.count == 1 && parsed.pairing[0].addr == "192.168.1.42:37123"
              && parsed.connectable.count == 1 && parsed.connectable[0].addr == "192.168.1.42:41559",
              "parseServices: pairing and connectable offers, noise skipped", "\(parsed)")
        check(Wireless.parseServices("").pairing.isEmpty && Wireless.parseServices("").connectable.isEmpty
              && Wireless.parseServices("garbage\nlines").pairing.isEmpty,
              "parseServices: an empty or noisy network parses to nothing")

        check(MacWifi.parseAirportNetwork("Current Wi-Fi Network: HomeNet\n") == "HomeNet"
              && MacWifi.parseAirportNetwork("You are not associated with an AirPort wireless client.\n") == nil,
              "parseAirportNetwork: the name, or nil when not on Wi-Fi")
        check(MacWifi.wifiDevice(in: "Hardware Port: Wi-Fi\nDevice: en0\nEthernet Address: a4\n") == "en0"
              && MacWifi.wifiDevice(in: "Hardware Port: Ethernet\nDevice: en1\n") == nil,
              "wifiDevice: the Device line after the Wi-Fi port")

        let (wl, _) = Adb.parseDevices("192.168.1.42:41559\tdevice product:abc model:Test device:abc transport_id:2\n")
        check(wl.count == 1 && wl[0].serial == "192.168.1.42:41559" && wl[0].state == .ready && wl[0].model == "Test",
              "parseDevices: a wireless serial parses like any other")
        check(Wireless.validAddr("192.168.1.42:37123") != nil && Wireless.validAddr("[::1]:5555") != nil
              && Wireless.validAddr("192.168.1.42") == nil && Wireless.validAddr("host:") == nil
              && Wireless.validAddr("host:99999") == nil,
              "validAddr: host with a real port, or nothing")

        // --- engine: the pairing flow on the fake phone --------------------------------
        let d = temp + "/wifi-data"
        let f = FakeAdb()
        f.mdnsOutput = mdns
        f.expectedPairingCode = "483209"
        let adb = Adb(transport: f)

        let badCode = await Wireless.pair(adb: adb, code: "12ab", addr: nil, dataDir: d)
        check(!badCode.ok && f.calls.isEmpty,
              "pair: a malformed code is refused before anything runs", badCode.note)
        let wrongCode = await Wireless.pair(adb: adb, code: "111111", addr: "192.168.1.42:37123", dataDir: d)
        check(!wrongCode.ok && wrongCode.addr == "192.168.1.42:37123"
              && !f.issued(["pair", "192.168.1.42:37123", "483209"]),
              "pair: a wrong code fails at the pair step and says to fetch a fresh one", wrongCode.note)

        let paired = await Wireless.pair(adb: adb, code: " 483209 ", addr: nil, dataDir: d)
        check(paired.ok && paired.serial == "192.168.1.42:41559"
              && f.issued(["pair", "192.168.1.42:37123", "483209"])
              && f.issued(["connect", "192.168.1.42:41559"]),
              "pair: the single offer is picked by name, paired on the pairing port, connected on the command port", paired.note)
        check(!f.issued(["connect", "192.168.1.42:37123"]),
              "pair: the pairing port is never used for commands")
        let hostCommands = f.calls.filter { $0.first == "pair" || $0.first == "connect" }
        check(hostCommands.count == 3
              && !f.calls.contains(where: { $0.count >= 2 && $0[0] == "-s" }),
              "pair: exactly the pair and connect commands — no shell ever touched the phone", "\(f.calls)")

        let audit = Audit(dataDir: d).recent(limit: 30)
        check(audit.contains { $0.phase == "wireless" && $0.fixID == "wifi-pair" && $0.ok
                && $0.command == ["pair", "192.168.1.42:37123", "483209"] }
              && audit.contains { $0.phase == "wireless-verify" && $0.verified == true }
              && audit.contains { $0.fixID == "wifi-pair" && !$0.ok && $0.command == nil }
              && audit.contains { $0.fixID == "wifi-pair" && !$0.ok && $0.command != nil },
              "audit: refusals, the wrong-code pair, the pair, the connect and the verify all have lines", "\(audit.count) events")

        // --- the reconnect path ---------------------------------------------------------
        f.wirelessAddr = nil
        let reconnect = await Wireless.connect(adb: adb, addr: "192.168.1.42:41559", dataDir: d)
        check(reconnect.ok && reconnect.serial == "192.168.1.42:41559"
              && f.issued(["connect", "192.168.1.42:41559"]),
              "connect: the reconnect path verifies the listing too", reconnect.note)
        let badAddr = await Wireless.connect(adb: adb, addr: "no-port", dataDir: d)
        check(!badAddr.ok && !f.calls.contains { $0 == ["connect", "no-port"] },
              "connect: an address without a port never reaches adb", badAddr.note)

        // --- honest refusals --------------------------------------------------------------
        let f2 = FakeAdb()
        f2.mdnsUnavailable = true
        let hidden = await Wireless.discover(adb: Adb(transport: f2))
        check(!hidden.mdnsWorking && hidden.note != nil,
              "discover: an mdns-less network says so, with the by-hand path", hidden.note ?? "nil")
        let blind = await Wireless.pair(adb: Adb(transport: f2), code: "483209", addr: nil, dataDir: d)
        check(!blind.ok, "pair: with no discovery and no address, refused with guidance", blind.note)
        let f3 = FakeAdb()
        f3.mdnsOutput = "\tabd-x._adb-tls-pairing._tcp.\t192.168.1.42:37123\n\tabd-y._adb-tls-pairing._tcp.\t192.168.1.99:38111\n"
        let ambiguous = await Wireless.pair(adb: Adb(transport: f3), code: "483209", addr: nil, dataDir: d)
        check(!ambiguous.ok && ambiguous.note.contains("192.168.1.99:38111"),
              "pair: two offers at once refuse and name them", ambiguous.note)

        // --- command line: consent first, hermetically ---------------------------------
        // DRROBOT_ADB pointed at /bin/echo: a real adb would reach the real network,
        // and echo answers every command with success and no devices — deterministic.
        let cliData = temp + "/wifi-cli"
        setenv("DRROBOT_ADB", "/bin/echo", 1)
        defer { unsetenv("DRROBOT_ADB") }
        let noConsent = await Cli().wifi(Args(["--pair", "--code", "123456", "--data-dir", cliData],
                                              optionsWithValue: Cli.optionsWithValue))
        check(noConsent == 4,
              "WIFI cli: pairing without the reading permission stops with exit code 4", "exit \(noConsent)")
        let badFlag = await Cli().wifi(Args(["--pair", "--code", "12x", "--consent", "--data-dir", cliData],
                                            optionsWithValue: Cli.optionsWithValue))
        check(badFlag == 2, "WIFI cli: a malformed code is a usage error, exit code 2", "exit \(badFlag)")
        let nothingThere = await Cli().wifi(Args(["--pair", "--code", "123456", "--consent", "--data-dir", cliData],
                                                 optionsWithValue: Cli.optionsWithValue))
        check(nothingThere == 3,
              "WIFI cli: nothing advertising on the network is exit code 3 with guidance", "exit \(nothingThere)")
        let status = await Cli().wifi(Args(["--data-dir", cliData], optionsWithValue: Cli.optionsWithValue))
        check(status == 0, "WIFI cli: plain status reads nothing and exits 0", "exit \(status)")
    }
}
