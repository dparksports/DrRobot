import Foundation

/// What was moved out of the way, and how to put it back. Nothing is ever deleted.
public struct QuarantineRecord: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    public var originalPath: String
    public var storedPath: String
    public var name: String
    public var size: Int64
    public var modified: Date?
    public var permissions: Int
    public var sha256: String?
    public var date: Date
    public var reason: String

    public init(id: String, originalPath: String, storedPath: String, name: String, size: Int64, modified: Date?,
                permissions: Int, sha256: String? = nil, date: Date = Date(), reason: String) {
        self.id = id
        self.originalPath = originalPath
        self.storedPath = storedPath
        self.name = name
        self.size = size
        self.modified = modified
        self.permissions = permissions
        self.sha256 = sha256
        self.date = date
        self.reason = reason
    }
}

/// The quarantine manifest. Same discipline as `DebloatStore`: NSLock, ISO-8601 JSON, atomic writes.
public final class QuarantineStore: @unchecked Sendable {
    let path: String
    private let lock = NSLock()

    public init(dataDir: String) {
        path = dataDir + "/quarantine/records.json"
    }

    public func load() -> [QuarantineRecord] {
        lock.lock(); defer { lock.unlock() }
        return decode()
    }

    public func add(_ record: QuarantineRecord) {
        lock.lock(); defer { lock.unlock() }
        var all = decode()
        all.removeAll { $0.id == record.id }
        all.append(record)
        save(all)
    }

    public func remove(id: String) {
        lock.lock(); defer { lock.unlock() }
        save(decode().filter { $0.id != id })
    }

    private func decode() -> [QuarantineRecord] {
        guard let d = FileManager.default.contents(atPath: path) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([QuarantineRecord].self, from: d)) ?? []
    }

    private func save(_ records: [QuarantineRecord]) {
        Paths.ensure((path as NSString).deletingLastPathComponent)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        if let d = try? enc.encode(records) {
            try? d.write(to: URL(fileURLWithPath: path), options: .atomic)
        }
    }
}

/// Moving a flagged file out of the way, and back. Every move is written to the audit
/// log before it happens, and nothing is ever deleted.
public enum Quarantine {
    public static let notConsentedNote = "Dr Robot is not allowed to look at files on this Mac yet — give it permission first."

    static func dir(_ dataDir: String) -> String { dataDir + "/quarantine/" + FileScan.key }

    public static func records(dataDir: String) -> [QuarantineRecord] {
        QuarantineStore(dataDir: dataDir).load().sorted { $0.date > $1.date }
    }

    public static func move(_ verdict: FileVerdict, dataDir: String) -> FileActionOutcome {
        move(id: verdict.id, path: verdict.path, reason: verdict.signals.map(\.title).joined(separator: "; "),
             allowed: verdict.canQuarantine, dataDir: dataDir)
    }

    public static func move(_ item: StartupItem, dataDir: String) -> FileActionOutcome {
        move(id: item.id, path: item.path, reason: item.signals.map(\.title).joined(separator: "; "),
             allowed: item.canQuarantine, dataDir: dataDir)
    }

    /// By the id a scan printed: looked up in the most recent scan.
    public static func move(id: String, dataDir: String) -> FileActionOutcome {
        guard let r = FileSessionStore.latest(dataDir: dataDir) else {
            return FileActionOutcome(id: id, title: "Quarantine", ok: false,
                                     note: "There is no scan on file to look that id up in — run `DrRobot files` first.")
        }
        if let v = r.flagged.first(where: { $0.id == id }) { return move(v, dataDir: dataDir) }
        if let item = r.startupItems.first(where: { $0.id == id }) { return move(item, dataDir: dataDir) }
        return FileActionOutcome(id: id, title: "Quarantine", ok: false,
                                 note: "Nothing in the last scan has that id. Run `DrRobot files` again for current ids.")
    }

    static func move(id: String, path: String, reason: String, allowed: Bool, dataDir: String) -> FileActionOutcome {
        let name = (path as NSString).lastPathComponent
        let title = "Quarantine " + name
        func fail(_ note: String) -> FileActionOutcome { FileActionOutcome(id: id, title: title, ok: false, note: note) }
        guard allowed else {
            return fail("Dr Robot does not move this one: it belongs to the system, and changing it needs an administrator. The scan says what to do by hand.")
        }
        guard Consent.allowsReadingFiles(dataDir: dataDir) else { return fail(notConsentedNote) }

        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir) else {
            return fail("It is no longer there — it may have been moved or deleted since the scan.")
        }
        let attrs = try? fm.attributesOfItem(atPath: path)
        let perms = (attrs?[.posixPermissions] as? Int) ?? 0o644
        // The record is written before anything moves, so the way back exists whatever happens next.
        let dest = uniqueDestination(dir: dir(dataDir) + "/" + Paths.stamp(), name: name)
        let record = QuarantineRecord(id: id, originalPath: path, storedPath: dest, name: name,
                                      size: (attrs?[.size] as? NSNumber)?.int64Value ?? 0,
                                      modified: attrs?[.modificationDate] as? Date, permissions: perms, reason: reason)
        let store = QuarantineStore(dataDir: dataDir)
        store.add(record)
        let audit = Audit(dataDir: dataDir)
        audit.record(AuditEvent(serial: FileScan.key, fixID: "quarantine:" + id, phase: "apply",
                                command: ["mv", path, dest], exitCode: nil, ok: true, verified: nil, note: reason))
        do {
            Paths.ensure((dest as NSString).deletingLastPathComponent)
            try fm.moveItem(atPath: path, toPath: dest)
        } catch {
            store.remove(id: id)
            audit.record(AuditEvent(serial: FileScan.key, fixID: "quarantine:" + id, phase: "apply",
                                    command: nil, exitCode: nil, ok: false, verified: false, note: "move failed"))
            return fail("The file could not be moved: \(error.localizedDescription)")
        }
        // Not runnable while it waits here; the original permissions are in the record and come back on restore.
        if !isDir.boolValue { try? fm.setAttributes([.posixPermissions: perms & ~0o111], ofItemAtPath: dest) }
        let verified = !fm.fileExists(atPath: path) && fm.fileExists(atPath: dest)
        audit.record(AuditEvent(serial: FileScan.key, fixID: "quarantine:" + id, phase: "apply",
                                command: nil, exitCode: nil, ok: true, verified: verified,
                                note: verified ? "moved to \(FileDisplay.homeTilde(dest))" : "could not be confirmed"))
        return FileActionOutcome(id: id, title: title, ok: verified,
                                 note: verified ? "Moved to quarantine. Nothing was deleted — restore it any time with `DrRobot files --restore \(id)`."
                                                : "Moved, but Dr Robot could not confirm the result.")
    }

    public static func restore(id: String, dataDir: String) -> FileActionOutcome {
        let store = QuarantineStore(dataDir: dataDir)
        guard let record = store.load().first(where: { $0.id == id }) else {
            return FileActionOutcome(id: id, title: "Restore", ok: false, note: "That id is not in quarantine.")
        }
        let title = "Restore " + record.name
        func fail(_ note: String) -> FileActionOutcome { FileActionOutcome(id: id, title: title, ok: false, note: note) }
        let fm = FileManager.default
        guard fm.fileExists(atPath: record.storedPath) else {
            store.remove(id: id)
            return fail("The file is no longer in quarantine — it may have been deleted from there.")
        }
        // Never overwrite: if something else now sits at the original place, the file stays where it is.
        if fm.fileExists(atPath: record.originalPath) {
            return fail("Something else is now at \(FileDisplay.homeTilde(record.originalPath)). Dr Robot never overwrites, "
                        + "so the file is still at \(FileDisplay.homeTilde(record.storedPath)) — move one of them by hand.")
        }
        let audit = Audit(dataDir: dataDir)
        audit.record(AuditEvent(serial: FileScan.key, fixID: "quarantine:" + id, phase: "undo",
                                command: ["mv", record.storedPath, record.originalPath], exitCode: nil, ok: true, verified: nil, note: "restore"))
        do {
            Paths.ensure((record.originalPath as NSString).deletingLastPathComponent)
            try fm.moveItem(atPath: record.storedPath, toPath: record.originalPath)
            var attrs: [FileAttributeKey: Any] = [.posixPermissions: record.permissions]
            if let m = record.modified { attrs[.modificationDate] = m }
            try? fm.setAttributes(attrs, ofItemAtPath: record.originalPath)
        } catch {
            audit.record(AuditEvent(serial: FileScan.key, fixID: "quarantine:" + id, phase: "undo",
                                    command: nil, exitCode: nil, ok: false, verified: false, note: "move back failed"))
            return fail("The file could not be moved back: \(error.localizedDescription)")
        }
        let verified = fm.fileExists(atPath: record.originalPath) && !fm.fileExists(atPath: record.storedPath)
        if verified { store.remove(id: id) }
        audit.record(AuditEvent(serial: FileScan.key, fixID: "quarantine:" + id, phase: "undo",
                                command: nil, exitCode: nil, ok: true, verified: verified,
                                note: verified ? "back at \(FileDisplay.homeTilde(record.originalPath))" : "could not be confirmed"))
        return FileActionOutcome(id: id, title: title, ok: verified,
                                 note: verified ? "Back where it was: \(FileDisplay.homeTilde(record.originalPath))." : "Moved back, but Dr Robot could not confirm it.")
    }

    static func uniqueDestination(dir: String, name: String) -> String {
        var dest = dir + "/" + name
        var n = 2
        while FileManager.default.fileExists(atPath: dest) {
            dest = dir + "/" + name + "-" + String(n)
            n += 1
        }
        return dest
    }
}
