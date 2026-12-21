import Foundation

/// How much the user wants Dr Robot to decide on its own. The user chooses —
/// a visible selector in the GUI, `--mode` in the CLI, remembered — and the
/// default is Recommended.
public enum FixMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case diagnoseOnly = "diagnose"
    case careful = "careful"
    case recommended = "recommended"
    case aggressive = "aggressive"
    case custom = "custom"

    public var id: String { rawValue }
    public static let defaultMode: FixMode = .recommended

    public var title: String {
        switch self {
        case .diagnoseOnly: return "Diagnose only"
        case .careful: return "Careful"
        case .recommended: return "Recommended"
        case .aggressive: return "Aggressive"
        case .custom: return "Custom"
        }
    }

    /// One line of plain words under the selector.
    public var blurb: String {
        switch self {
        case .diagnoseOnly:
            return "Only check the phone and explain what was found. Nothing is changed."
        case .careful:
            return "Ask before every single change, even clearing caches."
        case .recommended:
            return "Run the safe cleanups after one confirmation. Anything that touches an app waits for your OK."
        case .aggressive:
            return "Apply every change that can be undone in one go, including turning off or removing preloaded apps. Changes that cannot be undone still ask first."
        case .custom:
            return "Pick exactly which changes to make from the full list."
        }
    }

    /// The floor no mode crosses: irreversible changes are never batched.
    public func confirmation(for cls: FixClass) -> ConfirmationPolicy {
        guard cls != .manual else { return .manual }
        switch self {
        case .diagnoseOnly: return .skip
        case .careful: return .each
        case .recommended: return cls == .safe ? .batch : .each
        case .aggressive: return cls == .irreversible ? .each : .batch
        case .custom: return cls == .irreversible ? .each : .batch
        }
    }
}

public enum ConfirmationPolicy: String, Sendable, Codable {
    /// Not run in this mode.
    case skip
    /// Runs as part of one group confirmation.
    case batch
    /// Runs only after its own confirmation.
    case each
    /// Nothing to run — the user does it on the phone.
    case manual
}

/// What a mode would do with a set of proposed fixes.
public struct FixPlan: Sendable {
    public var mode: FixMode
    /// Runs after one confirmation for the whole group.
    public var automatic: [Fix]
    /// Each waits for its own confirmation.
    public var needsOK: [Fix]
    /// Steps on the phone; nothing runs.
    public var manual: [Fix]
    /// Proposed but not run in this mode.
    public var skipped: [Fix]

    public init(mode: FixMode) {
        self.mode = mode
        automatic = []
        needsOK = []
        manual = []
        skipped = []
    }

    public var executable: [Fix] { automatic + needsOK }

    public var summary: String {
        var parts: [String] = []
        if !automatic.isEmpty { parts.append("\(automatic.count) run\(automatic.count == 1 ? "s" : "") automatically") }
        if !needsOK.isEmpty { parts.append("\(needsOK.count) need\(needsOK.count == 1 ? "s" : "") your OK") }
        if !manual.isEmpty { parts.append("\(manual.count) to do yourself") }
        return parts.isEmpty ? "nothing to change" : parts.joined(separator: ", ")
    }

    /// Sorts fixes into groups for the mode. In Custom mode only `selected`
    /// ids are kept; the rest are reported as skipped.
    public static func build(fixes: [Fix], mode: FixMode, selected: Set<String>? = nil,
                             debloatAction: DebloatAction) -> FixPlan {
        var p = FixPlan(mode: mode)
        for fix in fixes {
            var f = fix
            if f.rule == Debloat.ruleID {
                guard let r = Debloat.resolve(f, action: debloatAction) else { p.skipped.append(f); continue }
                f = r
            }
            if mode == .custom {
                guard let sel = selected, sel.contains(f.id) else { p.skipped.append(f); continue }
            }
            switch mode.confirmation(for: f.cls) {
            case .skip: p.skipped.append(f)
            case .batch: p.automatic.append(f)
            case .each: p.needsOK.append(f)
            case .manual: p.manual.append(f)
            }
        }
        return p
    }
}

/// The library of things Dr Robot knows how to fix. Every recipe states its
/// class, its exact commands and — where possible — its exact reverse.
public enum Recipes {
    public static let backgroundOp = "RUN_ANY_IN_BACKGROUND"
    public static let overlayOp = "SYSTEM_ALERT_WINDOW"

    public static func trimCaches() -> Fix {
        Fix(id: "trim-caches", title: "Clear app caches",
            detail: "Asks every app to shrink its cached files until about 4 GB is free. Nothing of yours is deleted — caches refill as needed.",
            cls: .safe, rule: "MAINT", commands: [["pm", "trim-caches", "4G"]], verify: .exitOnly)
    }

    /// Apps that must never be background-restricted as a "hog": the things
    /// the phone depends on or that the user deliberately keeps running.
    static let restrictProtectedPrefixes = [
        "com.android.", "com.google.android.gms", "com.google.android.apps.messaging", "com.google.android.inputmethod",
        "com.samsung.android.", "com.sec.android.", "com.whatsapp", "org.telegram", "com.tencent.mm",
        "com.facebook.orca", "com.microsoft.teams", "com.Slack", "com.slack", "com.viber", "com.skype",
        "jp.naver.line.android", "com.discord", "net.hockeyapp",
    ]

    static func canRestrict(_ packageID: String, in c: Checkup) -> Bool {
        if BloatProfile.neverTouch.contains(packageID) { return false }
        if restrictProtectedPrefixes.contains(where: { packageID.hasPrefix($0) }) { return false }
        guard let p = c.package(packageID) else { return false }
        if !p.isUserInstalled { return false }
        // Never cut off the VPN in use or an accessibility provider the user relies on.
        if c.vpnPackage == packageID { return false }
        if c.accessibilityServices.contains(where: { ParseSecurity.package(ofComponent: $0) == packageID }) { return false }
        return true
    }

    public static func restrictBackground(_ packageID: String, label: String) -> Fix {
        Fix(id: "restrict-background:" + packageID,
            title: "Stop \(label) from running in the background",
            detail: "\(label) keeps waking up while you're not using it. This stops that until you next open the app. Notifications from it may arrive late. You can undo this at any time.",
            cls: .reversible, rule: "BG", subject: packageID,
            commands: [["cmd", "appops", "set", packageID, backgroundOp, "ignore"],
                       ["am", "set-standby-bucket", packageID, "restricted"]],
            undo: [["cmd", "appops", "set", packageID, backgroundOp, "allow"],
                   ["am", "set-standby-bucket", packageID, "active"]],
            verify: .appOp(package: packageID, op: backgroundOp, mode: "ignore"))
    }

    public static func revokeOverlay(_ packageID: String, label: String) -> Fix {
        Fix(id: "revoke-overlay:" + packageID,
            title: "Stop \(label) from drawing over other apps",
            detail: "Removes the “display over other apps” permission from \(label). Some features that float a window or a bubble on top of other apps will stop working. You can undo this at any time.",
            cls: .reversible, rule: "D03", subject: packageID,
            commands: [["cmd", "appops", "set", packageID, overlayOp, "deny"]],
            undo: [["cmd", "appops", "set", packageID, overlayOp, "allow"]],
            verify: .appOp(package: packageID, op: overlayOp, mode: "deny"))
    }

    public static func enableVerifier(previous: String?) -> Fix {
        Fix(id: "enable-verifier",
            title: "Turn Google Play Protect back on",
            detail: "Restores Google's check of every app you install for harmful behavior.",
            cls: .safe, rule: "D06", commands: [["settings", "put", "global", "package_verifier_enable", "1"]],
            undo: [["settings", "put", "global", "package_verifier_enable", previous == "0" ? "0" : "1"]],
            verify: .setting(namespace: "global", key: "package_verifier_enable", equals: "1"))
    }

    public static func disableAccessibility(component: String, packageID: String, label: String,
                                            current: [String], enabled: Bool) -> Fix {
        let remaining = current.filter { $0 != component }
        var commands: [[String]] = []
        if remaining.isEmpty {
            commands.append(["settings", "delete", "secure", "enabled_accessibility_services"])
            if enabled { commands.append(["settings", "put", "secure", "accessibility_enabled", "0"]) }
        } else {
            commands.append(["settings", "put", "secure", "enabled_accessibility_services", remaining.joined(separator: ":")])
        }
        return Fix(id: "disable-accessibility:" + packageID,
                   title: "Turn off \(label)'s accessibility access",
                   detail: "Removes \(label) from the accessibility services list so it can no longer see or control the screen. You can undo this at any time.",
                   cls: .reversible, rule: "D02", subject: packageID, commands: commands,
                   undo: [["settings", "put", "secure", "enabled_accessibility_services", current.joined(separator: ":")],
                          ["settings", "put", "secure", "accessibility_enabled", enabled ? "1" : "0"]],
                   verify: .setting(namespace: "secure", key: "enabled_accessibility_services",
                                    equals: remaining.isEmpty ? "null" : remaining.joined(separator: ":")))
    }

    public static func clearCache(_ packageID: String, label: String) -> Fix {
        Fix(id: "clear-cache:" + packageID,
            title: "Clear \(label)'s cache",
            detail: "Deletes only \(label)'s cached files — not its data, logins or settings. A common fix for an app that keeps crashing.",
            cls: .safe, rule: "D20", subject: packageID,
            commands: [["pm", "clear", "--cache-only", packageID]], verify: .exitOnly)
    }

    public static func enableCritical(_ packageID: String) -> Fix {
        Fix(id: "enable-critical:" + packageID,
            title: "Turn \(packageID) back on",
            detail: "A core system app is turned off, which can break calling, the Play Store or settings. This re-enables it.",
            cls: .safe, rule: "D22", subject: packageID, commands: [["pm", "enable", packageID]],
            undo: [["pm", "disable-user", "--user", "0", packageID]],
            verify: .packageEnabled(packageID))
    }

    public static func uninstallApp(_ packageID: String, label: String, reason: String) -> Fix {
        Fix(id: "uninstall-app:" + packageID,
            title: "Uninstall \(label)",
            detail: "Removes \(label) and all of its data from the phone for good. \(reason)",
            cls: .irreversible, rule: "MALWARE", subject: packageID,
            commands: [["pm", "uninstall", packageID]], verify: .packageAbsent(packageID))
    }

    public static func clearData(_ packageID: String, label: String) -> Fix {
        Fix(id: "clear-data:" + packageID,
            title: "Erase \(label)'s data",
            detail: "Resets \(label) to a fresh install. Logins, saved games, drafts and settings inside the app are lost for good.",
            cls: .irreversible, rule: "D20", subject: packageID,
            commands: [["pm", "clear", packageID]], verify: .exitOnly)
    }

    public static func manual(id: String, title: String, detail: String, steps: [String],
                              openPackage: String?, rule: String) -> Fix {
        Fix(id: id, title: title, detail: detail, cls: .manual, rule: rule,
            subject: openPackage, steps: steps, openPackage: openPackage)
    }
}
