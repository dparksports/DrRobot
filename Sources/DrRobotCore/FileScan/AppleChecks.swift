import Foundation

/// What macOS itself can say about a program: who signed it, whether Apple vouches
/// for it, what an installer or a disk image contains, and what a profile would change.
/// Every call here only looks; nothing is opened, run or installed.
public enum AppleChecks {
    public struct Signature: Sendable, Equatable {
        public var signed = false
        public var identifier: String?
        /// The leaf certificate, e.g. "Developer ID Application: Acme Inc (ABCDE12345)".
        public var authority: String?
        public var team: String?
        public var adhoc = false
        /// Signed by Apple itself.
        public var isApple = false

        /// Who the user should recognize: "Acme Inc (ABCDE12345)".
        public var developer: String? {
            guard let a = authority else { return nil }
            for prefix in ["Developer ID Application: ", "3rd Party Mac Developer Application: ", "Mac Developer Installer: ", "Developer ID Installer: "] {
                if a.hasPrefix(prefix) { return String(a.dropFirst(prefix.count)) }
            }
            return a
        }

        public init() {}
    }

    public struct Gatekeeper: Sendable, Equatable {
        public var accepted: Bool
        public var source: String?
        public var detail: String

        /// Passed Apple's notarization check, or is Apple's own software.
        public var notarized: Bool {
            guard let s = source else { return false }
            return s.hasPrefix("Notarized") || s == "Apple System" || s == "macAppStore" || s.hasPrefix("Apple ")
        }

        public init(accepted: Bool, source: String?, detail: String) {
            self.accepted = accepted
            self.source = source
            self.detail = detail
        }
    }

    /// `codesign -dv`: who signed the code at this path.
    public static func publisher(_ path: String) async -> Signature {
        var s = Signature()
        guard let r = try? await Shell.run("/usr/bin/codesign", ["-dv", "--verbose=4", path], timeout: 20) else { return s }
        s.signed = r.ok
        var firstAuthority: String?
        for line in lines(r.err + "\n" + r.out) {
            if line.hasPrefix("Identifier=") {
                s.identifier = String(line.dropFirst(12))
            } else if line.hasPrefix("Authority=") {
                let a = String(line.dropFirst(10))
                if firstAuthority == nil { firstAuthority = a }
            } else if line.hasPrefix("TeamIdentifier=") {
                let t = String(line.dropFirst(14))
                s.team = t == "not set" ? nil : t
            } else if line.hasPrefix("flags=") {
                s.adhoc = line.contains("adhoc") || line.contains("linker-signed")
            }
        }
        s.authority = firstAuthority
        if let leaf = firstAuthority {
            s.isApple = leaf.hasSuffix("Software Signing") || leaf == "Software Signing" || leaf.hasPrefix("Apple Code Signing")
        } else if s.signed {
            s.adhoc = true   // a signature with no certificate behind it
        }
        return s
    }

    /// `spctl --assess`: the same verdict Gatekeeper gives when the item is first opened.
    public static func gatekeeper(_ path: String, installer: Bool = false) async -> Gatekeeper? {
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let args = ["--assess", "--type", installer ? "install" : "execute", "--verbose=4", path]
        guard let r = try? await Shell.run("/usr/sbin/spctl", args, timeout: 30) else { return nil }
        let text = r.out + "\n" + r.err
        var source: String?
        for line in lines(text) where line.hasPrefix("source=") { source = String(line.dropFirst(7)) }
        let detail = lines(text).first { $0.contains("(") } ?? ""
        return Gatekeeper(accepted: r.ok && text.contains("accepted"), source: source, detail: detail)
    }

    /// `pkgutil --check-signature`: "signed by a certificate trusted by macOS" or "no signature".
    public static func installerSignature(_ path: String) async -> (status: String, signedBy: String?)? {
        guard let r = try? await Shell.run("/usr/sbin/pkgutil", ["--check-signature", path], timeout: 30) else { return nil }
        var status: String?
        var by: String?
        for raw in lines(r.out + "\n" + r.err) {
            let line = trim(raw)
            if line.hasPrefix("Status:") { status = trim(String(line.dropFirst(8))) }
            if line.hasPrefix("Signed By:") { by = trim(String(line.dropFirst(10))) }
        }
        guard let s = status else { return nil }
        return (s, by)
    }

    /// The scripts an installer package would run while installing (names only, never run).
    public static func installerScripts(_ path: String) async -> [String] {
        guard let r = try? await Shell.run("/usr/bin/xar", ["-tf", path], timeout: 30), r.ok else { return [] }
        let names = ["preinstall", "postinstall", "preflight", "postflight", "checkinstall", "preupgrade", "postupgrade"]
        return lines(r.out).map { ($0 as NSString).lastPathComponent }.filter { names.contains($0) }
    }

    /// The apps and installers inside a disk image. The image is mounted read-only, hidden from
    /// Finder and never opened, into `mountRoot`, and is always detached again.
    public static func diskImageContents(_ path: String, mountRoot: String) async -> [String]? {
        Paths.ensure(mountRoot)
        let attach = try? await Shell.run("/usr/bin/hdiutil",
            ["attach", path, "-readonly", "-nobrowse", "-noautoopen", "-noverify", "-noautofsck", "-mountpoint", mountRoot],
            timeout: 90)
        var found: [String] = []
        if attach?.ok == true,
           let en = FileManager.default.enumerator(at: URL(fileURLWithPath: mountRoot), includingPropertiesForKeys: nil,
                                                    options: [.skipsPackageDescendants, .skipsHiddenFiles]) {
            while let u = en.nextObject() as? URL {
                if ["app", "pkg", "mpkg"].contains(FileType.ext(of: u.lastPathComponent)) && en.level <= 3 {
                    found.append(u.path)
                    en.skipDescendants()
                }
            }
        }
        _ = try? await Shell.run("/usr/bin/hdiutil", ["detach", mountRoot, "-force"], timeout: 60)
        return attach?.ok == true ? found : nil
    }

    /// A property-list file read as data. Parsing only — nothing in it is executed.
    public static func plist(_ url: URL) -> [String: Any]? {
        guard let d = try? Data(contentsOf: url), d.count <= 8 << 20,
              let obj = try? PropertyListSerialization.propertyList(from: d, options: [], format: nil) else { return nil }
        return obj as? [String: Any]
    }

    /// Where a file came from, as macOS recorded it: "downloaded by Safari on Dec 20, 2026 at 8:55 PM from example.com".
    /// Nil when the file carries no download flag — macOS then opens it without its usual first-open warning.
    public static func downloadSource(_ url: URL) -> String? {
        guard let q = try? url.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties, !q.isEmpty else { return nil }
        var line = "downloaded by " + ((q["LSQuarantineAgentName"] as? String) ?? "an app")
        var date: Date?
        if let d = q["LSQuarantineTimeStamp"] as? Date {
            date = d
        } else if let n = q["LSQuarantineTimeStamp"] as? NSNumber {
            // Stored as seconds since 2001; a value that large can only be since 1970.
            date = Date(timeIntervalSinceReferenceDate: n.doubleValue > 1_000_000_000 ? n.doubleValue - 978_307_200 : n.doubleValue)
        }
        if let date { line += " on " + fmtDate(date) }
        if let origin = (q["LSQuarantineOriginURL"] as? String).flatMap({ URL(string: $0) })?.host { line += " from " + origin }
        return line
    }

    /// What a configuration profile (.mobileconfig) would change.
    public static func profileSignals(_ url: URL) -> [FileSignal] {
        func signal(_ sev: Severity, _ notes: [String]) -> FileSignal {
            FileSignal(rule: "F08", severity: sev, title: "This is a configuration profile",
                       detail: notes.joined(separator: " "), advice: FileRules.advice("F08"))
        }
        guard let plist = plist(url) else {
            return [signal(.medium, ["Dr Robot could not read this profile, so it cannot say what it would change."])]
        }
        var payloads: [[String: Any]] = []
        if let p = plist["PayloadContent"] as? [[String: Any]] {
            payloads = p
        } else if let blob = plist["PayloadContent"] as? Data,
                  let inner = try? PropertyListSerialization.propertyList(from: blob, options: [], format: nil) as? [String: Any],
                  let p = inner["PayloadContent"] as? [[String: Any]] {
            payloads = p
        }
        var severity: Severity = .medium
        var notes: [String] = []
        var others: [String] = []
        func raise(_ s: Severity) { if s > severity { severity = s } }
        let names: [String: String] = [
            "com.apple.dns": "DNS servers", "com.apple.vpn": "a VPN", "com.apple.mail.managed": "Mail accounts",
            "com.apple.security.firewall": "the firewall", "com.apple.gamecenter": "Game Center",
            "com.apple.airplay": "AirPlay", "com.apple.softwareupdate": "software updates",
        ]
        for p in payloads {
            let type = p["PayloadType"] as? String ?? "unknown"
            let proxyKeys = ["HTTPProxy", "HTTPSProxy", "SOCKSProxy", "FTPProxy", "ProxyAutoConfigEnable"]
            let setsProxy = type.hasPrefix("com.apple.proxy")
                || proxyKeys.contains { (p[$0] as? String).map { !$0.isEmpty } ?? ((p[$0] as? Bool) ?? false) }
            if type.hasPrefix("com.apple.mdm") || plist["HasFullAccess"] != nil {
                notes.append("It hands control of this Mac to an organization, which can install, remove and lock things.")
                raise(.critical)
            } else if type.hasPrefix("com.apple.security.root") {
                notes.append("It installs a root certificate that macOS will trust for every website — whoever holds its key could read your “secure” traffic.")
                raise(.critical)
            } else if type.hasPrefix("com.apple.security.") && !type.contains("sos") {
                notes.append("It installs a certificate or identity that macOS will trust.")
                raise(.high)
            } else if setsProxy {
                notes.append("It routes your internet traffic through a server someone else chose, where it can be watched or changed.")
                raise(.critical)
            } else if type.hasPrefix("com.apple.TCC") {
                notes.append("It changes which apps may see your files, camera, microphone and location.")
                raise(.high)
            } else if let named = names[type] {
                others.append(named)
            } else if type.hasPrefix("com.apple.applicationaccess") {
                others.append("restrictions on what the Mac may do")
            } else {
                others.append("settings" + (type.contains(".") ? " (“" + type + "”)" : ""))
            }
        }
        if !others.isEmpty { notes.append("It changes: " + others.joined(separator: ", ") + ".") }
        if notes.isEmpty { notes.append("Dr Robot found nothing alarming in it, but only install a profile you went looking for.") }
        return [signal(severity, notes)]
    }

    /// A Terminal settings file can carry a command that runs the moment it is double-clicked.
    public static func terminalSignals(_ url: URL) -> [FileSignal] {
        guard let plist = plist(url) else { return [] }
        var commands: [String] = []
        func scan(_ dict: [String: Any]) {
            if let c = dict["CommandString"] as? String, !c.isEmpty { commands.append(c) }
            for arr in dict.values where arr is [[String: Any]] { (arr as! [[String: Any]]).forEach(scan) }
        }
        scan(plist)
        guard let first = commands.first else { return [] }
        let phrases = ScriptInspector.phrases(in: first)
        let hidden = ScriptInspector.isObfuscated(first)
        var detail = "The command is: " + first.replacingOccurrences(of: "\n", with: " ; ").prefix(180)
        if !phrases.isEmpty { detail += ". It " + phrases.joined(separator: ", ") + "." }
        if hidden { detail += " Its real instructions are hidden inside a long block of encoded text." }
        return [FileSignal(rule: "F09", severity: hidden || ScriptInspector.isSevere(first) ? .high : .medium,
                           title: "This file runs a command in Terminal when opened",
                           detail: String(detail), advice: FileRules.advice("F09"))]
    }

    /// An Automator workflow can contain "Run Shell Script" or "Run AppleScript" steps.
    public static func workflowSignals(_ url: URL) -> [FileSignal] {
        var data = FileManager.default.contents(atPath: url.appendingPathComponent("Contents/document.wflow").path)
        if data == nil, let e = Zip.find(url, "Contents/document.wflow") { data = Zip.readEntry(url, e) }
        guard let d = data, d.count <= 16 << 20,
              let obj = try? PropertyListSerialization.propertyList(from: d, options: [], format: nil) else {
            return [FileSignal(rule: "F09", severity: .medium, title: "This is a workflow Dr Robot could not read",
                               detail: "Automator workflows can run commands. This one could not be opened to check.",
                               advice: FileRules.advice("F09"))]
        }
        var commands: [String] = []
        var runsScript = false
        func walk(_ any: Any) {
            if let dict = any as? [String: Any] {
                let bundle = ((dict["AMActionBundlePath"] as? String) ?? "") + " " + ((dict["CFBundleIdentifier"] as? String) ?? "")
                if bundle.contains("RunShellScript") || bundle.contains("Run Shell Script") || bundle.contains("RunScript")
                    || bundle.contains("Run AppleScript") || bundle.contains("RunAppleScript") {
                    runsScript = true
                    for source in [dict, dict["ActionParameters"] as? [String: Any]].compactMap({ $0 }) {
                        for key in ["COMMAND_STRING", "source", "script"] {
                            if let c = source[key] as? String, !c.isEmpty, !commands.contains(c) { commands.append(c) }
                        }
                    }
                }
                dict.values.forEach(walk)
            } else if let arr = any as? [Any] {
                arr.forEach(walk)
            }
        }
        walk(obj)
        guard runsScript else { return [] }
        let text = commands.joined(separator: "\n")
        let phrases = ScriptInspector.phrases(in: text)
        var detail = commands.isEmpty
            ? "It contains a step that runs a script whose text Dr Robot could not read."
            : "The commands are: " + text.replacingOccurrences(of: "\n", with: " ; ").prefix(180)
        if !phrases.isEmpty { detail += ". It " + phrases.joined(separator: ", ") + "." }
        return [FileSignal(rule: "F09", severity: !text.isEmpty && (ScriptInspector.isObfuscated(text) || ScriptInspector.isSevere(text)) ? .high : .medium,
                           title: "This workflow runs commands when opened",
                           detail: String(detail), advice: FileRules.advice("F09"))]
    }

    /// A bare script or program: what it does, in plain words. Empty when it is unremarkable.
    public static func scriptSignals(_ text: String, actual: FileKind) -> [FileSignal] {
        let phrases = ScriptInspector.phrases(in: text)
        let hidden = ScriptInspector.isObfuscated(text)
        guard !phrases.isEmpty || hidden else { return [] }
        var detail: String
        if phrases.isEmpty {
            detail = "Its real instructions are hidden inside a long block of encoded text, so what it does cannot be read."
        } else {
            detail = "It " + phrases.joined(separator: ", ") + "."
            if hidden { detail += " Part of it is hidden inside a long block of encoded text." }
        }
        return [FileSignal(rule: "F06", severity: hidden || ScriptInspector.isSevere(text) ? .high : .medium,
                           title: "This script does things you should know about",
                           detail: detail, advice: FileRules.advice("F06"))]
    }
}

/// What is set to launch by itself on this Mac. Read-only: a plist is parsed, never loaded.
public enum StartupItems {
    public static func defaultFolders() -> [String] {
        [NSHomeDirectory() + "/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons"]
    }

    static let interpreters: Set<String> = [
        "sh", "bash", "zsh", "dash", "csh", "tcsh", "ksh", "fish", "env", "osascript",
        "perl", "ruby", "python", "python2", "python3", "node", "php",
    ]

    /// Every launch agent and daemon in these folders, each with whatever was found wrong with it.
    public static func scan(folders: [String]? = nil) async -> [StartupItem] {
        var out: [StartupItem] = []
        let userAgents = NSHomeDirectory() + "/Library/LaunchAgents"
        for folder in folders ?? defaultFolders() {
            for name in ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []) where name.hasSuffix(".plist") {
                out.append(await inspect(path: folder + "/" + name, userLevel: folder == userAgents))
            }
        }
        return out.sorted { ($0.severity, $0.label) > ($1.severity, $1.label) }
    }

    static func inspect(path: String, userLevel: Bool) async -> StartupItem {
        let fm = FileManager.default
        let name = (path as NSString).lastPathComponent
        let id = FileVerdict.identifier(for: path)
        func make(_ program: String?, _ command: String, _ load: Bool, _ alive: Bool, _ signals: [FileSignal]) -> StartupItem {
            StartupItem(id: id, path: path, label: name, programPath: program, command: command,
                        runsAtLoad: load, keepsAlive: alive, signals: signals, canQuarantine: userLevel)
        }
        guard let plist = AppleChecks.plist(URL(fileURLWithPath: path)) else {
            return make(nil, "", false, false, [FileSignal(rule: "S03", severity: .info, title: "This startup item could not be read",
                                                           detail: "The settings file is damaged or in a format Dr Robot does not know.",
                                                           advice: FileRules.advice("S03"))])
        }
        var args: [String] = []
        if let p = plist["Program"] as? String { args = [p] }
        else if let a = plist["ProgramArguments"] as? [String] { args = a }
        let runsAtLoad = (plist["RunAtLoad"] as? Bool) == true
        let keepsAlive = plist["KeepAlive"] != nil && (plist["KeepAlive"] as? Bool) != false
        let command = displayCommand(args)
        guard let program = args.first else {
            return make(nil, command, runsAtLoad, keepsAlive, [])
        }
        let programPath = FileDisplay.expandTilde(program)
        let base = (programPath as NSString).lastPathComponent

        // What it runs: a script interpreter with a command, or a program of its own.
        var script = ""
        let rest = Array(args.dropFirst())
        if interpreters.contains(base) {
            for flag in ["-c", "-e", "--command"] {
                if let i = rest.firstIndex(of: flag), i + 1 < rest.count { script = rest[i + 1]; break }
            }
        }
        let runsAsRoot = path.hasPrefix("/Library/LaunchDaemons") || (plist["UserName"] as? String) == "root"
        let apple = programPath.hasPrefix("/System/") || programPath.hasPrefix("/usr/libexec/")
            || ["/usr/bin/", "/usr/sbin/", "/bin/", "/sbin/", "/usr/lib/"].contains { programPath.hasPrefix($0) }
        let homebrew = programPath.hasPrefix("/opt/homebrew/") || programPath.hasPrefix("/usr/local/")
        // Somewhere any program, or any other user, can replace the file.
        let writable = programPath.hasPrefix("/Users/") || programPath.hasPrefix("/tmp") || programPath.hasPrefix("/private/tmp")
            || programPath.hasPrefix("/var/folders") || !programPath.hasPrefix("/")

        var signals: [FileSignal] = []
        let exists = !script.isEmpty || fm.fileExists(atPath: programPath)

        if !exists {
            signals.append(FileSignal(rule: "S03", severity: .info, title: "This startup item points to a program that is gone",
                                      detail: "It refers to \(FileDisplay.homeTilde(programPath)), which is no longer there. It does nothing, but the app that left it behind did not clean up.",
                                      advice: FileRules.advice("S03")))
        } else if !apple || !script.isEmpty {
            var sig = AppleChecks.Signature()
            var gk: AppleChecks.Gatekeeper?
            if let target = script.isEmpty ? codePath(programPath) : nil {
                sig = await AppleChecks.publisher(target)
                gk = await AppleChecks.gatekeeper(target)
            }
            let phrases = script.isEmpty ? [] : ScriptInspector.phrases(in: script)
            let hidden = !script.isEmpty && (ScriptInspector.isObfuscated(script) || ScriptInspector.isSevere(script))

            if !script.isEmpty {
                var detail = "When it starts, it runs: " + script.replacingOccurrences(of: "\n", with: " ; ").prefix(180)
                if !phrases.isEmpty { detail += ". It " + phrases.joined(separator: ", ") + "." }
                signals.append(FileSignal(rule: "S02", severity: hidden || (runsAsRoot && writable) ? .high : .medium,
                                          title: keepsAlive ? "This keeps running a script in the background" : "This runs a script every time you log in",
                                          detail: String(detail), advice: FileRules.advice("S02")))
            } else if runsAsRoot && writable {
                signals.append(FileSignal(rule: "S01", severity: .high, title: "This runs with administrator rights from a place any program can change",
                                          detail: "The program it starts is at \(FileDisplay.homeTilde(programPath)). Anything running on this Mac could replace it and then run with administrator rights.",
                                          advice: FileRules.advice("S01")))
            }
            if homebrew {
                if !sig.signed || sig.adhoc {
                    signals.append(FileSignal(rule: "S01", severity: .medium, title: "This was installed by Homebrew and is not signed",
                                              detail: "Its program, \(base), carries no developer signature — normal for Homebrew, but Apple cannot vouch for it.",
                                              advice: FileRules.advice("S01")))
                }
            } else if !sig.signed || sig.adhoc {
                signals.append(FileSignal(rule: "S01", severity: .high, title: "This starts automatically, and Apple does not vouch for its program",
                                          detail: "The program is \(base). It carries no signature from an identified developer, so there is no one to hold responsible for it.",
                                          advice: FileRules.advice("S01")))
            } else if let gk, !gk.notarized {
                signals.append(FileSignal(rule: "S01", severity: gk.accepted ? .medium : .high,
                                          title: gk.accepted ? "This starts automatically; its program was not checked by Apple" : "This starts automatically, and Gatekeeper would reject its program",
                                          detail: "It is signed by \(sig.developer ?? "an unknown developer"), but Apple has not notarized it — not checked it for known malware.",
                                          advice: FileRules.advice("S01")))
            }
        }
        return make(FileDisplay.homeTilde(programPath), command, runsAtLoad, keepsAlive, signals)
    }

    /// For code inside an app bundle, the bundle is what gets assessed.
    static func codePath(_ path: String) -> String? {
        guard let r = path.range(of: ".app/") else { return path }
        return String(path[..<r.lowerBound]) + ".app"
    }

    /// The command as shown to the user: long words that could be passwords or keys are masked.
    /// A quoted script is one argument, so words are looked at inside arguments too.
    static func displayCommand(_ args: [String]) -> String {
        args.map { arg in
            arg.split(separator: " ", omittingEmptySubsequences: false).map { word in
                let w = FileDisplay.homeTilde(String(word))
                return w.count > 28 && !w.contains("/") && !w.hasPrefix("-") ? Redactor.mask(w) : w
            }.joined(separator: " ")
        }.joined(separator: " ").prefix(200).description
    }
}
