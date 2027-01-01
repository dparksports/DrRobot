import Foundation

/// One phone screenshot, saved on this Mac. The consent gate lives here —
/// inside the engine — so neither the CLI nor the GUI can take a picture of a
/// phone the user has not explicitly allowed it to. A screenshot is the one
/// capture that shows personal content, so it gets the same treatment as
/// reading files on this Mac: its own permission, checked before anything is
/// captured, and every capture recorded in the audit log.
///
/// The capture itself (`adb exec-out screencap -p`) is read-only: nothing is
/// written on the phone, and the picture lands only in the folder the user
/// chose, never uploaded.
public enum Screenshots {

    public struct Outcome: Sendable {
        public let ok: Bool
        public let path: String?
        public let width: Int?
        public let height: Int?
        public let bytes: Int64
        public let note: String
    }

    /// Where new shots go, when the user has not chosen a folder: with the
    /// pictures, where people look for them — not buried in Application Support.
    public static func defaultFolder() -> String {
        let home = NSHomeDirectory()
        return home + "/Pictures/DrRobot Screenshots"
    }

    /// Reads back the shots already saved, newest first — the history card is
    /// populated from launch, the same way the Mac-files screen shows the last
    /// scan. The manifest is the source of truth; a file deleted in Finder
    /// simply drops out.
    public static func history(dataDir: String) -> [Shot] {
        ShotStore(dataDir: dataDir).load()
    }

    /// The main flow: gate → capture → verify → save (0600) → manifest → audit.
    /// `sessionID` links a triage shot to the checkup it belongs to; ordinary
    /// shots pass nil and stay unlinked, exactly as before.
    public static func take(serial: String, model: String, folder: String, adb: Adb,
                            dataDir: String, consent: Bool, sessionID: String? = nil,
                            date: Date = Date()) async -> Outcome {
        let audit = Audit(dataDir: dataDir)
        func refuse(_ note: String) -> Outcome {
            audit.record(AuditEvent(serial: serial, fixID: "screenshot", phase: "screenshot",
                                    command: nil, exitCode: nil, ok: false, verified: nil, note: note))
            return Outcome(ok: false, path: nil, width: nil, height: nil, bytes: 0, note: note)
        }

        guard consent else {
            return refuse("Dr Robot is not allowed to take screenshots yet — give it permission first.")
        }

        // Capture, then verify before anything is written: an adb error message
        // must never be saved as a .png.
        let (png, note) = await adb.screencap(serial)
        guard let png else { return refuse(note ?? "adb unreachable or timed out") }
        guard let dims = Adb.pngSize(png) else { return refuse("the phone sent something that is not a picture") }

        let fm = FileManager.default
        let dir = (folder as NSString).expandingTildeInPath
        Paths.ensure(dir)
        let name = "\(model.isEmpty ? "phone" : model)-\(Paths.stamp(date)).png"
        let path = dir + "/" + name
        guard fm.createFile(atPath: path, contents: png, attributes: [.posixPermissions: 0o600]) else {
            return refuse("could not save the screenshot to \(FileDisplay.homeTilde(dir)) — does the folder exist, and can Dr Robot write there?")
        }

        ShotStore(dataDir: dataDir).append(Shot(date: date, serial: serial, model: model,
                                                path: path, bytes: Int64(png.count),
                                                width: dims.width, height: dims.height,
                                                sessionID: sessionID))
        audit.record(AuditEvent(serial: serial, fixID: "screenshot", phase: "screenshot",
                                command: ["-s", serial, "exec-out", "screencap", "-p"],
                                exitCode: 0, ok: true, verified: true,
                                note: String(FileDisplay.homeTilde(path).prefix(300))))
        return Outcome(ok: true, path: path, width: dims.width, height: dims.height,
                       bytes: Int64(png.count),
                       note: "Saved to \(FileDisplay.homeTilde(path))")
    }

    /// The entry point the app uses. Checks the consent sentinel and the phone's
    /// state here, in the engine — so the GUI cannot capture a screen the user
    /// has not allowed, even by accident.
    public static func capture(adb: Adb, device: AndroidDevice, folder: String,
                               dataDir: String, sessionID: String? = nil) async -> Outcome {
        guard device.state == .ready else {
            return Outcome(ok: false, path: nil, width: nil, height: nil, bytes: 0,
                           note: "Accept the USB-debugging prompt on the phone, then try again.")
        }
        return await take(serial: device.serial, model: device.model, folder: folder,
                          adb: adb, dataDir: dataDir,
                          consent: Consent.allowsScreenshots(dataDir: dataDir), sessionID: sessionID)
    }

    /// True when the file is still there. A shot deleted in Finder should read as
    /// missing, not as a broken thumbnail.
    public static func fileExists(_ shot: Shot) -> Bool {
        FileManager.default.fileExists(atPath: shot.path)
    }
}

// MARK: - manifest

/// One line of `screenshots/manifest.jsonl`, appended per shot — the same
/// append-only ledger style as the audit log, never rewritten.
public struct Shot: Codable, Sendable, Equatable, Identifiable {
    public let date: Date
    public let serial: String
    public let model: String
    public let path: String
    public let bytes: Int64
    public var width: Int?
    public var height: Int?
    /// The checkup session this shot was taken for, when it came from the
    /// triage flow. Shots taken on their own stay unlinked — older manifest
    /// lines decode this as nil.
    public var sessionID: String?
    /// Identifies the shot for SwiftUI lists.
    public var id: String { path }

    public init(date: Date, serial: String, model: String, path: String, bytes: Int64,
                width: Int? = nil, height: Int? = nil, sessionID: String? = nil) {
        self.date = date
        self.serial = serial
        self.model = model
        self.path = path
        self.bytes = bytes
        self.width = width
        self.height = height
        self.sessionID = sessionID
    }

    public var fileName: String { (path as NSString).lastPathComponent }
    public var displayFolder: String { FileDisplay.homeTilde((path as NSString).deletingLastPathComponent) }
}

/// The manifest store: append on take, read on launch.
public struct ShotStore {
    let path: String

    public init(dataDir: String) {
        path = dataDir + "/screenshots/manifest.jsonl"
    }

    public func load() -> [Shot] {
        guard let text = FileManager.default.contents(atPath: path).flatMap({ String(data: $0, encoding: .utf8) }) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return lines(text).reversed().compactMap { try? dec.decode(Shot.self, from: Data($0.utf8)) }
    }

    public func append(_ shot: Shot) {
        let fm = FileManager.default
        Paths.ensure((path as NSString).deletingLastPathComponent)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys]
        guard var line = try? enc.encode(shot) else { return }
        line.append(0x0A)
        if let h = FileHandle(forWritingAtPath: path) {
            h.seekToEndOfFile()
            h.write(line)
            h.closeFile()
        } else {
            fm.createFile(atPath: path, contents: line, attributes: [.posixPermissions: 0o600])
        }
    }
}
