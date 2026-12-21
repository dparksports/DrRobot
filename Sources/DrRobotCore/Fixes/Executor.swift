import Foundation

/// One line of the audit log: every command Dr Robot ran on a phone — to change
/// it or to undo a change — with its result. Appended, never rewritten.
public struct AuditEvent: Codable, Sendable, Equatable {
    public let date: Date
    public let serial: String
    public let fixID: String
    /// `apply` or `undo`.
    public let phase: String
    public let command: [String]?
    public let exitCode: Int32?
    public let ok: Bool
    public let verified: Bool?
    public let note: String

    public init(date: Date = Date(), serial: String, fixID: String, phase: String, command: [String]?,
                exitCode: Int32?, ok: Bool, verified: Bool?, note: String) {
        self.date = date
        self.serial = serial
        self.fixID = fixID
        self.phase = phase
        self.command = command
        self.exitCode = exitCode
        self.ok = ok
        self.verified = verified
        self.note = note
    }
}

public final class Audit: @unchecked Sendable {
    let path: String
    private let lock = NSLock()

    public init(dataDir: String) {
        path = dataDir + "/audit.jsonl"
    }

    public func record(_ e: AuditEvent) {
        lock.lock(); defer { lock.unlock() }
        Paths.ensure((path as NSString).deletingLastPathComponent)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys]
        guard let d = try? enc.encode(e) else { return }
        var line = d
        line.append(0x0A)
        if let h = FileHandle(forWritingAtPath: path) {
            h.seekToEndOfFile()
            h.write(line)
            h.closeFile()
        } else {
            FileManager.default.createFile(atPath: path, contents: line,
                                           attributes: [.posixPermissions: 0o600])
        }
    }

    public func recent(limit: Int = 50) -> [AuditEvent] {
        lock.lock(); defer { lock.unlock() }
        guard let text = FileManager.default.contents(atPath: path).flatMap({ String(data: $0, encoding: .utf8) }) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return lines(text).reversed().prefix(limit).compactMap { try? dec.decode(AuditEvent.self, from: Data($0.utf8)) }
    }
}

/// Runs fixes on a phone. The consent gate lives here — inside the engine — so
/// neither the CLI nor the GUI can change a phone the user has not allowed it
/// to change. Every change is recorded with its undo *before* the first command
/// runs, and verified afterwards.
public enum Executor {

    public struct Outcome: Sendable, Codable, Equatable {
        public var fixID: String
        public var title: String
        public var cls: FixClass
        public var rule: String
        public var subject: String?
        public var ok: Bool
        /// Nil when the change cannot be checked from the phone.
        public var verified: Bool?
        public var note: String
        public var undoAvailable: Bool

        public var applied: Bool { ok && cls != .manual }
    }

    public static let notConsentedNote = "Dr Robot is not allowed to change this phone yet — give it permission first."

    public static func apply(_ fixes: [Fix], serial: String, adb: Adb, dataDir: String,
                             consent: Consent.Level,
                             progress: @escaping (String) -> Void = { _ in }) async -> [Outcome] {
        var out: [Outcome] = []
        for fix in fixes {
            out.append(await run(fix, serial: serial, adb: adb, dataDir: dataDir, consent: consent, progress: progress))
        }
        return out
    }

    static func run(_ fix: Fix, serial: String, adb: Adb, dataDir: String, consent: Consent.Level,
                    progress: @escaping (String) -> Void, phase: String = "apply") async -> Outcome {
        let audit = Audit(dataDir: dataDir)
        let undoing = phase == "undo"
        let fixID = undoing ? "undo:" + fix.id : fix.id
        var o = Outcome(fixID: fixID, title: undoing ? "Undo — " + fix.title : fix.title, cls: fix.cls,
                        rule: fix.rule, subject: fix.subject, ok: false, verified: nil, note: "",
                        undoAvailable: !fix.undo.isEmpty)

        if fix.cls == .manual {
            o.ok = true
            o.note = "Nothing to run — this is done on the phone."
            return o
        }
        func refuse(_ note: String) -> Outcome {
            o.ok = false
            o.note = note
            audit.record(AuditEvent(serial: serial, fixID: fixID, phase: phase, command: nil,
                                    exitCode: nil, ok: false, verified: nil, note: note))
            return o
        }
        guard consent.allowsModifying else { return refuse(notConsentedNote) }

        if fix.rule == Debloat.ruleID, let pkg = fix.subject {
            if BloatProfile.neverTouch.contains(pkg) {
                return refuse("Dr Robot never touches \(pkg) — it keeps the phone working.")
            }
            let action: DebloatAction = fix.id.contains(":uninstall:") ? .uninstall : .disable
            DebloatStore(dataDir: dataDir).record(
                Debloat.record(for: fix, action: action, serial: serial,
                               isSystem: action == .disable || !fix.undo.isEmpty))
        }

        var lastNote = ""
        for cmd in fix.commands {
            progress("Running: \(cmd.joined(separator: " "))")
            guard let r = await adb.shell(serial, cmd, timeout: 120) else {
                return refuse("adb unreachable or timed out")
            }
            let text = trim(r.out + (r.err.isEmpty ? "" : "\n" + r.err))
            audit.record(AuditEvent(serial: serial, fixID: fixID, phase: phase, command: cmd,
                                    exitCode: r.code, ok: r.ok, verified: nil, note: String(text.prefix(300))))
            guard r.ok else {
                return refuse("The phone refused (\(String(trim(r.err).prefix(160)))).")
            }
            lastNote = String(trim(r.out).prefix(160))
        }

        let verified = await verify(fix, adb: adb, serial: serial)
        o.verified = verified
        o.ok = verified != false
        o.note = verified == false
            ? "Ran, but the phone reports it did not take effect."
            : (lastNote.isEmpty ? "Done." : lastNote)
        audit.record(AuditEvent(serial: serial, fixID: fixID, phase: phase, command: nil,
                                exitCode: nil, ok: o.ok, verified: o.verified, note: o.note))
        return o
    }

    /// Reverses one applied fix using the commands recorded before it ran.
    public static func undo(_ fix: Fix, serial: String, adb: Adb, dataDir: String, consent: Consent.Level,
                            progress: @escaping (String) -> Void = { _ in }) async -> Outcome {
        let audit = Audit(dataDir: dataDir)
        var o = Outcome(fixID: "undo:" + fix.id, title: "Undo — " + fix.title, cls: .reversible, rule: "UNDO",
                        subject: fix.subject, ok: false, verified: nil, note: "", undoAvailable: false)
        func refuse(_ note: String) -> Outcome {
            o.ok = false
            o.note = note
            audit.record(AuditEvent(serial: serial, fixID: o.fixID, phase: "undo", command: nil,
                                    exitCode: nil, ok: false, verified: nil, note: note))
            return o
        }
        guard consent.allowsModifying else { return refuse(notConsentedNote) }
        guard !fix.undo.isEmpty else { return refuse("This change cannot be undone.") }

        for cmd in fix.undo {
            progress("Running: \(cmd.joined(separator: " "))")
            guard let r = await adb.shell(serial, cmd, timeout: 120) else {
                return refuse("adb unreachable or timed out")
            }
            audit.record(AuditEvent(serial: serial, fixID: o.fixID, phase: "undo", command: cmd,
                                    exitCode: r.code, ok: r.ok, verified: nil,
                                    note: String(trim(r.out + "\n" + r.err).prefix(300))))
            guard r.ok else { return refuse("The phone refused (\(String(trim(r.err).prefix(160)))).") }
        }
        // A restored app leaves the debloat history, so it is no longer "removed" or "came back".
        if fix.rule == Debloat.ruleID || fix.rule == "UNDO", let pkg = fix.subject {
            DebloatStore(dataDir: dataDir).clear(packageID: pkg, serial: serial)
        }
        let verified = await verify(inverse(fix), adb: adb, serial: serial)
        o.verified = verified
        o.ok = verified != false
        o.note = o.ok ? "Undone." : "Ran, but the phone reports it did not take effect."
        audit.record(AuditEvent(serial: serial, fixID: o.fixID, phase: "undo", command: nil,
                                exitCode: nil, ok: o.ok, verified: o.verified, note: o.note))
        return o
    }

    /// Undo straight from a history record (the Issues tab, `debloat-undo`).
    public static func undo(record: DebloatRecord, adb: Adb, dataDir: String, consent: Consent.Level,
                            progress: @escaping (String) -> Void = { _ in }) async -> Outcome {
        guard record.canRestore else {
            return Outcome(fixID: "undo:" + record.packageID, title: "Restore " + record.name, cls: .reversible,
                           rule: "UNDO", subject: record.packageID, ok: false, verified: nil,
                           note: "This app was removed for good — its installer no longer exists on the phone. Reinstall it from the Play Store.", undoAvailable: false)
        }
        // An undo-fix already *is* the reverse command; run it like any fix, audited as an undo.
        let fix = Debloat.undoFix(for: record)
        let outcome = await run(fix, serial: record.serial, adb: adb, dataDir: dataDir, consent: consent,
                                progress: progress, phase: "undo")
        if outcome.ok {
            DebloatStore(dataDir: dataDir).clear(packageID: record.packageID, serial: record.serial)
        }
        return outcome
    }
    /// Checks on the phone that a fix (or its inverse) really took effect.
    public static func verify(_ fix: Fix, adb: Adb, serial: String) async -> Bool? {
        guard let v = fix.verify else { return nil }
        func ids(_ flag: String?) async -> Set<String> {
            var cmd = ["pm", "list", "packages"]
            if let flag { cmd.append(flag) }
            guard let r = await adb.shell(serial, cmd, timeout: 60) else { return [] }
            return Set(Adb.parsePackageIDs(r.out))
        }
        switch v {
        case .exitOnly:
            return nil
        case .packageDisabled(let p):
            return await ids("-d").contains(p)
        case .packageEnabled(let p):
            let disabled = await ids("-d")
            let enabled = await ids("-e")
            return !disabled.contains(p) && enabled.contains(p)
        case .packageAbsent(let p):
            return !(await ids(nil)).contains(p)
        case .appOp(let package, let op, let mode):
            guard let r = await adb.shell(serial, ["cmd", "appops", "get", package, op], timeout: 30) else { return nil }
            return ParseSecurity.appOpMode(r.out, op: op) == mode
        case .setting(let ns, let key, let equals):
            guard let r = await adb.shell(serial, ["settings", "get", ns, key], timeout: 30) else { return nil }
            return trim(r.out) == equals
        }
    }

    /// What "undone" looks like for a fix.
    static func inverse(_ fix: Fix) -> Fix {
        var f = fix
        switch fix.verify {
        case .packageDisabled(let p), .packageAbsent(let p):
            f.verify = .packageEnabled(p)
        default:
            f.verify = nil
        }
        return f
    }
}
