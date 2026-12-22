import Foundation

/// Small text helpers shared by the parsers — same spirit as DataHog's tolerant
/// parsing: never throw, degrade to nil, tolerate vendor-specific output.
struct Rx {
    private let re: NSRegularExpression

    init(_ pattern: String) {
        re = try! NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines])
    }

    /// First match as `[full, group1, group2, …]` ("" for a non-participating group).
    func first(in text: String) -> [String]? {
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (0..<m.numberOfRanges).map { r in
            let range = m.range(at: r)
            return range.location == NSNotFound ? "" : ns.substring(with: range)
        }
    }

    func all(in text: String) -> [[String]] {
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { r in
                let range = m.range(at: r)
                return range.location == NSNotFound ? "" : ns.substring(with: range)
            }
        }
    }

    func test(_ text: String) -> Bool { first(in: text) != nil }
}

func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

/// Non-empty, trimmed lines.
func lines(_ s: String) -> [String] {
    s.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
}

/// "123", "12K", "1.5G" → bytes; unitless numbers are kilobytes when `unitlessIsKB`.
func parseSize(_ s: String, unitlessIsKB: Bool = false) -> Int64? {
    let t = trim(s)
    guard let m = Rx("^[0-9]+(?:\\.[0-9]+)?[KMGT]?").first(in: t) else { return nil }
    let raw = m[0]
    let unit = raw.last ?? " "
    let numberPart = unit.isLetter ? String(raw.dropLast()) : raw
    guard var v = Double(numberPart) else { return nil }
    switch unit {
    case "K": v *= 1024
    case "M": v *= 1_048_576
    case "G": v *= 1_073_741_824
    case "T": v *= 1_099_511_627_776
    default: if unitlessIsKB { v *= 1024 }
    }
    return Int64(v)
}

public func fmtBytes(_ bytes: Int64) -> String {
    let kb = Double(bytes) / 1024
    if kb >= 1_073_741_824 { return String(format: "%.2f TB", kb / 1_073_741_824) }
    if kb >= 1_048_576 { return String(format: "%.2f GB", kb / 1_048_576) }
    if kb >= 1024 { return String(format: "%.1f MB", kb / 1024) }
    return String(format: "%.0f KB", kb)
}

public func fmtKB(_ kb: Int64) -> String { fmtBytes(kb * 1024) }

public func fmtNum(_ v: Double) -> String {
    v >= 100 ? String(format: "%.0f", v) : String(format: "%.1f", v)
}

public func fmtDate(_ d: Date) -> String {
    let f = DateFormatter()
    f.dateStyle = .medium
    f.timeStyle = .short
    return f.string(from: d)
}

public enum Redactor {
    /// Keeps the first 3 and last 3 characters: `ABCDEFGHIJ12` → `ABC…J12`.
    public static func mask(_ s: String) -> String {
        guard s.count > 6 else { return String(repeating: "•", count: max(s.count, 3)) }
        return s.prefix(3) + "…" + s.suffix(3)
    }
}
