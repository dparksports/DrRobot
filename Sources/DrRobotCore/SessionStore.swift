import Foundation

/// Sessions live under `data/sessions/<serial>/<timestamp>/`: the parsed
/// checkup as JSON plus every raw capture as plain text beside it.
public enum SessionStore {

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    public static func sessionsDir(_ dataDir: String, _ serial: String) -> String {
        dataDir + "/sessions/" + serial
    }

    /// Saves a checkup. Returns the session directory.
    @discardableResult
    public static func save(_ c: Checkup, dataDir: String) -> String? {
        var copy = c
        let raw = copy.raw
        copy.raw = [:]
        copy.sessionDir = nil
        guard let json = try? encoder.encode(copy) else { return nil }

        // Two checkups in the same second must not share a directory.
        let base = sessionsDir(dataDir, c.device.serial) + "/" + Paths.stamp(c.startedAt)
        var dir = base
        var n = 2
        while FileManager.default.fileExists(atPath: dir) {
            dir = base + "-" + String(n)
            n += 1
        }
        Paths.ensure(dir + "/raw")
        guard FileManager.default.createFile(atPath: dir + "/checkup.json", contents: json,
                                             attributes: [.posixPermissions: 0o600]) else { return nil }
        for (name, text) in raw {
            let safe = name.replacingOccurrences(of: "/", with: "_")
            FileManager.default.createFile(atPath: dir + "/raw/" + safe + ".txt", contents: Data(text.utf8),
                                           attributes: [.posixPermissions: 0o600])
        }
        FileManager.default.createFile(atPath: sessionsDir(dataDir, c.device.serial) + "/latest.json",
                                       contents: json, attributes: [.posixPermissions: 0o600])
        return dir
    }

    public static func load(path: String) -> Checkup? {
        guard let d = FileManager.default.contents(atPath: path) else { return nil }
        var c = try? decoder.decode(Checkup.self, from: d)
        c?.sessionDir = (path as NSString).deletingLastPathComponent
        return c
    }

    public static func latest(dataDir: String, serial: String) -> Checkup? {
        load(path: sessionsDir(dataDir, serial) + "/latest.json")
    }

    /// Session directories, newest first.
    public static func list(dataDir: String, serial: String) -> [String] {
        let dir = sessionsDir(dataDir, serial)
        let items = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        return items.filter { $0 != "latest.json" }.sorted(by: { $0 > $1 }).map { dir + "/" + $0 }
    }

    /// The newest session for any phone.
    public static func latestAny(dataDir: String) -> Checkup? {
        let root = dataDir + "/sessions"
        let serials = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
        var best: (Date, Checkup)?
        for s in serials {
            if let c = latest(dataDir: dataDir, serial: s), (best == nil || c.startedAt > best!.0) {
                best = (c.startedAt, c)
            }
        }
        return best?.1
    }
}
