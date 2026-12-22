import Foundation

/// Does Apple vouch for this program? The heart of rule F03, for anything Gatekeeper can assess.
extension AppleChecks {
    static func trustSignal(_ severity: Severity, _ title: String, _ detail: String) -> FileSignal {
        FileSignal(rule: "F03", severity: severity, title: title, detail: detail, advice: FileRules.advice("F03"))
    }

    static func trust(_ path: String, what: String, hasFlag: Bool, vouched: inout Bool) async -> [FileSignal] {
        guard let gk = await gatekeeper(path) else { return [] }
        let sig = await publisher(path)
        if gk.notarized || sig.isApple {
            vouched = true
            return []
        }
        let developer = sig.developer ?? sig.authority ?? "an unknown developer"
        if gk.accepted {
            return [trustSignal(.medium, "Apple has not checked this \(what) for known malware",
                                "It is signed by \(developer), an identified developer, but was never submitted to Apple's notarization check.")]
        }
        var detail: String
        if !sig.signed || sig.adhoc {
            detail = "It carries no signature from an identified developer, so there is nobody to hold responsible for it, and macOS refuses to open it by default."
        } else {
            detail = "It is signed by \(developer), but Apple has not checked it for known malware — it is not notarized."
        }
        var severity: Severity = .high
        if !hasFlag {
            severity = .critical
            detail += " It also carries no download flag, so macOS would open it without its usual first-open warning — which is what unwanted software wants."
        }
        return [trustSignal(severity, "Apple does not vouch for this \(what)", detail)]
    }

    static func appSignals(_ url: URL, hasFlag: Bool, vouched: inout Bool) async -> [FileSignal] {
        var out = await trust(url.path, what: "app", hasFlag: hasFlag, vouched: &vouched)
        if let info = plist(url.appendingPathComponent("Contents/Info.plist")), (info["LSUIElement"] as? Bool) == true {
            out.append(trustSignal(.low, "This app runs in the background, without a window or a Dock icon",
                                   "Background-only apps are easy to forget once installed. Make sure you know what this one is for."))
        }
        return out
    }

    /// An installer package (.pkg): is it signed by someone macOS trusts, and does it run scripts?
    static func installerSignals(_ path: String, hasFlag: Bool, vouched: inout Bool) async -> [FileSignal] {
        var out: [FileSignal] = []
        var trusted = false
        if let s = await installerSignature(path) {
            trusted = s.status.lowercased().contains("signed by a certificate trusted")
            if !trusted {
                let by = s.signedBy.map { " It is signed by \($0), but macOS does not trust that certificate." }
                    ?? " It carries no signature at all."
                out.append(trustSignal(hasFlag ? .high : .critical, "Apple does not vouch for this installer",
                                       "The package is not signed by a certificate macOS trusts." + by))
            }
        }
        let scripts = await installerScripts(path)
        if !scripts.isEmpty {
            out.append(trustSignal(.medium, "This installer runs scripts while installing",
                                   "It runs \(scripts.joined(separator: ", ")). Installer scripts can do anything on this Mac, including things the app itself never does."))
        }
        if trusted {
            vouched = true
        } else if out.isEmpty {
            out += await trust(path, what: "installer", hasFlag: hasFlag, vouched: &vouched)
        }
        return out
    }

    /// A disk image: mount it read-only and unseen, judge the apps and installers inside, unmount.
    static func diskImageSignals(_ path: String, scratch: String, hasFlag: Bool,
                                 note: inout String?, vouched: inout Bool) async -> [FileSignal] {
        let image = (path as NSString).lastPathComponent
        guard let inside = await diskImageContents(path, mountRoot: scratch + "/" + UUID().uuidString) else {
            note = "disk image Dr Robot could not open — its inside was not checked"
            return []
        }
        guard !inside.isEmpty else {
            note = "disk image with no apps or installers inside"
            return []
        }
        var out: [FileSignal] = []
        var allVouched = false
        for item in inside.prefix(6) {
            var v = false
            if FileType.ext(of: item) == "app" {
                out += await trust(item, what: "app inside “\(image)”", hasFlag: hasFlag, vouched: &v)
            } else {
                out += await installerSignals(item, hasFlag: hasFlag, vouched: &v)
            }
            allVouched = allVouched || v
        }
        vouched = allVouched && out.isEmpty
        return out
    }
}
