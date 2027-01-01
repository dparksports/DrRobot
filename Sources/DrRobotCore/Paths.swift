import Foundation

/// Where Dr Robot keeps its state. Derived from the home directory — never a
/// hardcoded user path — and private to the user (0700), because session
/// captures hold device identifiers and evidence.
public enum Paths {
    /// `override` (the `--data-dir` flag) wins, then `DRROBOT_DATA_DIR`, then
    /// `~/Library/Application Support/DrRobot`.
    public static func dataDir(override: String? = nil) -> String {
        if let o = override?.trimmingCharacters(in: .whitespacesAndNewlines), !o.isEmpty { return o }
        let env = ProcessInfo.processInfo.environment
        if let e = env["DRROBOT_DATA_DIR"], !e.isEmpty { return e }
        let home = env["HOME"] ?? NSHomeDirectory()
        return home + "/Library/Application Support/DrRobot"
    }

    /// Creates `dir` (and parents) with owner-only permissions; no-throw.
    public static func ensure(_ dir: String) {
        let fm = FileManager.default
        if fm.fileExists(atPath: dir) { return }
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true,
                                attributes: [.posixPermissions: 0o700])
    }

    public static let stampFormat = "yyyyMMdd_HHmmss"

    public static func stamp(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = stampFormat
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: date)
    }

    static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    public static func iso(_ date: Date) -> String { iso.string(from: date) }

    public static func parseISO(_ s: String) -> Date? { iso.date(from: s) }

    static let dayOnly: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    public static func parseDay(_ s: String) -> Date? { dayOnly.date(from: s) }

    static let stampText: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    /// `dumpsys package`'s install/update stamps, device-local. The phone's
    /// clock and this Mac's can be hours apart — nothing at the three-day
    /// window the rules use — so they are compared as-is.
    public static func parseStamp(_ s: String) -> Date? { stampText.date(from: s) }

    /// The mirror of `parseStamp`: fixtures use it to make a fake phone whose
    /// app was "installed yesterday", on any day the tests run.
    public static func dumpsysStamp(_ date: Date = Date()) -> String { stampText.string(from: date) }
}
