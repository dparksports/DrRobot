import Foundation
import Compression

/// A string as UTF-16 little-endian bytes — how Office and Android store names.
func utf16le(_ s: String) -> Data {
    Array(s.utf16).withUnsafeBufferPointer { Data(buffer: $0) }
}

/// Tricks file names play on people.
public enum FileNames {
    /// Endings that mean "this can run code".
    static let codeExts: Set<String> = [
        "exe", "scr", "com", "pif", "dll", "cpl", "msi", "bat", "cmd", "ps1", "vbs", "vbe", "js", "jse", "wsf", "wsh", "hta",
        "lnk", "reg", "jar", "apk", "xapk", "app", "pkg", "mpkg", "dmg", "xip", "command", "tool", "sh", "zsh", "bash",
        "scpt", "applescript", "workflow", "terminal", "mobileconfig", "iso", "img", "chm",
    ]
    /// Endings people trust: documents and pictures.
    static let trustedExts: Set<String> = [
        "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "rtf", "txt", "csv", "pages", "numbers", "key",
        "jpg", "jpeg", "png", "gif", "webp", "heic", "bmp", "tif", "tiff", "mp3", "mp4", "mov", "wav", "zip", "rar", "7z",
    ]
    /// Dots that are not dots: fullwidth, one-dot leader, small full stop, halfwidth form.
    static let fakeDots: Set<Character> = ["\u{FF0E}", "\u{2024}", "\u{FE52}", "\u{FF61}", "\u{2027}"]

    /// Characters with no width that can hide or reverse part of a name.
    static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x00AD, 0x180E, 0x200B...0x200F, 0x202A...0x202E, 0x2060...0x2064, 0x2066...0x2069, 0xFEFF: return true
        default: return false
        }
    }

    /// Plain-language reasons the name is dressed up to mislead. Empty for an honest name.
    public static func cloaks(in name: String) -> [String] {
        var reasons: [String] = []
        let base = (name as NSString).lastPathComponent
        let exts = FileType.extensions(of: base)
        let last = exts.last ?? ""
        let isCode = FileNames.codeExts.contains(last)

        // A document ending followed by a program ending: invoice.pdf.exe
        if exts.count >= 2, isCode, let trusted = exts.dropLast().last(where: { FileNames.trustedExts.contains($0) }) {
            reasons.append("It ends in .\(trusted).\(last): it looks like a .\(trusted) file, but only the last ending counts — and .\(last) can run code.")
        }

        // A look-alike dot in front of a program ending
        var normalized = ""
        for ch in base {
            if fakeDots.contains(ch) { normalized.append(".") } else { normalized.append(ch) }
        }
        if normalized != base, let real = FileType.extensions(of: normalized).last, codeExts.contains(real) {
            reasons.append("It uses a look-alike dot character to hide that it is really a .\(real) file.")
        }

        if base.unicodeScalars.contains(where: isInvisible) {
            reasons.append("Its name contains invisible characters. These can hide or reverse part of the name so it reads as something else.")
        }

        if isCode {
            let beforeLast = String(base.dropLast(last.count + 1))
            if beforeLast.hasSuffix(" ") || beforeLast.hasSuffix(".") {
                reasons.append("There is a space or dot just before the real ending — a trick to make that ending easy to miss.")
            }
            let leading = base.prefix(while: { $0 == " " || $0 == "\u{00A0}" }).count
            if leading >= 3 {
                reasons.append("The name starts with \(leading) spaces — a trick that pushes the real ending out of view in a file list.")
            }
        }
        return reasons
    }
}

public extension FileNames {
    /// What a dressed-up name is pretending to be: "a PDF document" for invoice.pdf.exe, or for a name
    /// that uses a right-to-left mark to show its ending as .pdf. Nil for an ordinary name.
    static func pretendsToBe(_ name: String) -> String? {
        let base = (name as NSString).lastPathComponent
        let exts = FileType.extensions(of: base)
        if exts.count >= 2, let last = exts.last, codeExts.contains(last),
           let trusted = exts.dropLast().last(where: { trustedExts.contains($0) }) {
            return FileType.claimed(ext: trusted)?.title
        }
        // Text after a right-to-left mark is shown reversed; read it the way it was written.
        if let mark = base.firstIndex(where: { $0 == "\u{202B}" || $0 == "\u{202E}" || $0 == "\u{202D}" }) {
            let shown = String(base[base.index(after: mark)...].reversed())
            if let e = FileType.extensions(of: shown).last, trustedExts.contains(e) { return FileType.claimed(ext: e)?.title }
        }
        return nil
    }
}

/// "What to do" text, shared by every signal of a rule.
public enum FileRules {
    public static func advice(_ rule: String) -> String {
        switch rule {
        case "F01", "F02": return "Do not open it. If you were not expecting it, move it to quarantine — that can always be undone."
        case "F03": return "Open it only if you know who made it and you meant to download it. Otherwise move it to quarantine."
        case "F04": return "Open it only if you were expecting it. Never click “Enable macros” or “Enable content” in a document you did not ask for."
        case "F05": return "Do not open it unless you know the sender and were expecting it. If in doubt, move it to quarantine."
        case "F06", "F09": return "Do not run it. If you downloaded it to fix something, get the tool from its official source instead."
        case "F07": return "Do not forward it. Move it to quarantine if you did not mean to download it."
        case "F08": return "Never install a profile you did not go looking for. If one is already installed, remove it in System Settings → General → Device Management."
        case "F10": return "Open the archive only if you know what should be inside. If you were not expecting a program, move it to quarantine."
        case "F11", "F12": return "Do not install it unless you know exactly what it is and where it came from."
        case "S01", "S02": return "If you do not recognize it, move it to quarantine. You can put it back at any time."
        case "S03": return "Harmless, but the app that left it behind is gone. You can move it to quarantine."
        default: return "If you were not expecting it, move it to quarantine — that can always be undone."
        }
    }
}

/// What a script does that its reader should know about.
public enum ScriptInspector {
    struct Pattern { let rx: Rx; let phrase: String; let severe: Bool }
    static let patterns: [Pattern] = [
        Pattern(rx: Rx(#"(?i)with[ \t]+administrator[ \t]+privileges"#), phrase: "asks for your administrator password", severe: true),
        Pattern(rx: Rx(#"(?i)\bsudo\b"#), phrase: "runs commands as administrator", severe: true),
        Pattern(rx: Rx(#"(?i)\bdo shell script\b"#), phrase: "runs Terminal commands", severe: false),
        Pattern(rx: Rx(#"(?is)\b(curl|wget)\b[^\n|]*\|\s*(sudo\s+)?(ba|z|da|c|k|tc|fi)?sh\b"#),
                phrase: "downloads a program from the internet and runs it straight away", severe: true),
        Pattern(rx: Rx(#"(?is)\b(curl|wget)\b[^\n|]*\|\s*(python[23]?|perl|ruby|node|osascript|open)\b"#),
                phrase: "downloads something from the internet and uses it straight away", severe: true),
        Pattern(rx: Rx(#"(?is)\bbase64\s+(-d|--decode|-D|-di)\b[^\n]*\|"#),
                phrase: "decodes a hidden block of text and runs it", severe: true),
        Pattern(rx: Rx(#"(?i)(eval\s*\(\s*atob\s*\(|invoke-expression|\biex\b|frombase64string|\[convert\]::|-encodedcommand)"#),
                phrase: "hides its real commands inside encoded text", severe: true),
        Pattern(rx: Rx(#"(?i)(spctl\s+--(master|global)-disable|csrutil\s+disable|tccutil\s+reset|lsquarantine\s+-bool\s+false)"#),
                phrase: "turns off macOS security checks", severe: true),
        Pattern(rx: Rx(#"(?i)(launchctl\s+(load|bootstrap|enable)|crontab\s+-|/library/launchagents|/library/launchdaemons)"#),
                phrase: "sets itself to start again later", severe: false),
        Pattern(rx: Rx(#"(?i)(login data|cookies\.sqlite|keychain|\.ssh/id_|metamask|exodus|electrum|discord[^a-z]{0,12}tokens?|leveldb)"#),
                phrase: "looks for saved passwords, browser sessions or crypto wallets", severe: true),
        Pattern(rx: Rx(#"(?i)(nc\s+-[ec]\b|/dev/tcp/|pty\.spawn|socket\.socket\s*\()"#),
                phrase: "opens a connection that could let someone else control this Mac", severe: true),
        Pattern(rx: Rx(#"(?i)\brm\s+-[a-z]*r[a-z]*f[a-z]*\s+(~|\$home|/\s|/users|/library|/documents)"#),
                phrase: "deletes files", severe: true),
        Pattern(rx: Rx(#"(?i)xattr\s+(-d\s+com\.apple\.quarantine|-c)\b"#),
                phrase: "removes the mark macOS puts on downloaded programs", severe: true),
        Pattern(rx: Rx(#"(?i)\bosascript\b"#), phrase: "controls other apps or shows dialog boxes", severe: false),
    ]

    /// The things worth knowing, each once, in plain words.
    public static func phrases(in text: String) -> [String] {
        var seen = Set<String>()
        return patterns.filter { $0.rx.test(text) }.map(\.phrase).filter { seen.insert($0).inserted }
    }

    public static func isSevere(_ text: String) -> Bool {
        patterns.contains { $0.severe && $0.rx.test(text) }
    }

    /// A long run of encoded data: the usual way a script hides what it really does.
    public static func isObfuscated(_ text: String) -> Bool {
        Rx(#"[A-Za-z0-9+/]{400,}={0,2}"#).test(text) || Rx(#"(?:[0-9a-fA-F]{64}){8,}"#).test(text)
    }
}

// MARK: - ZIP

/// Just enough ZIP to list an archive and read a small entry — never extracts to disk.
enum Zip {
    struct Entry {
        let name: String
        let compressed: Int64
        let uncompressed: Int64
        let encrypted: Bool
        let method: Int
        let offset: Int64
    }

    static func u16(_ a: [UInt8], _ i: Int) -> Int { i + 2 <= a.count ? Int(a[i]) | Int(a[i + 1]) << 8 : 0 }
    static func u32(_ a: [UInt8], _ i: Int) -> UInt32 {
        guard i + 4 <= a.count else { return 0 }
        return UInt32(a[i]) | UInt32(a[i + 1]) << 8 | UInt32(a[i + 2]) << 16 | UInt32(a[i + 3]) << 24
    }
    static func u64(_ a: [UInt8], _ i: Int) -> UInt64 {
        guard i + 8 <= a.count else { return 0 }
        return (0..<8).reduce(0) { $0 | UInt64(a[i + $1]) << (8 * UInt64($1)) }
    }

    /// The central directory, or nil when this is not a readable ZIP.
    static func entries(_ url: URL) -> [Entry]? {
        guard let fh = FileHandle(forReadingAtPath: url.path) else { return nil }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        guard size >= 22 else { return [] }
        // The end-of-central-directory record sits in the last 22 bytes plus a comment of up to 65,535.
        let scan = Int(min(size, 65_557))
        guard let tailData = try? read(fh, size - UInt64(scan), scan), tailData.count == scan else { return nil }
        let tail = [UInt8](tailData)

        var eocd: Int?
        var i = tail.count - 22
        while i >= 0 {
            if u32(tail, i) == 0x06054B50 { eocd = i; break }
            i -= 1
        }
        guard let e = eocd else { return nil }
        var count = Int(u16(tail, e + 10))
        var cdSize = Int64(u32(tail, e + 12))
        var cdOffset = Int64(u32(tail, e + 16))
        if cdOffset == 0xFFFF_FFFF || count == 0xFFFF {
            // ZIP64: a locator just before the record points at the real one.
            guard e >= 20, u32(tail, e - 20) == 0x07064B50 else { return nil }
            let z64 = Int(u64(tail, e - 12)) - (Int(size) - scan)
            guard z64 >= 0, z64 + 56 <= tail.count, u32(tail, z64) == 0x06064B50 else { return nil }
            count = Int(u64(tail, z64 + 32))
            cdSize = Int64(u64(tail, z64 + 40))
            cdOffset = Int64(u64(tail, z64 + 48))
        }
        guard count <= 500_000, cdSize >= 0, cdSize <= 64 << 20, cdOffset >= 0, cdOffset + cdSize <= Int64(size) else { return nil }
        guard let cdData = try? read(fh, UInt64(cdOffset), Int(cdSize)), cdData.count == Int(cdSize) else { return nil }
        let cd = [UInt8](cdData)

        var out: [Entry] = []
        var p = 0
        while p + 46 <= cd.count && u32(cd, p) == 0x02014B50 && out.count < count {
            let flags = u16(cd, p + 8)
            let method = u16(cd, p + 10)
            var csize = Int64(u32(cd, p + 20))
            var usize = Int64(u32(cd, p + 24))
            let n = u16(cd, p + 28), x = u16(cd, p + 30), c = u16(cd, p + 32)
            var offset = Int64(u32(cd, p + 42))
            // ZIP64 extra: the real values follow, in this order, for each field that was all ones.
            var q = p + 46 + n
            let extrasEnd = min(p + 46 + n + x, cd.count)
            while q + 4 <= extrasEnd {
                let tag = u16(cd, q), len = u16(cd, q + 2)
                if tag == 0x0001 {
                    var r = q + 4
                    if usize == 0xFFFF_FFFF, r + 8 <= q + 4 + len { usize = Int64(u64(cd, r)); r += 8 }
                    if csize == 0xFFFF_FFFF, r + 8 <= q + 4 + len { csize = Int64(u64(cd, r)); r += 8 }
                    if offset == 0xFFFF_FFFF, r + 8 <= q + 4 + len { offset = Int64(u64(cd, r)); r += 8 }
                }
                q += 4 + len
            }
            let nameData = Data(cd[(p + 46)..<min(p + 46 + n, cd.count)])
            let name = String(data: nameData, encoding: .utf8) ?? String(decoding: nameData, as: UTF8.self)
            out.append(Entry(name: name, compressed: csize, uncompressed: usize, encrypted: flags & 1 != 0, method: method, offset: offset))
            p += 46 + n + x + c
        }
        return out
    }

    static func read(_ fh: FileHandle, _ offset: UInt64, _ length: Int) throws -> Data? {
        guard length >= 0 else { return nil }
        try fh.seek(toOffset: offset)
        return try fh.read(upToCount: length)
    }

    /// The bytes of one entry, up to `limit` uncompressed. Nil when it is encrypted or unreadable.
    static func readEntry(_ url: URL, _ entry: Entry, limit: Int = 4 << 20) -> Data? {
        guard !entry.encrypted, entry.compressed >= 0, entry.compressed <= 64 << 20,
              entry.uncompressed >= 0, entry.uncompressed <= Int64(limit) else { return nil }
        guard let fh = FileHandle(forReadingAtPath: url.path) else { return nil }
        defer { try? fh.close() }
        do {
            guard let h = try read(fh, UInt64(entry.offset), 30), h.count == 30 else { return nil }
            let hb = [UInt8](h)
            guard u32(hb, 0) == 0x04034B50 else { return nil }
            let start = UInt64(entry.offset) + 30 + UInt64(u16(hb, 26) + u16(hb, 28))
            guard let raw = try read(fh, start, Int(entry.compressed)), raw.count == Int(entry.compressed) else { return nil }
            if entry.method == 0 { return raw }
            guard entry.method == 8 else { return nil }
            return inflate(raw, size: Int(entry.uncompressed))
        } catch {
            return nil
        }
    }

    static func find(_ url: URL, _ name: String) -> Entry? {
        entries(url)?.first { $0.name == name }
    }

    /// Raw DEFLATE, which is what ZIP entries use.
    static func inflate(_ raw: Data, size: Int) -> Data? {
        if size == 0 { return Data() }
        guard size > 0, size <= 16 << 20 else { return nil }
        var out = Data(count: size)
        let written: Int = raw.withUnsafeBytes { src in
            out.withUnsafeMutableBytes { dst in
                compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, size,
                                          src.bindMemory(to: UInt8.self).baseAddress!, raw.count, nil, COMPRESSION_ZLIB)
            }
        }
        return written == size ? out : nil
    }
}

// MARK: - Legacy Office (compound file)

/// Directory names inside an old-format Office file (.doc, .xls, .ppt).
enum CompoundFile {
    static func entries(_ url: URL, maxBytes: Int = 64 << 20) -> [(name: String, storage: Bool)]? {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= maxBytes,
              let d = try? Data(contentsOf: url) else { return nil }
        let data = [UInt8](d)
        func u16(_ o: Int) -> Int { o + 2 <= data.count ? Int(data[o]) | Int(data[o + 1]) << 8 : 0 }
        func u32(_ o: Int) -> UInt32 { Zip.u32(data, o) }
        guard data.count >= 512, u32(0) == 0xE011CFD0 else { return nil }
        let shift = u16(0x1E)
        guard shift == 9 || shift == 12 else { return nil }
        let sector = 1 << shift
        func sec(_ n: Int) -> Range<Int>? {
            let s = 512 + n * sector
            return n >= 0 && s + sector <= data.count ? s..<(s + sector) : nil
        }

        // The FAT: sector numbers in the header, then chains of DIFAT sectors for big files.
        var fat: [UInt32] = []
        var fatSectors: [Int] = []
        for i in 0..<109 {
            let v = u32(0x4C + 4 * i)
            guard v < 0xFFFF_FFFC else { break }
            fatSectors.append(Int(v))
        }
        var difat = Int(u32(0x44))
        var visited = Set<Int>()
        while difat < 0xFFFF_FFFC, visited.insert(difat).inserted, visited.count < 4096, let r = sec(difat) {
            let per = sector / 4 - 1
            for i in 0..<per {
                let v = u32(r.lowerBound + 4 * i)
                if v < 0xFFFF_FFFC { fatSectors.append(Int(v)) }
            }
            difat = Int(u32(r.lowerBound + 4 * per))
        }
        for s in fatSectors.prefix(8192) {
            guard let r = sec(s) else { return nil }
            fat += stride(from: r.lowerBound, to: r.upperBound - 3, by: 4).map { u32($0) }
        }

        var dir = Int(u32(0x30))
        var seen = Set<Int>()
        var out: [(String, Bool)] = []
        while dir < 0xFFFF_FFFC, seen.insert(dir).inserted, seen.count < 100_000, let r = sec(dir) {
            for o in stride(from: r.lowerBound, to: r.upperBound - 127, by: 128) {
                let nameLen = u16(o + 0x40)
                let type = data[o + 0x42]
                if nameLen >= 2, nameLen <= 64, type != 0,
                   let name = String(data: Data(data[o..<(o + nameLen - 2)]), encoding: .utf16LittleEndian) {
                    out.append((name, type == 1))
                }
            }
            guard dir < fat.count, fat[dir] < 0xFFFF_FFFC else { break }
            dir = Int(fat[dir])
        }
        return out.isEmpty ? nil : out
    }

    /// Last resort when the directory cannot be walked: look for the VBA project's name.
    static func looksLikeVBA(_ url: URL) -> Bool {
        guard let d = try? Data(contentsOf: url) else { return false }
        return d.range(of: utf16le("_VBA_PROJECT")) != nil
    }
}

// MARK: - Documents

/// Macros, code, or links to other files inside a document.
public enum DocumentInspector {
    public static func signals(url: URL, kind: FileKind) -> [FileSignal] {
        switch kind {
        case .officeDocument: return ooxml(url)
        case .officeLegacy: return legacy(url)
        case .rtf: return rtf(url)
        case .pdf: return pdf(url)
        default: return []
        }
    }

    /// Word, Excel, PowerPoint (.docx/.xlsx/.pptx and their macro-enabled twins) and iWork files.
    static func ooxml(_ url: URL) -> [FileSignal] {
        guard let entries = Zip.entries(url) else { return [] }
        var out: [FileSignal] = []
        if entries.contains(where: { $0.name.hasSuffix("vbaProject.bin") }) {
            out.append(FileSignal(rule: "F04", severity: .medium, title: "This document contains macros",
                                  detail: "Macros are small programs inside the file that run when you open it — in Word, Excel or PowerPoint. Ordinary documents do not need them.",
                                  advice: FileRules.advice("F04")))
        }
        var templates: [String] = []
        var embedded = false
        var dde = false
        let external = Rx(#"(?is)<Relationship\b[^>]*>"#)
        for e in entries where e.name.hasSuffix(".rels") || e.name == "word/settings.xml"
            || e.name.hasSuffix("document.xml") || e.name.hasPrefix("xl/worksheets/sheet") || e.name == "xl/sharedStrings.xml" {
            guard let data = Zip.readEntry(url, e), let text = String(data: data, encoding: .utf8) else { continue }
            if e.name.hasSuffix(".rels") {
                for m in external.all(in: text) {
                    let tag = m[0]
                    guard tag.contains("TargetMode=\"External\"") else { continue }
                    let type = Rx(#"Type="[^"]*/([A-Za-z]+)""#).first(in: tag)?[1] ?? ""
                    let target = Rx(#"Target="([^"]*)""#).first(in: tag)?[1] ?? ""
                    let host = hostOf(target)
                    switch type {
                    case "attachedTemplate", "oleObject", "package", "subdocument":
                        templates.append(host)
                    case "externalLink", "frame", "image", "hyperlink":
                        embedded = embedded || type == "externalLink"
                    default: break
                    }
                }
            }
            if text.contains("<w:attachedTemplate") { templates.append("another document set as its template") }
            if Rx(#"(?s)<w:instrText[^>]*>[^<]*\bDDE(AUTO)?\b"#).test(text)
                || Rx(#"(?s)<w:fldSimple[^>]*w:instr="[^"]*\bDDE(AUTO)?\b"#).test(text)
                || Rx(#"(?i)\|=?(cmd|rundll32|powershell)[^<]{0,40}\|'?[^']*'!"#).test(text) {
                dde = true
            }
        }
        if !templates.isEmpty {
            let where_ = Set(templates).sorted().joined(separator: ", ")
            out.append(FileSignal(rule: "F05", severity: .high, title: "This document fetches another file when opened",
                                  detail: "It points to a file kept elsewhere (\(where_)). Opening it can bring that file down — a common way to deliver the harmful part.",
                                  advice: FileRules.advice("F05")))
        }
        if dde {
            out.append(FileSignal(rule: "F05", severity: .high, title: "This document can run a command when opened",
                                  detail: "It contains a field (called DDE) that launches a program or a command instead of showing text.",
                                  advice: FileRules.advice("F05")))
        }
        if embedded {
            out.append(FileSignal(rule: "F05", severity: .medium, title: "This workbook pulls data from another file",
                                  detail: "It is linked to an outside workbook. Opening it may send for that file and can leak part of what you type.",
                                  advice: FileRules.advice("F05")))
        }
        return out
    }

    /// .doc, .xls, .ppt — the formats before 2007.
    static func legacy(_ url: URL) -> [FileSignal] {
        var out: [FileSignal] = []
        var names: [String] = []
        var storages: Set<String> = []
        if let list = CompoundFile.entries(url) {
            for (n, isStorage) in list {
                names.append(n)
                if isStorage { storages.insert(n) }
            }
        }
        let macros = storages.contains("VBA") || names.contains("_VBA_PROJECT") || names.isEmpty && CompoundFile.looksLikeVBA(url)
        if macros {
            out.append(FileSignal(rule: "F04", severity: .medium, title: "This document contains macros",
                                  detail: "Macros are small programs inside the file that run when you open it — in Word, Excel or PowerPoint. Ordinary documents do not need them.",
                                  advice: FileRules.advice("F04")))
        }
        if storages.contains("ObjectPool") || names.contains("\u{01}Ole") || names.contains("\u{01}CompObj") {
            out.append(FileSignal(rule: "F05", severity: .medium, title: "This document has another file embedded inside it",
                                  detail: "An object such as a package or another document is stored inside it, where it is easy to overlook.",
                                  advice: FileRules.advice("F05")))
        }
        return out
    }

    static func rtf(_ url: URL) -> [FileSignal] {
        guard let d = try? Data(contentsOf: url), d.count <= 16 << 20, let text = String(data: d, encoding: .utf8) ?? String(data: d, encoding: .isoLatin1) else { return [] }
        let lower = text.lowercased()
        let fetches = lower.contains("\\objupdate") || lower.contains("\\objclass")
            || (lower.contains("\\objdata") && lower.contains("d0cf11e0a1b11ae1"))
        if fetches {
            return [FileSignal(rule: "F05", severity: .high, title: "This document fetches another file when opened",
                               detail: "It contains an embedded object set to update itself from elsewhere. Opening it can bring down and run another file.",
                               advice: FileRules.advice("F05"))]
        }
        if lower.contains("\\objdata") || lower.contains("\\objemb") {
            return [FileSignal(rule: "F05", severity: .medium, title: "This document has another file embedded inside it",
                               detail: "An object is stored inside it, where it is easy to overlook.",
                               advice: FileRules.advice("F05"))]
        }
        return []
    }

    /// True when the text needs a password — nothing inside can be checked.
    public static func pdfIsEncrypted(_ url: URL) -> Bool {
        let d = readCapped(url, cap: 8 << 20) ?? Data()
        return d.range(of: Data("/Encrypt".utf8)) != nil
    }

    /// The first and last `cap` bytes of a file, joined — enough to see the trailer of a big PDF.
    static func readCapped(_ url: URL, cap: Int) -> Data? {
        guard let fh = FileHandle(forReadingAtPath: url.path) else { return nil }
        defer { try? fh.close() }
        let size = (try? fh.seekToEnd()) ?? 0
        guard size > 0 else { return Data() }
        if size <= UInt64(cap) * 2 { return (try? Zip.read(fh, 0, Int(size))) ?? Data() }
        let head = (try? Zip.read(fh, 0, cap)) ?? Data()
        let tail = (try? Zip.read(fh, size - UInt64(cap), cap)) ?? Data()
        return head + tail
    }

    static func pdf(_ url: URL) -> [FileSignal] {
        guard let d = readCapped(url, cap: 32 << 20), let text = String(data: d, encoding: .isoLatin1) else { return [] }
        var out: [FileSignal] = []
        func add(_ sev: Severity, _ title: String, _ detail: String) {
            out.append(FileSignal(rule: "F05", severity: sev, title: title, detail: detail, advice: FileRules.advice("F05")))
        }
        if text.contains("/JavaScript") || Rx(#"/JS[^A-Za-z]"#).test(text) {
            add(.high, "This PDF can run a script when opened",
                "It contains JavaScript. Ordinary PDFs have none; it is used for forms, and to sneak harmful code past older PDF readers.")
        }
        if text.contains("/Launch") {
            add(.high, "This PDF can start another program",
                "It has a “Launch” action, which can open a program or another file on this Mac.")
        }
        if text.contains("/EmbeddedFile") || text.contains("/FileAttachment") {
            add(.medium, "This PDF has a file hidden inside it",
                "Another file is attached inside. PDF readers can show attachments as icons that look like ordinary documents.")
        }
        if text.contains("/RichMedia") || text.contains("/SWF") || text.contains("/XFA") || Rx(#"/AA[^A-Za-z]"#).test(text) {
            add(.medium, "This PDF contains active content",
                "It holds a form or media that can carry code (XFA, Flash, or automatic actions).")
        }
        return out
    }

    static func hostOf(_ target: String) -> String {
        if let m = Rx(#"^[a-z]+://([^/]+)"#).first(in: target) { return m[1] }
        if target.hasPrefix("\\\\") || target.contains("://") { return String(target.prefix(60)) }
        return target.isEmpty ? "another computer" : String(target.prefix(60))
    }
}

// MARK: - Archives

public enum ArchiveInspector {
    /// One thing inside an archive.
    public struct Member: Sendable, Equatable {
        public let name: String
        public let size: Int64
        public let encrypted: Bool
        public init(name: String, size: Int64, encrypted: Bool = false) {
            self.name = name
            self.size = size
            self.encrypted = encrypted
        }
    }

    public struct Verdict: Sendable, Equatable {
        public var signals: [FileSignal]
        /// Set when the contents could not be looked at, with the reason.
        public var unchecked: String?
    }

    /// A member that is a program, an app or an installer.
    public static func isProgram(_ name: String) -> Bool {
        let n = name.lowercased()
        if n.contains(".app/contents/") || n.hasSuffix(".app/") || n.hasSuffix(".pkg/") { return true }
        if let k = FileType.claimed(ext: FileType.ext(of: n)) { return k.canRunCode }
        return [".sh", ".command", ".tool", ".ps1", ".vbs", ".hta", ".pkg", ".dmg", ".xip"].contains { n.hasSuffix($0) }
    }

    static func isArchive(_ name: String) -> Bool {
        FileType.archiveExts.contains(FileType.ext(of: name))
    }

    public static func inspect(members: [Member], archiveSize: Int64) -> Verdict {
        var signals: [FileSignal] = []
        var unchecked: String?

        let programs = members.filter { isProgram($0.name) && !$0.name.hasSuffix("/") }.map(\.name)
        if !programs.isEmpty {
            func shown(_ member: String) -> String {
                if let r = member.range(of: ".app/") { return String(member[...r.lowerBound]) + "app" }
                return (member as NSString).lastPathComponent
            }
            // Several files of one app are one program: Reader.app, not Reader.app, Reader.app.
            var seen = Set<String>()
            let distinct = programs.map(shown).filter { seen.insert($0).inserted }
            let listed = distinct.prefix(3).joined(separator: ", ")
            signals.append(FileSignal(rule: "F10", severity: .medium, title: "This archive contains a program or installer",
                                      detail: "Inside it: \(listed)\(distinct.count > 3 ? " and \(distinct.count - 3) more" : ""). An archive that looks like a set of documents but holds a program is a common way to deliver unwanted software.",
                                      advice: FileRules.advice("F10")))
        }
        if members.contains(where: { isArchive($0.name) && !$0.name.hasSuffix("/") }) {
            signals.append(FileSignal(rule: "F10", severity: .low, title: "There is another archive inside it",
                                      detail: "Compressed files nested inside compressed files are often used to slip past scanners.",
                                      advice: FileRules.advice("F10")))
        }
        let total = members.reduce(0) { $0 + $1.size }
        if total > 50 << 20, archiveSize > 0, total / archiveSize > 100 {
            signals.append(FileSignal(rule: "F10", severity: .high, title: "This archive expands to a huge size",
                                      detail: "It is \(fmtBytes(archiveSize)) but unpacks to about \(fmtBytes(total)) — far more than its size suggests.",
                                      advice: FileRules.advice("F10")))
        }
        if let locked = members.first(where: \.encrypted) {
            unchecked = "password-protected (\((locked.name as NSString).lastPathComponent)) — Dr Robot cannot look inside"
        }
        return Verdict(signals: signals, unchecked: unchecked)
    }

    /// What a tar file holds. Nil when the listing failed.
    public static func tarMembers(_ url: URL) async -> [Member]? {
        guard let r = try? await Shell.run("/usr/bin/tar", ["-tf", url.path], timeout: 30), r.ok else { return nil }
        return lines(r.out).map { Member(name: $0, size: 0) }
    }

    /// An Android app file: what it is, and the rights it asks for.
    public static func apkSignals(_ url: URL) -> [FileSignal] {
        var out = [FileSignal(rule: "F11", severity: .medium, title: "This is an Android app file",
                              detail: "It installs an app only if you open it on an Android phone. Apps installed this way were never checked by Google Play.",
                              advice: FileRules.advice("F11"))]
        guard let entries = Zip.entries(url), let manifest = entries.first(where: { $0.name == "AndroidManifest.xml" }),
              let data = Zip.readEntry(url, manifest) else { return out }
        let rights: [(String, String, Bool)] = [
            ("REQUEST_INSTALL_PACKAGES", "can install other apps", true),
            ("BIND_ACCESSIBILITY_SERVICE", "can see and control the screen", true),
            ("BIND_DEVICE_ADMIN", "can lock or erase the phone", true),
            ("DEVICE_ADMIN_ENABLED", "can lock or erase the phone", true),
            ("BIND_NOTIFICATION_LISTENER_SERVICE", "reads your notifications", false),
            ("READ_SMS", "reads text messages", false),
            ("SEND_SMS", "sends text messages", false),
            ("RECORD_AUDIO", "records sound", false),
            ("READ_CONTACTS", "reads your address book", false),
            ("READ_CALL_LOG", "reads your call history", false),
        ]
        var found: [String] = []
        var powerful = false
        for (key, phrase, isPowerful) in rights {
            if data.range(of: utf16le(key)) != nil || data.range(of: Data(key.utf8)) != nil {
                found.append(phrase)
                powerful = powerful || isPowerful
            }
        }
        if !found.isEmpty {
            out.append(FileSignal(rule: "F12", severity: powerful ? .critical : .high, title: "This Android app asks for powerful rights",
                                  detail: "It says it " + found.joined(separator: ", ") + ". Harmful apps ask for exactly these.",
                                  advice: FileRules.advice("F12")))
        }
        return out
    }
}
