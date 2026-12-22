import Foundation

public enum IssueState: String, Codable, Sendable {
    case open, fixed, resolved, dismissed

    public var title: String {
        switch self {
        case .open: return "Open"
        case .fixed: return "Fixed by Dr Robot"
        case .resolved: return "Went away"
        case .dismissed: return "Dismissed"
        }
    }
}

public struct IssueEvent: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        case seen, fixed, resolved, regressed, reopened, dismissed
    }
    public let date: Date
    public let kind: Kind

    public init(date: Date = Date(), kind: Kind) {
        self.date = date
        self.kind = kind
    }
}

/// One finding, tracked for one phone across checkups.
public struct Issue: Codable, Sendable, Identifiable, Equatable {
    /// `rule#subject` — stable across sessions.
    public var id: String
    public var rule: String
    public var title: String
    public var severity: Severity
    public var subject: String?
    public var fixIDs: [String]
    public var state: IssueState
    public var firstSeen: Date
    public var lastSeen: Date
    public var fixedAt: Date?
    public var timesSeen: Int
    public var regressions: Int
    public var lastEvidence: [String]
    public var history: [IssueEvent]

    public init(finding: Finding, at date: Date = Date()) {
        id = finding.id
        rule = finding.rule
        title = finding.title
        severity = finding.severity
        subject = finding.subject
        fixIDs = finding.fixes.map { $0.id }
        state = .open
        firstSeen = date
        lastSeen = date
        fixedAt = nil
        timesSeen = 1
        regressions = 0
        lastEvidence = finding.evidence
        history = [IssueEvent(date: date, kind: .seen)]
    }

    public mutating func saw(_ finding: Finding, at date: Date = Date(), kind: IssueEvent.Kind = .seen) {
        title = finding.title
        severity = finding.severity
        fixIDs = finding.fixes.map { $0.id }
        lastSeen = date
        timesSeen += 1
        lastEvidence = finding.evidence
        history.append(IssueEvent(date: date, kind: kind))
    }
}

/// What changed since the previous checkup.
public struct LedgerDiff: Sendable, Equatable {
    public var new: [Issue] = []
    public var persisting: [Issue] = []
    public var resolved: [Issue] = []
    /// Gone, then back again.
    public var regressed: [Issue] = []
    /// Dr Robot fixed it, and it did not hold.
    public var reopened: [Issue] = []

    public init() {}

    /// Worth interrupting the user for.
    public var alerts: [Issue] { new.filter { $0.severity >= .high } + regressed + reopened }

    public var summary: String {
        var parts: [String] = []
        if !new.isEmpty { parts.append("\(new.count) new") }
        if !persisting.isEmpty { parts.append("\(persisting.count) still present") }
        if !resolved.isEmpty { parts.append("\(resolved.count) went away") }
        if !regressed.isEmpty { parts.append("\(regressed.count) came back") }
        if !reopened.isEmpty { parts.append("\(reopened.count) fix did not hold") }
        return parts.isEmpty ? "no change since the last checkup" : parts.joined(separator: ", ")
    }
}

/// The per-phone issue ledger: JSON under the data dir, NSLock + atomic writes,
/// same discipline as `DebloatStore`.
public final class IssueStore: @unchecked Sendable {
    /// How long after Dr Robot fixes something before it is judged again. The phone's
    /// own evidence (the crash buffer, battery statistics) lags behind a change.
    public static let fixGrace: TimeInterval = 10 * 60

    let path: String
    private let lock = NSLock()

    public init(dataDir: String, serial: String) {
        Paths.ensure(dataDir + "/issues")
        path = dataDir + "/issues/" + serial + ".json"
    }

    public func load() -> [Issue] {
        lock.lock(); defer { lock.unlock() }
        return decode()
    }

    public func open() -> [Issue] {
        load().filter { $0.state == .open }.sorted { Self.issueOrder($0, $1) }
    }

    public func count(state: IssueState) -> Int {
        load().filter { $0.state == state }.count
    }

    /// Folds this checkup's findings into the ledger. `judgingKept` says which kept issues may be
    /// judged as gone: a file scan that looked at one folder must not resolve findings from another.
    @discardableResult
    public func sync(_ findings: [Finding], at date: Date = Date(), judgingKept: ((Issue) -> Bool)? = nil) -> LedgerDiff {
        lock.lock(); defer { lock.unlock() }
        var diff = LedgerDiff()
        var byID: [String: Issue] = [:]
        for issue in decode() { byID[issue.id] = issue }

        for finding in findings {
            guard var issue = byID[finding.id] else {
                let i = Issue(finding: finding, at: date)
                byID[i.id] = i
                diff.new.append(i)
                continue
            }
            switch issue.state {
            case .fixed:
                if let fixedAt = issue.fixedAt, date.timeIntervalSince(fixedAt) < IssueStore.fixGrace {
                    // Just fixed: give the phone's evidence time to catch up before judging.
                    issue.saw(finding, at: date, kind: .seen)
                } else {
                    // Still seen well after the change: the fix did not hold.
                    issue.state = .open
                    issue.fixedAt = nil
                    issue.saw(finding, at: date, kind: .reopened)
                    diff.reopened.append(issue)
                }
            case .resolved:
                issue.state = .open
                if issue.severity >= .medium {
                    // Something worth fixing is back.
                    issue.regressions += 1
                    issue.saw(finding, at: date, kind: .regressed)
                    diff.regressed.append(issue)
                } else {
                    // Trivial things (airplane mode, a warm battery) come and go; no alert.
                    issue.saw(finding, at: date, kind: .reopened)
                    diff.persisting.append(issue)
                }
            case .dismissed:
                issue.saw(finding, at: date, kind: .seen)
            case .open:
                issue.saw(finding, at: date, kind: .seen)
                diff.persisting.append(issue)
            }
            byID[issue.id] = issue
        }

        let seen = Set(findings.map { $0.id })
        for (id, var issue) in byID where !seen.contains(id) && issue.state == .open {
            if let judgingKept, !judgingKept(issue) { continue }
            issue.state = .resolved
            issue.history.append(IssueEvent(date: date, kind: .resolved))
            diff.resolved.append(issue)
            byID[id] = issue
        }

        encode(byID.values.sorted { Self.issueOrder($0, $1) })
        return diff
    }

    public func dismiss(_ id: String, at date: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        var all = decode()
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        all[i].state = .dismissed
        all[i].history.append(IssueEvent(date: date, kind: .dismissed))
        encode(all)
    }

    /// Marks issues whose fix Dr Robot just applied. Returns how many.
    @discardableResult
    public func markFixed(fixIDs: [String], at date: Date = Date()) -> Int {
        lock.lock(); defer { lock.unlock() }
        var all = decode()
        var n = 0
        for i in all.indices where all[i].state == .open && !Set(all[i].fixIDs).isDisjoint(with: fixIDs) {
            all[i].state = .fixed
            all[i].fixedAt = date
            all[i].history.append(IssueEvent(date: date, kind: .fixed))
            n += 1
        }
        if n > 0 { encode(all) }
        return n
    }

    static func issueOrder(_ a: Issue, _ b: Issue) -> Bool {
        // Open first, then most severe, then most recently seen.
        if (a.state == .open) != (b.state == .open) { return a.state == .open }
        if a.severity != b.severity { return a.severity > b.severity }
        return a.lastSeen > b.lastSeen
    }

    private func decode() -> [Issue] {
        guard let d = FileManager.default.contents(atPath: path) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([Issue].self, from: d)) ?? []
    }

    private func encode(_ issues: [Issue]) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        if let d = try? enc.encode(issues) {
            try? d.write(to: URL(fileURLWithPath: path), options: .atomic)
        }
    }
}
