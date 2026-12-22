import Foundation
import CommonCrypto

// The file check: is each file what it claims to be, and can it hurt you?
// Read-only by design; the only change Dr Robot ever makes to a file is a
// confirmed move into its quarantine folder, recorded before it happens.

/// One reason a file (or a startup item) needs a look, in plain words.
public struct FileSignal: Sendable, Codable, Equatable, Identifiable {
    public var rule: String        // F01…F12 for files, S01…S03 for startup items
    public var severity: Severity
    public var title: String       // one line
    public var detail: String      // what it means
    public var advice: String      // what to do
    public var id: String { rule }

    public init(rule: String, severity: Severity, title: String, detail: String, advice: String) {
        self.rule = rule
        self.severity = severity
        self.title = title
        self.detail = detail
        self.advice = advice
    }
}

/// What one file claims to be, what it really is, and why it was flagged.
public struct FileVerdict: Sendable, Codable, Identifiable, Equatable {
    public var id: String
    public var path: String
    public var folder: String
    public var name: String
    public var size: Int64
    public var modified: Date?
    public var claimed: String
    public var actual: String
    public var sha256: String?
    /// Where it came from, as far as macOS records it: "downloaded by Safari on …".
    public var source: String?
    public var signals: [FileSignal]
    public var severity: Severity
    /// False for anything Dr Robot will not move (system startup items).
    public var canQuarantine: Bool

    public init(id: String, path: String, folder: String, name: String, size: Int64, modified: Date?,
                claimed: String, actual: String, sha256: String?, source: String?,
                signals: [FileSignal], canQuarantine: Bool = true) {
        self.id = id
        self.path = path
        self.folder = folder
        self.name = name
        self.size = size
        self.modified = modified
        self.claimed = claimed
        self.actual = actual
        self.sha256 = sha256
        self.source = source
        self.signals = signals
        self.canQuarantine = canQuarantine
        self.severity = signals.map(\.severity).max() ?? .info
    }

    /// Stable across scans, and useless to anyone who does not have the path:
    /// the first 16 hex digits of the path's SHA-256.
    public static func identifier(for path: String) -> String {
        var ctx = CC_SHA256_CTX()
        CC_SHA256_Init(&ctx)
        let bytes = Array(path.utf8)
        _ = bytes.withUnsafeBufferPointer { CC_SHA256_Update(&ctx, $0.baseAddress, CC_LONG($0.count)) }
        var out = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&out, &ctx)
        return out.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// The path with the user's home folder shown as ~ in lists and reports.
    public var displayPath: String { FileDisplay.homeTilde(path) }
}

/// Something set to launch by itself on this Mac.
public struct StartupItem: Sendable, Codable, Identifiable, Equatable {
    public var id: String
    public var path: String
    public var label: String
    public var programPath: String?
    /// What it runs, shortened — long tokens are masked, they can be secrets.
    public var command: String
    public var runsAtLoad: Bool
    public var keepsAlive: Bool
    public var signals: [FileSignal]
    public var severity: Severity
    /// Only items in the user's own LaunchAgents folder can be moved without an administrator password.
    public var canQuarantine: Bool

    public init(id: String, path: String, label: String, programPath: String?, command: String,
                runsAtLoad: Bool, keepsAlive: Bool, signals: [FileSignal], canQuarantine: Bool) {
        self.id = id
        self.path = path
        self.label = label
        self.programPath = programPath
        self.command = command
        self.runsAtLoad = runsAtLoad
        self.keepsAlive = keepsAlive
        self.signals = signals
        self.canQuarantine = canQuarantine
        self.severity = signals.map(\.severity).max() ?? .info
    }

    public var displayPath: String { FileDisplay.homeTilde(path) }
}

/// The outcome of one file scan.
public struct FileScanResult: Sendable, Codable, Equatable {
    public var key: String                 // ledger key: "mac" for this Mac
    public var folders: [String]
    public var startedAt: Date
    public var durationSeconds: Double
    public var version: String
    public var scanned: Int
    public var bytes: Int64
    public var flagged: [FileVerdict]
    public var startupChecked: Int
    public var startupItems: [StartupItem]
    /// Folders of tool-managed libraries (node_modules, venv, build output) that were not entered.
    public var skippedTrees: Int
    /// Files Dr Robot could not look at, each with the reason.
    public var unchecked: [String]
    public var warnings: [String]
    /// The files permission was not given, so nothing was read.
    public var denied: Bool
    public var cancelled: Bool

    public var sessionDir: String?
    public var reportPath: String?
    public var diff: LedgerDiff?

    public init(key: String, folders: [String], startedAt: Date = Date()) {
        self.key = key
        self.folders = folders
        self.startedAt = startedAt
        durationSeconds = 0
        version = AppVersion.current
        scanned = 0
        bytes = 0
        flagged = []
        startupChecked = 0
        startupItems = []
        skippedTrees = 0
        unchecked = []
        warnings = []
        denied = false
        cancelled = false
    }

    enum CodingKeys: String, CodingKey {
        case key, folders, startedAt, durationSeconds, version, scanned, bytes
        case flagged, startupChecked, startupItems, skippedTrees, unchecked, warnings, denied, cancelled
    }

    /// Worth interrupting the user for.
    public var alerts: [FileVerdict] { flagged.filter { $0.severity >= .high } }
}

/// What a quarantine or restore call did.
public struct FileActionOutcome: Sendable, Codable, Equatable {
    public var id: String
    public var title: String
    public var ok: Bool
    public var note: String

    public init(id: String, title: String, ok: Bool, note: String) {
        self.id = id
        self.title = title
        self.ok = ok
        self.note = note
    }
}

/// Paths as people read them.
public enum FileDisplay {
    public static func homeTilde(_ path: String) -> String {
        let home = NSHomeDirectory()
        return path == home || path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    public static func expandTilde(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }

    /// A folder as the user would type it: ~ expanded, no trailing slash or "/private".
    public static func standard(_ path: String) -> String {
        (expandTilde(path) as NSString).standardizingPath
    }

    /// Every way one folder can be spelled: /var/… and /private/var/… are the same folder.
    static func spellings(_ path: String) -> [String] {
        let p = path.hasSuffix("/") && path != "/" ? String(path.dropLast()) : path
        var out = Set([p, (p as NSString).resolvingSymlinksInPath])
        for s in out {
            if s.hasPrefix("/private/") { out.insert(String(s.dropFirst("/private".count))) }
            else if s.hasPrefix("/") { out.insert("/private" + s) }
        }
        out.remove("")
        return Array(out)
    }

    /// Sizes people read: bytes for tiny files, otherwise the engine's units.
    public static func size(_ bytes: Int64) -> String { bytes < 1024 ? "\(bytes) B" : fmtBytes(bytes) }
}
