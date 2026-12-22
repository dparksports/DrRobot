import Foundation

/// What a file really is. Read from its bytes, never from its name.
public enum FileKind: String, Sendable, Codable, CaseIterable {
    case macProgram, macApp, installer, diskImage
    case windowsProgram, windowsScript, windowsShortcut, windowsInstaller
    case linuxProgram, apk, javaArchive
    case appleScript, terminalSettings, workflow, configProfile
    case zip, tarArchive, archiveOther
    case officeDocument, officeLegacy
    case pdf, rtf, webPage, svg, script
    case text, plist, image, media, data, empty, unknown

    /// Can make a computer (a Mac, a PC or a phone) do something on its own.
    public var canRunCode: Bool {
        switch self {
        case .macProgram, .macApp, .installer, .windowsProgram, .windowsScript, .windowsInstaller,
             .linuxProgram, .apk, .javaArchive, .appleScript, .terminalSettings, .workflow,
             .configProfile, .script:
            return true
        default:
            return false
        }
    }

    /// Just content — opening it only shows it.
    public var isInert: Bool {
        switch self {
        case .officeDocument, .officeLegacy, .pdf, .rtf, .text, .image, .media, .data, .empty, .unknown, .plist:
            return true
        default:
            return false
        }
    }

    /// Plain words for the report: "a Mac program", "a photo"…
    public var title: String {
        switch self {
        case .macProgram: return "a Mac program"
        case .macApp: return "a Mac app"
        case .installer: return "an installer package"
        case .diskImage: return "a disk image"
        case .windowsProgram: return "a Windows program"
        case .windowsScript: return "a Windows script"
        case .windowsShortcut: return "a Windows shortcut"
        case .windowsInstaller: return "a Windows installer"
        case .linuxProgram: return "a program for Linux or Android"
        case .apk: return "an Android app file"
        case .javaArchive: return "a Java program"
        case .appleScript: return "an AppleScript"
        case .terminalSettings: return "a Terminal settings file"
        case .workflow: return "an Automator workflow"
        case .configProfile: return "a configuration profile"
        case .zip: return "a ZIP archive"
        case .tarArchive: return "a tar archive"
        case .archiveOther: return "a compressed archive"
        case .officeDocument: return "an Office document"
        case .officeLegacy: return "an old-format Office document"
        case .pdf: return "a PDF"
        case .rtf: return "an RTF document"
        case .webPage: return "a web page"
        case .svg: return "an SVG image"
        case .script: return "a script"
        case .text: return "a text file"
        case .plist: return "a settings file"
        case .image: return "a photo or picture"
        case .media: return "a video or sound file"
        case .data: return "a data file"
        case .empty: return "an empty file"
        case .unknown: return "an unrecognized file"
        }
    }
}

/// File names and file bytes → kinds.
public enum FileType {
    /// Scripts that only make sense on Windows.
    static let windowsScriptExts: Set<String> = ["bat", "cmd", "ps1", "psm1", "vbs", "vbe", "js", "jse", "mjs", "wsf", "wsh", "hta", "reg"]
    static let scriptExts: Set<String> = [
        "sh", "zsh", "bash", "csh", "tcsh", "ksh", "fish", "command", "tool", "scpt", "applescript",
        "py", "rb", "pl", "php", "cgi", "perl", "awk", "swift", "dockerfile", "makefile", "r",
    ]
    static let imageExts: Set<String> = ["jpg", "jpeg", "png", "gif", "webp", "heic", "heif", "bmp", "tif", "tiff", "ico", "icns"]
    static let mediaExts: Set<String> = ["mp3", "mp4", "m4a", "m4v", "mov", "wav", "aac", "avi", "mkv", "flac", "ogg", "aiff", "aif", "wma", "wmv", "3gp"]
    static let archiveExts: Set<String> = ["zip", "tar", "gz", "tgz", "bz2", "xz", "zst", "7z", "rar", "cab", "lzh", "jar", "apk"]
    /// Folders that behave as one file and can hold programs.
    static let packageExts: Set<String> = [
        "app", "pkg", "mpkg", "xip", "workflow", "scptd", "osax", "prefpane", "kext", "plugin",
        "saver", "action", "qlgenerator", "inputmethod", "colorpicker", "dictionary", "service", "bundle", "framework",
    ]

    /// The last ending of a name, lowercased and without the dot. "" when there is none.
    public static func ext(of name: String) -> String {
        let base = (name as NSString).lastPathComponent
        guard let dot = base.lastIndex(of: "."), dot != base.startIndex, dot != base.index(before: base.endIndex) else { return "" }
        return String(base[base.index(after: dot)...]).lowercased()
    }

    /// Every ending of a name, outermost last: "a.tar.gz" → ["tar", "gz"].
    public static func extensions(of name: String) -> [String] {
        let base = (name as NSString).lastPathComponent
        var parts = base.split(separator: ".").map(String.init)
        guard parts.count > 1 else { return [] }
        parts.removeFirst()
        return parts.map { $0.lowercased() }
    }

    /// What the name claims, from the ending alone.
    public static func claimed(ext: String) -> FileKind? {
        switch ext {
        case "app": return .macApp
        case "pkg", "mpkg", "xip": return .installer
        case "dmg", "iso", "toast", "img", "sparseimage", "sparsebundle": return .diskImage
        case "exe", "scr", "com", "dll", "cpl", "pif", "gadget", "application": return .windowsProgram
        case "msi", "msp", "mst": return .windowsInstaller
        case "lnk": return .windowsShortcut
        case "apk", "xapk", "apks": return .apk
        case "jar": return .javaArchive
        case "scpt", "applescript": return .appleScript
        case "terminal": return .terminalSettings
        case "workflow": return .workflow
        case "mobileconfig", "configprofile": return .configProfile
        case "elf", "bin": return .linuxProgram
        case "zip": return .zip
        case "tar", "tgz": return .tarArchive
        case "gz", "bz2", "xz", "zst", "7z", "rar", "cab", "lzh", "sit", "sitx": return .archiveOther
        case "docx", "docm", "xlsx", "xlsm", "pptx", "pptm", "pages", "numbers", "key", "odt", "ods", "odp":
            return .officeDocument
        case "doc", "dot", "xls", "xla", "pps", "ppt", "pot", "wbk": return .officeLegacy
        case "pdf": return .pdf
        case "rtf": return .rtf
        case "html", "htm", "mht", "mhtml", "webarchive", "shtml": return .webPage
        case "svg": return .svg
        case "txt", "csv", "md", "json", "log", "tsv", "yml", "yaml", "eml", "xml", "ics", "tex": return .text
        case "plist": return .plist
        case "db", "sqlite", "sqlite3": return .data
        case "command", "tool": return .script
        default:
            if windowsScriptExts.contains(ext) { return .windowsScript }
            if scriptExts.contains(ext) { return .script }
            if imageExts.contains(ext) { return .image }
            if mediaExts.contains(ext) { return .media }
            return nil
        }
    }

    /// What the bytes say. `head` is the first 40 KB, `tail` the last 512 bytes, `zipEntries`
    /// the names inside when the file is a ZIP (its real type depends on them).
    public static func identify(head: Data, tail: Data? = nil, ext: String,
                                zipEntries: [String]? = nil, size: Int64) -> FileKind {
        if size == 0 { return .empty }
        let b = [UInt8](head.prefix(65_536))
        guard !b.isEmpty else { return .unknown }
        let text = String(data: Data(b), encoding: .utf8) ?? ""
        func starts(_ s: [UInt8]) -> Bool { b.starts(with: s) }
        func ascii(_ i: Int, _ s: String) -> Bool {
            let bytes = Array(s.utf8)
            return i + bytes.count <= b.count && Array(b[i..<(i + bytes.count)]) == bytes
        }

        if starts([0xFE, 0xED, 0xFA, 0xCF]) || starts([0xCF, 0xFA, 0xED, 0xFE])
            || starts([0xFE, 0xED, 0xFA, 0xCE]) || starts([0xCE, 0xFA, 0xED, 0xFE])
            || starts([0xCA, 0xFE, 0xBA, 0xBE]) { return .macProgram }
        if ascii(0, "xar!") { return .installer }
        if starts([0x4D, 0x5A]) { return .windowsProgram }
        if starts([0x7F, 0x45, 0x4C, 0x46]) { return .linuxProgram }
        if starts([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) { return ext == "msi" ? .windowsInstaller : .officeLegacy }
        if text.hasPrefix("%PDF-") { return .pdf }
        if text.hasPrefix("{\\rtf") { return .rtf }
        if starts([0x50, 0x4B, 0x03, 0x04]) || starts([0x50, 0x4B, 0x05, 0x06]) || starts([0x50, 0x4B, 0x07, 0x08]) {
            let names = zipEntries ?? []
            if names.contains("AndroidManifest.xml") { return .apk }
            if names.contains("[Content_Types].xml") { return .officeDocument }
            if names.contains(where: { $0.contains(".app/Contents/") }) { return .macApp }
            if names.contains("Contents/document.wflow") { return .workflow }
            if names.contains("META-INF/MANIFEST.MF") { return .javaArchive }
            return .zip
        }
        if text.hasPrefix("bplist") { return plistKind(ext) }
        if text.hasPrefix("<?xml") && text.range(of: "<plist", options: .caseInsensitive) != nil { return plistKind(ext) }
        if starts([0x4C, 0x00, 0x00, 0x00, 0x01, 0x14, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46]) {
            return .windowsShortcut
        }
        if ascii(257, "ustar") { return .tarArchive }
        if starts([0x1F, 0x8B]) || ascii(0, "BZh") || starts([0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00])
            || starts([0x28, 0xB5, 0x2F, 0xFD]) || starts([0x37, 0x7A, 0xBC, 0xAF, 0x27, 0x1C])
            || ascii(0, "Rar!\u{1A}\u{07}") {
            return .archiveOther
        }
        if ascii(0, "SQLite format 3") { return .data }

        // Pictures and sound
        if starts([0xFF, 0xD8, 0xFF]) || starts([0x89, 0x50, 0x4E, 0x47]) || ascii(0, "GIF8") || ascii(0, "BM")
            || ascii(0, "II*\0") || ascii(0, "MM\0*") || ascii(0, "icns") { return .image }
        if ascii(0, "RIFF") {
            if ascii(8, "WEBP") { return .image }
            if ascii(8, "WAVE") || ascii(8, "AVI ") { return .media }
        }
        if ascii(4, "ftyp") {
            let brand = String(data: Data(b[8..<min(12, b.count)]), encoding: .ascii) ?? ""
            return ["heic", "heix", "hevc", "hevx", "mif1", "msf1"].contains(brand) ? .image : .media
        }
        if ascii(0, "OggS") || ascii(0, "fLaC") || ascii(0, "ID3") || starts([0x1A, 0x45, 0xDF, 0xA3])
            || (b[0] == 0xFF && b.count > 1 && [0xFB, 0xF3, 0xF2].contains(b[1])) { return .media }

        // Disk images: a UDIF trailer at the end, or a volume header at a fixed offset.
        if let tail, [UInt8](tail.prefix(4)) == Array("koly".utf8) { return .diskImage }
        if ascii(1024, "H+") || ascii(1024, "HX") || ascii(0x8001, "CD001") { return .diskImage }

        // Text-shaped things
        if isText(text, b) {
            let lower = text.lowercased()
            let trimmed = lower.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("#!") { return .script }
            let firstK = lower.prefix(1024)
            if trimmed.hasPrefix("<!doctype html") || trimmed.hasPrefix("<html") || firstK.contains("<html") {
                return .webPage
            }
            if lower.prefix(2048).contains("<svg") { return .svg }
            if windowsScriptExts.contains(ext) { return .windowsScript }
            if scriptExts.contains(ext) { return .script }
            if ext == "mobileconfig" || ext == "terminal" { return plistKind(ext) }
            return .text
        }
        if ext == "scpt" { return .appleScript }   // compiled
        if ext == "apk" { return .apk }
        return .data
    }

    static func plistKind(_ ext: String) -> FileKind {
        switch ext {
        case "mobileconfig", "configprofile": return .configProfile
        case "terminal": return .terminalSettings
        case "scpt", "applescript": return .appleScript
        case "workflow": return .workflow
        default: return .plist
        }
    }

    /// No NUL bytes, valid UTF-8, and almost everything printable.
    static func isText(_ text: String, _ bytes: [UInt8]) -> Bool {
        guard !text.isEmpty, !bytes.contains(0) else { return false }
        var printable = 0
        for scalar in text.unicodeScalars {
            if scalar.value >= 0x20 || scalar == "\n" || scalar == "\r" || scalar == "\t" { printable += 1 }
        }
        return Double(printable) / Double(text.unicodeScalars.count) > 0.95
    }
}
