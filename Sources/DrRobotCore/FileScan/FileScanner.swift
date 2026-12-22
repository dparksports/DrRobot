import Foundation
import CommonCrypto

/// The file check itself: walk the chosen folders, say what each file really is,
/// and flag what should not be there. Reading only — the one change Dr Robot can
/// make to a file is a confirmed move into quarantine (see `Quarantine`).
public enum FileScan {
    /// The ledger and session key for this Mac.
    public static let key = "mac"
    /// Files larger than this get their type from the first bytes only.
    public static let maxContentBytes: Int64 = 64 << 20
    /// Files larger than this are not hashed.
    public static let maxHashBytes: Int64 = 2 << 30
    /// Folder names that mark a tree of libraries and generated code rather than things a person saved.
    static let skippedFolders: Set<String> = [
        "node_modules", "venv", ".venv", "virtualenv", "env", "site-packages", "__pycache__", "Pods", "Carthage",
        "DerivedData", ".build", "build", "target", "vendor", "dist", ".gradle", ".cargo", ".npm", ".tox", ".cache",
    ]

    /// Downloads, Documents and Desktop — where files people did not create end up.
    public static func defaultFolders() -> [String] {
        let home = NSHomeDirectory()
        return ["Downloads", "Documents", "Desktop"].map { home + "/" + $0 }.filter { FileManager.default.fileExists(atPath: $0) }
    }

    public static func run(folders: [String], startupItems: Bool = true, mountImages: Bool = true,
                           dataDir: String, save: Bool = true,
                           progress: @escaping (String) -> Void = { _ in }) async -> FileScanResult {
        // One spelling per folder — the short one the user typed, not /private/var/… — and no folder twice.
        var seen = Set<String>()
        var r = FileScanResult(key: key, folders: folders.map(FileDisplay.standard).filter { seen.insert($0).inserted })
        // Permission is checked here, in the engine, so no caller can skip it.
        guard Consent.allowsReadingFiles(dataDir: dataDir) else {
            r.denied = true
            r.warnings = [Consent.filesText]
            return r
        }
        Paths.ensure(dataDir)
        let started = Date()
        // Scratch space for things that must be on disk briefly (a mounted disk image); removed at the end.
        let scratch = dataDir + "/tmp/files-" + UUID().uuidString
        Paths.ensure(scratch)
        defer { try? FileManager.default.removeItem(atPath: scratch) }

        // Only what was really looked at may later be judged as gone when the ledger is brought up to date.
        var lookedIn: [String] = []
        for folder in r.folders {
            if Task.isCancelled { r.cancelled = true; break }
            progress("Looking in " + FileDisplay.homeTilde(folder) + "…")
            if !FileManager.default.isReadableFile(atPath: folder) {
                r.unchecked.append("\(FileDisplay.homeTilde(folder)) — macOS did not let Dr Robot read this folder. "
                    + "Allow it under System Settings → Privacy & Security → Files and Folders, then scan again.")
                continue
            }
            await walk(folder, into: &r, scratch: scratch, mountImages: mountImages, avoid: dataDir, progress: progress)
            if !Task.isCancelled { lookedIn.append(folder) }
        }

        if startupItems, !Task.isCancelled {
            progress("Looking at what starts automatically…")
            let items = await StartupItems.scan()
            r.startupChecked = items.count
            r.startupItems = items.filter { !$0.signals.isEmpty }
        }

        r.durationSeconds = Date().timeIntervalSince(started)
        r.flagged.sort { ($0.severity, $0.path) > ($1.severity, $1.path) }
        if save {
            // Findings kept from other folders — or from startup items, when those were not looked at — are left as they are.
            let spellings = lookedIn.flatMap { FileDisplay.spellings($0) }
            let startupDone = startupItems && !r.cancelled
            r.diff = IssueStore(dataDir: dataDir, serial: key).sync(r.findings, judgingKept: { issue in
                guard let subject = issue.subject else { return false }
                if issue.rule.hasPrefix("S") { return startupDone }
                let p = FileDisplay.expandTilde(subject)
                return spellings.contains { p == $0 || p.hasPrefix($0 + "/") }
            })
            r.sessionDir = FileSessionStore.save(r, dataDir: dataDir)
            r.reportPath = Report.writeFiles(r, dataDir: dataDir)
        }
        return r
    }

    /// One folder. Symlinks are never followed, packages are read as one file, and
    /// anything inside a hidden folder is left alone — that is where tools keep their internals.
    static func walk(_ folder: String, into r: inout FileScanResult, scratch: String, mountImages: Bool, avoid: String,
                     progress: @escaping (String) -> Void) async {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .fileSizeKey,
                                         .contentModificationDateKey, .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
        let root = URL(fileURLWithPath: folder)
        // The enumerator may hand back /private/var/… for a folder given as /var/…: every spelling counts.
        let roots = FileDisplay.spellings(folder).sorted { $0.count > $1.count }
        let folderPath = folder.hasSuffix("/") && folder != "/" ? String(folder.dropLast()) : folder
        // Dr Robot's own data folder holds what it moved out of the way; that is not the user's files.
        let own = FileDisplay.spellings(avoid)
        // The enumerator's error handler cannot touch `r` directly (it escapes), so it collects here.
        var unreadable: [String] = []
        var skipped = Set<String>()
        defer { r.unchecked += unreadable; r.skippedTrees += skipped.count }
        guard let en = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
                                                       options: [.skipsPackageDescendants],
                                                       errorHandler: { url, _ in
            unreadable.append("\(FileDisplay.homeTilde(url.path)) — could not be read (macOS did not allow it, or it is damaged).")
            return true
        }) else { return }
        defer { r.unchecked += unreadable }

        while let url = en.nextObject() as? URL {
            if r.scanned % 64 == 0, Task.isCancelled { r.cancelled = true; return }
            guard let v = try? url.resourceValues(forKeys: keys) else { continue }
            if v.isSymbolicLink == true { continue }
            let isDir = v.isDirectory == true && v.isPackage != true
            if own.contains(where: { url.path == $0 || url.path.hasPrefix($0 + "/") }) {
                if isDir { en.skipDescendants() }
                continue
            }
            let inside = roots.first { url.path.hasPrefix($0 + "/") }
            let relative = inside.map { String(url.path.dropFirst($0.count + 1)) } ?? url.lastPathComponent
            let parts = relative.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            // Hidden folders and folders of tool-managed libraries hold internals, not things people downloaded.
            // A folder like that is not entered at all; the check on the way up covers one whose entry was not seen.
            let above = isDir ? parts : Array(parts.dropLast())
            if let skipAt = above.firstIndex(where: { $0.hasPrefix(".") || FileScan.skippedFolders.contains($0) }) {
                if !parts[skipAt].hasPrefix(".") {
                    skipped.insert(parts[...skipAt].joined(separator: "/"))
                }
                if isDir { en.skipDescendants() }
                continue
            }
            if isDir { continue }

            // Kept and shown the way the folder was given, not as /private/var/….
            let file = inside.map { _ in URL(fileURLWithPath: folderPath + "/" + relative) } ?? url
            if v.isUbiquitousItem == true, v.ubiquitousItemDownloadingStatus != .current {
                r.unchecked.append("\(FileDisplay.homeTilde(file.path)) — kept in iCloud, not on this Mac. Reading it would download it.")
                continue
            }
            if let verdict = await FileInspector.inspect(url: file, folder: folder, values: v, scratch: scratch,
                                                           mountImages: mountImages, unchecked: &r.unchecked) {
                r.flagged.append(verdict)
            }
            r.scanned += 1
            r.bytes += Int64(v.fileSize ?? 0)
            if r.scanned % 100 == 0 { progress("Checked \(r.scanned) files…") }
        }
    }

    /// What a ZIP holds — names, sizes and whether an entry is password-protected.
    public static func zipMembers(_ url: URL) -> [ArchiveInspector.Member]? {
        Zip.entries(url)?.map { ArchiveInspector.Member(name: $0.name, size: $0.uncompressed, encrypted: $0.encrypted) }
    }

    static func sha256(_ url: URL) -> String? {
        guard let fh = FileHandle(forReadingAtPath: url.path) else { return nil }
        defer { try? fh.close() }
        var ctx = CC_SHA256_CTX()
        CC_SHA256_Init(&ctx)
        while let chunk = try? fh.read(upToCount: 1 << 20), !chunk.isEmpty {
            _ = chunk.withUnsafeBytes { CC_SHA256_Update(&ctx, $0.baseAddress, CC_LONG($0.count)) }
        }
        var out = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&out, &ctx)
        return out.map { String(format: "%02x", $0) }.joined()
    }
}

/// One file → what it is and why it needs a look. Everything here opens files to read only.
enum FileInspector {
    static let headSize = 40 * 1024

    static func inspect(url: URL, folder: String, values: URLResourceValues, scratch: String,
                        mountImages: Bool, unchecked: inout [String]) async -> FileVerdict? {
        let path = url.path
        let name = url.lastPathComponent
        let ext = FileType.ext(of: name)
        let size = Int64(values.fileSize ?? 0)
        let isDir = values.isDirectory == true
        let source = AppleChecks.downloadSource(url)
        var signals: [FileSignal] = []
        var note: String?
        var vouched = false
        let executable = !isDir && ((((try? FileManager.default.attributesOfItem(atPath: path))?[.posixPermissions] as? Int) ?? 0) & 0o111) != 0

        for reason in FileNames.cloaks(in: name) {
            signals.append(FileSignal(rule: "F02", severity: .high, title: "The name is dressed up to mislead",
                                      detail: reason, advice: FileRules.advice("F02")))
        }

        var kind: FileKind
        if isDir {
            kind = FileType.claimed(ext: ext) ?? .unknown
            signals += await packageSignals(url: url, kind: kind, mountImages: mountImages, hasFlag: source != nil,
                                             scratch: scratch, note: &note, vouched: &vouched)
        } else {
            let (head, tail) = headAndTail(url, size: size)
            var zipEntries: [Zip.Entry]? = head.starts(with: [0x50, 0x4B]) ? Zip.entries(url) : nil
            if let z = zipEntries, z.isEmpty, !head.starts(with: [0x50, 0x4B, 0x05, 0x06]) { zipEntries = nil }
            kind = FileType.identify(head: head, tail: tail, ext: ext, zipEntries: zipEntries?.map(\.name), size: size)
            // A name that promises a disk image or an installer is taken at its word even when the bytes are odd.
            if kind == .data || kind == .unknown, let c = FileType.claimed(ext: ext), c == .diskImage || c == .installer || c == .macApp {
                kind = c
            }
            // A zipped app or workflow is judged as what it is: an archive holding a program.
            if let z = zipEntries, kind == .macApp || kind == .workflow {
                let v = ArchiveInspector.inspect(members: z.map { ArchiveInspector.Member(name: $0.name, size: $0.uncompressed, encrypted: $0.encrypted) },
                                                 archiveSize: size)
                note = v.unchecked
                signals += v.signals
            } else {
                signals += await contentSignals(url: url, kind: kind, ext: ext, zipEntries: zipEntries, size: size,
                                                hasFlag: source != nil, mountImages: mountImages,
                                                scratch: scratch, note: &note, vouched: &vouched, executable: executable)
            }
        }

        // A program named like a document or a photo.
        let claim = FileType.claimed(ext: ext)
        if kind.canRunCode, let c = claim, c.isInert {
            signals.append(FileSignal(rule: "F01", severity: .critical, title: "This is not what its name says it is",
                                      detail: "Its name says it is \(c.title), but its contents are \(kind.title). A program that pretends to be a document or a photo is a common way to get you to open it.",
                                      advice: FileRules.advice("F01")))
        } else if kind == .webPage || kind == .svg, let c = claim, c.isInert {
            signals.append(FileSignal(rule: "F01", severity: .high, title: "This is not what its name says it is",
                                      detail: "Its name says it is \(c.title), but it is really \(kind.title). A file that opens as a web page when it looks like a document often leads to a fake login or a download.",
                                      advice: FileRules.advice("F01")))
        } else if [.zip, .tarArchive, .archiveOther, .installer, .diskImage].contains(kind), let c = claim, c.isInert, !isDir {
            signals.append(FileSignal(rule: "F01", severity: .high, title: "This is not what its name says it is",
                                      detail: "Its name says it is \(c.title), but it is really \(kind.title).",
                                      advice: FileRules.advice("F01")))
        } else if ext.isEmpty, kind.canRunCode {
            signals.append(FileSignal(rule: "F01", severity: .medium, title: "This is a program with no ending in its name",
                                      detail: "It is \(kind.title), but its name gives no clue. Programs almost always have an ending such as .app or .command.",
                                      advice: FileRules.advice("F01")))
        } else if let c = claim, c.canRunCode, kind.isInert, kind != .empty {
            signals.append(FileSignal(rule: "F01", severity: .low, title: "This is not what its name says it is",
                                      detail: "Its name says it is \(c.title), but its contents are \(kind.title) — a broken or fake download.",
                                      advice: FileRules.advice("F01")))
        }
        if name.hasPrefix("."), kind.canRunCode {
            signals.append(FileSignal(rule: "F02", severity: .high, title: "It is a hidden file, and it is \(kind.title)",
                                      detail: "Files whose names start with a dot are invisible in Finder. A program that hides that way was not meant to be seen.",
                                      advice: FileRules.advice("F02")))
        }
        // Without the download flag macOS opens a program without its usual first-open check — but only
        // for things that open at all: apps, installers, double-clickable scripts, runnable programs.
        let runnable = isDir ? kind == .macApp || kind == .installer || kind == .workflow
            : (kind == .script && ["command", "tool"].contains(ext)) || (kind == .macProgram && executable)
        if source == nil, runnable, !vouched {
            signals.append(FileSignal(rule: "F03", severity: .medium, title: "It carries no download flag",
                                      detail: "Programs downloaded the usual way carry a mark that makes macOS check them the first time they open. This one has none, so macOS opens it without that warning. That is normal for files that came from a USB drive or another computer — and exactly what unwanted software wants.",
                                      advice: FileRules.advice("F03")))
        }
        if let note { unchecked.append("\(FileDisplay.homeTilde(path)) — \(note)") }
        guard !signals.isEmpty else { return nil }
        // invoice.pdf.exe is shown as the PDF it pretends to be; the signal says what it really is.
        let claimedTitle = FileNames.pretendsToBe(name) ?? (ext.isEmpty ? "a file with no ending" : (claim?.title ?? "a .\(ext) file"))
        let sha = (!isDir && size <= FileScan.maxHashBytes) ? FileScan.sha256(url) : nil
        return FileVerdict(id: FileVerdict.identifier(for: path), path: path, folder: folder, name: name, size: size,
                           modified: values.contentModificationDate, claimed: claimedTitle, actual: kind.title,
                           sha256: sha, source: source, signals: signals)
    }

    /// Regular files, by what they really are.
    static func contentSignals(url: URL, kind: FileKind, ext: String, zipEntries: [Zip.Entry]?, size: Int64, hasFlag: Bool,
                               mountImages: Bool, scratch: String, note: inout String?, vouched: inout Bool,
                               executable: Bool) async -> [FileSignal] {
        func text(limit: Int = 2 << 20) -> String {
            guard let fh = FileHandle(forReadingAtPath: url.path) else { return "" }
            defer { try? fh.close() }
            let d = (try? fh.read(upToCount: limit)) ?? Data()
            return String(data: d, encoding: .utf8) ?? ""
        }
        switch kind {
        case .macProgram:
            // A library or object file is not something anyone opens; only a program that can run is judged.
            guard executable else { return [] }
            return await AppleChecks.trust(url.path, what: kind.title, hasFlag: hasFlag, vouched: &vouched)
        case .installer:
            return await AppleChecks.installerSignals(url.path, hasFlag: hasFlag, vouched: &vouched)
        case .diskImage:
            guard mountImages else {
                note = "disk image not opened (looking inside was switched off)"
                return []
            }
            return await AppleChecks.diskImageSignals(url.path, scratch: scratch, hasFlag: hasFlag, note: &note, vouched: &vouched)
        case .windowsProgram, .windowsInstaller, .linuxProgram:
            let windows = kind == .windowsProgram || kind == .windowsInstaller
            return [FileSignal(rule: "F07", severity: .low,
                               title: windows ? "This is a Windows program" : "This is a program for another kind of computer",
                               detail: "It cannot run on this Mac, but it will run if someone opens it on \(windows ? "a Windows computer" : "the kind of computer it was made for").",
                               advice: FileRules.advice("F07"))]
        case .windowsScript, .windowsShortcut:
            var out: [FileSignal] = []
            if kind == .windowsScript { out = AppleChecks.scriptSignals(text(), actual: kind) }
            if out.isEmpty {
                out.append(FileSignal(rule: "F07", severity: kind == .windowsShortcut ? .medium : .low,
                                      title: kind == .windowsShortcut ? "This is a Windows shortcut" : "This is a Windows script",
                                      detail: "It does nothing on this Mac, but on a Windows computer it can run commands or fetch a program. Files like this arrive as email attachments and chat downloads.",
                                      advice: FileRules.advice("F07")))
            }
            return out
        case .apk:
            return ArchiveInspector.apkSignals(url)
        case .appleScript:
            let t = text()
            return t.isEmpty ? [FileSignal(rule: "F09", severity: .medium, title: "This is a compiled script",
                                           detail: "AppleScripts can control this Mac. This one is compiled, so its commands cannot be read.",
                                           advice: FileRules.advice("F09"))]
                            : AppleChecks.scriptSignals(t, actual: kind)
        case .terminalSettings:
            return AppleChecks.terminalSignals(url)
        case .workflow:
            return AppleChecks.workflowSignals(url)
        case .configProfile:
            return AppleChecks.profileSignals(url)
        case .script:
            return AppleChecks.scriptSignals(text(), actual: kind)
        case .officeDocument, .officeLegacy, .rtf:
            return DocumentInspector.signals(url: url, kind: kind)
        case .pdf:
            if DocumentInspector.pdfIsEncrypted(url) { note = "password-protected PDF — Dr Robot cannot look inside" }
            return DocumentInspector.signals(url: url, kind: kind)
        case .zip:
            guard let entries = zipEntries else {
                note = "ZIP archive Dr Robot could not read"
                return []
            }
            let v = ArchiveInspector.inspect(members: entries.map { ArchiveInspector.Member(name: $0.name, size: $0.uncompressed, encrypted: $0.encrypted) },
                                             archiveSize: size)
            note = v.unchecked
            return v.signals
        case .javaArchive:
            return [FileSignal(rule: "F07", severity: .low, title: "This is a Java program",
                               detail: "It cannot run unless Java is installed, and then it can do anything on this Mac. Java programs are a common way to attack computers.",
                               advice: FileRules.advice("F07"))]
        case .tarArchive, .archiveOther:
            if kind == .tarArchive || FileType.extensions(of: url.lastPathComponent).contains("tar") {
                guard let members = await ArchiveInspector.tarMembers(url) else {
                    note = "archive Dr Robot could not list"
                    return []
                }
                let v = ArchiveInspector.inspect(members: members, archiveSize: size)
                note = v.unchecked
                return v.signals
            }
            note = "compressed archive (\(ext.isEmpty ? "unknown kind" : "." + ext)) — Dr Robot cannot look inside this kind of archive"
            return []
        default:
            return []
        }
    }

    /// Folders that behave as one file: apps, installers, workflows.
    static func packageSignals(url: URL, kind: FileKind, mountImages: Bool, hasFlag: Bool,
                               scratch: String, note: inout String?, vouched: inout Bool) async -> [FileSignal] {
        switch kind {
        case .macApp:
            return await AppleChecks.appSignals(url, hasFlag: hasFlag, vouched: &vouched)
        case .installer:
            return await AppleChecks.installerSignals(url.path, hasFlag: hasFlag, vouched: &vouched)
        case .workflow:
            return AppleChecks.workflowSignals(url)
        case .appleScript:
            return [FileSignal(rule: "F09", severity: .medium, title: "This is a compiled script",
                               detail: "AppleScripts can control this Mac. This one is compiled, so its commands cannot be read.",
                               advice: FileRules.advice("F09"))]
        default:
            return await AppleChecks.trust(url.path, what: kind.title, hasFlag: hasFlag, vouched: &vouched)
        }
    }

    /// The first 40 KB, and for disk images the last 512 bytes where the trailer lives.
    static func headAndTail(_ url: URL, size: Int64) -> (Data, Data?) {
        guard let fh = FileHandle(forReadingAtPath: url.path) else { return (Data(), nil) }
        defer { try? fh.close() }
        let head = (try? fh.read(upToCount: headSize)) ?? Data()
        var tail: Data?
        if size >= 512 {
            tail = (try? Zip.read(fh, UInt64(size) - 512, 512)) ?? nil
        }
        return (head, tail)
    }
}

extension FileScanResult {
    /// One finding per rule per file, shaped for the issue ledger.
    public var findings: [Finding] {
        flagged.flatMap { v in
            // The home-tilde path, so that ~/Downloads and ~ give the same issue for the same file.
            let subject = v.displayPath
            return v.signals.map { s in
                Finding(rule: s.rule, severity: s.severity, subject: subject,
                        title: "\(v.name): \(s.title)",
                        evidence: [v.displayPath, "Says it is \(v.claimed) · really \(v.actual)", s.detail]
                            + (v.source.map { [$0] } ?? []),
                        whatItMeans: s.detail, whatYouCanDo: s.advice)
            }
        }
        + startupItems.map { item in
            (item.signals).map { s in
                Finding(rule: s.rule, severity: s.severity, subject: item.displayPath,
                        title: "Starts automatically — \(item.label): \(s.title)",
                        evidence: [item.displayPath, s.detail] + (item.programPath.map { ["Program: " + $0] } ?? []),
                        whatItMeans: s.detail, whatYouCanDo: s.advice)
            }
        }.flatMap { $0 }
    }

}

/// Where file scans are kept: `sessions/files/<key>/<timestamp>/filescan.json`.
public enum FileSessionStore {
    public static func sessionsDir(_ dataDir: String, _ key: String) -> String { dataDir + "/sessions/files/" + key }

    @discardableResult
    public static func save(_ r: FileScanResult, dataDir: String) -> String? {
        var copy = r
        copy.sessionDir = nil
        copy.reportPath = nil
        copy.diff = nil
        guard let json = try? SessionStore.encoder.encode(copy) else { return nil }
        let base = sessionsDir(dataDir, r.key) + "/" + Paths.stamp(r.startedAt)
        var dir = base
        var n = 2
        while FileManager.default.fileExists(atPath: dir) {
            dir = base + "-" + String(n)
            n += 1
        }
        Paths.ensure(dir)
        guard FileManager.default.createFile(atPath: dir + "/filescan.json", contents: json,
                                             attributes: [.posixPermissions: 0o600]) else { return nil }
        FileManager.default.createFile(atPath: sessionsDir(dataDir, r.key) + "/latest.json", contents: json,
                                       attributes: [.posixPermissions: 0o600])
        return dir
    }

    public static func latest(dataDir: String, key: String = FileScan.key) -> FileScanResult? {
        guard let d = FileManager.default.contents(atPath: sessionsDir(dataDir, key) + "/latest.json") else { return nil }
        return try? SessionStore.decoder.decode(FileScanResult.self, from: d)
    }
}
