import Foundation

public enum DebloatAction: String, Codable, Sendable {
    /// `pm disable-user --user 0` — the app disappears but is easy to turn back on.
    case disable
    /// `pm uninstall --user 0` — gone for the primary user; the system copy stays.
    case uninstall

    public var title: String {
        switch self {
        case .disable: return "Turn off"
        case .uninstall: return "Remove"
        }
    }
}

/// Same on-disk shape as DataHog's `debloat_history.json`, so an existing
/// history can be dropped in and Dr Robot keeps the undo paths.
public struct DebloatRecord: Codable, Sendable, Identifiable, Equatable {
    public var packageID: String
    public var name: String
    public var action: DebloatAction
    public var serial: String
    public var date: Date
    public var canRestore: Bool
    public var note: String
    public var id: String { packageID + "@" + serial }

    public init(packageID: String, name: String, action: DebloatAction,
                serial: String, date: Date = Date(), canRestore: Bool, note: String = "") {
        self.packageID = packageID
        self.name = name
        self.action = action
        self.serial = serial
        self.date = date
        self.canRestore = canRestore
        self.note = note
    }
}

/// Debloat history — powers Undo and the "app came back after an update"
/// re-check. NSLock + ISO8601 JSON + atomic writes under the data dir.
public final class DebloatStore: @unchecked Sendable {
    let path: String
    private let lock = NSLock()

    public init(dataDir: String) {
        path = dataDir + "/debloat_history.json"
    }

    public func load() -> [DebloatRecord] {
        lock.lock(); defer { lock.unlock() }
        return decode()
    }

    /// Keeps the most recent record per package + phone.
    public func record(_ record: DebloatRecord) {
        lock.lock(); defer { lock.unlock() }
        var all = decode()
        all.removeAll { $0.id == record.id }
        all.append(record)
        encode(all)
    }

    public func clear(packageID: String, serial: String) {
        lock.lock(); defer { lock.unlock() }
        var all = decode()
        all.removeAll { $0.packageID == packageID && $0.serial == serial }
        encode(all)
    }

    /// Packages removed on this phone that are installed for the user again
    /// (e.g. after an OTA re-provisioned them).
    public func reappeared(presentPackageIDs: Set<String>, serial: String) -> [DebloatRecord] {
        load().reappeared(presentPackageIDs: presentPackageIDs, serial: serial)
    }

    public func records(forSerial serial: String) -> [DebloatRecord] {
        load().filter { $0.serial == serial }.sorted { $0.date > $1.date }
    }

    private func decode() -> [DebloatRecord] {
        guard let d = FileManager.default.contents(atPath: path) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([DebloatRecord].self, from: d)) ?? []
    }

    private func encode(_ records: [DebloatRecord]) {
        Paths.ensure((path as NSString).deletingLastPathComponent)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        if let d = try? enc.encode(records) {
            try? d.write(to: URL(fileURLWithPath: path), options: .atomic)
        }
    }
}

extension Array where Element == DebloatRecord {
    /// Packages removed on this phone that are present again (e.g. after an
    /// OTA re-provisioned them) — the "came back after an update" evidence.
    public func reappeared(presentPackageIDs: Set<String>, serial: String) -> [DebloatRecord] {
        filter { $0.serial == serial && presentPackageIDs.contains($0.packageID) }
    }
}

/// Turns profile matches into fixes and records. A finding carries a placeholder
/// (`debloat:<pkg>`); the executor resolves it for the mode's chosen action.
public enum Debloat {
    public static let ruleID = "DEBLOAT"

    /// Recommended and Careful turn apps off; Aggressive removes them for the user.
    public static func defaultAction(for mode: FixMode) -> DebloatAction {
        mode == .aggressive ? .uninstall : .disable
    }

    public static func placeholder(for packageID: String, entry: BloatEntry) -> Fix {
        Fix(id: "debloat:" + packageID, title: entry.name, detail: entry.detail,
            cls: .reversible, rule: ruleID, subject: packageID)
    }

    /// Fills in commands for the chosen action. Nil for a package Dr Robot must never touch.
    public static func resolve(_ fix: Fix, action: DebloatAction, entry: BloatEntry? = nil,
                               isSystem: Bool = true) -> Fix? {
        guard fix.rule == ruleID, let pkg = fix.subject, !BloatProfile.neverTouch.contains(pkg) else { return nil }
        let entry = entry ?? BloatProfile.entry(for: pkg)
        var f = fix
        f.id = "debloat:" + action.rawValue + ":" + pkg
        f.cautionNote = entry?.caution
        switch action {
        case .disable:
            f.title = "Turn off \(entry?.name ?? pkg)"
            f.commands = [["pm", "disable-user", "--user", "0", pkg]]
            f.undo = [["pm", "enable", pkg]]
            f.verify = .packageDisabled(pkg)
        case .uninstall:
            f.title = "Remove \(entry?.name ?? pkg) for this user"
            f.commands = [["pm", "uninstall", "--user", "0", pkg]]
            // A /data app's APK is deleted outright — only a system copy can be reinstalled.
            f.undo = isSystem ? [["cmd", "package", "install-existing", pkg]] : []
            f.verify = .packageAbsent(pkg)
        }
        return f
    }

    /// Restorable when the APK survives the action: disables always, removals
    /// only when the APK lives on a system partition.
    public static func record(for fix: Fix, action: DebloatAction, serial: String, isSystem: Bool) -> DebloatRecord {
        DebloatRecord(packageID: fix.subject ?? "",
                      name: fix.subject.flatMap { BloatProfile.entry(for: $0)?.name } ?? fix.title,
                      action: action, serial: serial,
                      canRestore: action == .disable || isSystem)
    }

    public static func undoFix(for record: DebloatRecord) -> Fix {
        switch record.action {
        case .disable:
            return Fix(id: "undo:" + record.packageID, title: "Turn \(record.name) back on",
                       detail: "Re-enables the app.", cls: .reversible, rule: "UNDO",
                       subject: record.packageID, commands: [["pm", "enable", record.packageID]],
                       verify: .packageEnabled(record.packageID))
        case .uninstall:
            return Fix(id: "undo:" + record.packageID, title: "Restore \(record.name)",
                       detail: "Reinstalls the system copy of the app.", cls: .reversible, rule: "UNDO",
                       subject: record.packageID,
                       commands: record.canRestore ? [["cmd", "package", "install-existing", record.packageID]] : [],
                       verify: .packageEnabled(record.packageID))
        }
    }

    /// Every debloat fix for the selected categories on this phone.
    public static func plan(checkup: Checkup, categories: Set<BloatCategory>, action: DebloatAction,
                            includeCautious: Bool) -> [Fix] {
        BloatProfile.matches(in: checkup.packages).compactMap { p in
            guard let entry = p.profile, categories.contains(entry.category) else { return nil }
            if entry.caution != nil && !includeCautious { return nil }
            return resolve(placeholder(for: p.packageID, entry: entry), action: action,
                           entry: entry, isSystem: p.system)
        }
    }
}
