import Foundation
import DrRobotCore

/// Screenshots, end to end, against the fake phone: the consent gate, the capture, the
/// verification before anything is saved, the file's permissions, the manifest, the audit line,
/// and — the point of the whole binary path — that the PNG bytes arrive byte for byte.
extension SelfTest {
    static func screenshotChecks(temp: String, check record: (Bool, String, String) -> Void,
                                 section: (String) -> Void) async {
        func check(_ cond: Bool, _ name: String, _ detail: String = "") { record(cond, name, detail) }
        let fm = FileManager.default

        section("Screenshots")

        // --- plumbing: a binary command's bytes survive the round trip -------------
        let f = FakeAdb()
        let adb = Adb(transport: f)
        let (png, pngNote) = await adb.screencap(f.serial)
        check(png == f.screenshotPNG && pngNote == nil,
              "screencap: PNG bytes come back byte for byte through the transport",
              "\(png?.count ?? 0) vs \(f.screenshotPNG.count) bytes, note \(pngNote ?? "nil")")
        let dims = png.flatMap { Adb.pngSize($0) }
        check(dims?.width == 24 && dims?.height == 24, "pngSize: width and height read from the IHDR", "\(String(describing: dims))")
        check(Adb.pngSize(Data("adb: device not found".utf8)) == nil && Adb.pngSize(Data()) == nil,
              "pngSize: an adb error or empty output is not a picture")

        // --- consent: its own permission, not the phone's --------------------------
        let d = temp + "/shot-data"
        let folder = temp + "/shots"
        Paths.ensure(folder)
        let listed = await adb.listDevices()
        guard let device = listed.devices.first else { check(false, "fake phone connected for the screenshot checks"); return }

        let refused = await Screenshots.take(serial: device.serial, model: "Test", folder: folder,
                                              adb: adb, dataDir: d, consent: false)
        let nothingWritten = ((try? fm.contentsOfDirectory(atPath: folder))?.isEmpty ?? true)
        check(!refused.ok && refused.path == nil && nothingWritten,
              "Screenshots: without the permission nothing is captured",
              "\(refused.note)")
        // The refusal itself is in the audit log: a refused capture is worth a line too.
        let audit0 = Audit(dataDir: d).recent()
        check(audit0.count == 1 && audit0[0].fixID == "screenshot" && audit0[0].ok == false && audit0[0].command == nil,
              "Screenshots: a refused capture is recorded, with no command")

        Consent.grantScreenshots(dataDir: d)
        check(Consent.allowsScreenshots(dataDir: d) && Consent.level(dataDir: d) == .none,
              "Consent: screenshot permission stands on its own — it does not grant reading the phone")
        Consent.revokeScreenshots(dataDir: d)
        check(!Consent.allowsScreenshots(dataDir: d), "Consent: screenshot permission can be withdrawn")
        Consent.grantScreenshots(dataDir: d)

        // --- the capture ---------------------------------------------------------------
        let before = f.calls.count
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let r = await Screenshots.take(serial: device.serial, model: "SM-S928U1", folder: folder,
                                       adb: adb, dataDir: d, consent: true, date: date)
        let saved = r.path ?? ""
        check(r.ok && fm.fileExists(atPath: saved), "Screenshots: capture succeeds and the file is on disk", r.note)
        check((saved as NSString).lastPathComponent == "SM-S928U1-\(Paths.stamp(date)).png",
              "Screenshots: named <model>-<date and time>.png", (saved as NSString).lastPathComponent)
        let bytes = fm.contents(atPath: saved) ?? Data()
        check(bytes == f.screenshotPNG && bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]),
              "Screenshots: the saved file is the PNG that was sent, with its magic bytes")
        check(r.width == 24 && r.height == 24 && r.bytes == Int64(f.screenshotPNG.count),
              "Screenshots: the outcome reports the size and dimensions", "\(r.width ?? 0)×\(r.height ?? 0)")
        let perms = ((try? fm.attributesOfItem(atPath: saved))?[.posixPermissions] as? Int) ?? 0
        check(perms & 0o777 == 0o600, "Screenshots: the file is private to this user (0600)",
              String(perms & 0o777, radix: 8))
        let dirPerms = ((try? fm.attributesOfItem(atPath: temp + "/shot-data/screenshots"))?[.posixPermissions] as? Int) ?? 0
        check(dirPerms & 0o077 == 0, "Screenshots: the manifest folder is private to this user",
              String(dirPerms & 0o777, radix: 8))

        let newCalls = Array(f.calls.dropFirst(before))
        check(newCalls == [["exec-out", "screencap", "-p"]],
              "Screenshots: exactly one command reached the phone — exec-out screencap -p — and nothing else",
              newCalls.map { $0.joined(separator: " ") }.joined(separator: " | "))
        check(!newCalls.contains { $0.first == "shell" }, "Screenshots: capture writes nothing to the phone")

        // --- manifest and audit -----------------------------------------------------------
        let history = Screenshots.history(dataDir: d)
        check(history.count == 1 && history[0].path == saved && history[0].serial == f.serial
              && history[0].model == "SM-S928U1" && history[0].width == 24,
              "ShotStore: the shot is in the manifest with its details", "\(history.count) rows")
        let audit = Audit(dataDir: d).recent()
        check(audit.count == 2 && audit[0].ok && audit[0].verified == true
              && audit[0].command == ["-s", f.serial, "exec-out", "screencap", "-p"] && audit[0].phase == "screenshot"
              && audit[0].note.contains("SM-S928U1-"),
              "Screenshots: the audit log has the exact adb command and the saved path", "\(audit.first.map { "\($0)" } ?? "")")

        // --- failure shapes: never a broken .png -------------------------------------------
        let f2 = FakeAdb()
        f2.screencapFailure = ShellDataResult(data: Data(), err: "adb: device offline", code: 1)
        let (bad, badNote) = await Adb(transport: f2).screencap(f2.serial)
        check(bad == nil && (badNote?.contains("offline") ?? false), "screencap: an adb error is reported, not saved", badNote ?? "nil")
        f2.screencapFailure = ShellDataResult(data: Data("error: could not take screenshot".utf8), err: "", code: 0)
        let o2 = await Screenshots.take(serial: f2.serial, model: "X", folder: folder, adb: Adb(transport: f2), dataDir: d, consent: true)
        check(!o2.ok && !fm.fileExists(atPath: folder + "/X-\(Paths.stamp()).png"),
              "Screenshots: text that is not a picture is refused before anything is written", o2.note)
        f2.screencapFailure = ShellDataResult(data: Data(), err: "", code: 0)
        let o3 = await Screenshots.take(serial: f2.serial, model: "X", folder: folder, adb: Adb(transport: f2), dataDir: d, consent: true)
        check(!o3.ok, "Screenshots: an empty capture is refused", o3.note)
        check(Screenshots.history(dataDir: d).count == 1, "Screenshots: failed captures leave the manifest unchanged")

        // --- the app's entry point gates on the phone's state -------------------------------
        let offline = AndroidDevice(serial: f.serial, state: .offline)
        let o4 = await Screenshots.capture(adb: adb, device: offline, folder: folder, dataDir: d)
        check(!o4.ok && !(o4.note ?? "").isEmpty, "Screenshots.capture: a phone that is not ready is refused", "\(o4.note)")

        // --- command line ---------------------------------------------------------------
        let cliFolder = temp + "/cli-shots"
        let otherData = temp + "/shot-data-2"
        let noConsent = await Cli().screenshot(Args(["--out", cliFolder, "--data-dir", otherData], optionsWithValue: Cli.optionsWithValue))
        check(noConsent == 4 && !fm.fileExists(atPath: cliFolder),
              "SCREENSHOT cli: without the permission it stops with exit code 4 and captures nothing", "exit \(noConsent)")
        let granted = await Cli().consent(Args(["--screenshots", "--data-dir", otherData], optionsWithValue: Cli.optionsWithValue))
        check(granted == 0 && Consent.allowsScreenshots(dataDir: otherData), "CONSENT cli: --screenshots grants the permission")
        let revoked = await Cli().consent(Args(["--revoke-screenshots", "--data-dir", otherData], optionsWithValue: Cli.optionsWithValue))
        check(revoked == 0 && !Consent.allowsScreenshots(dataDir: otherData), "CONSENT cli: --revoke-screenshots withdraws it")
    }
}
