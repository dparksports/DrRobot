import Foundation

/// The checkup's rule set. Each rule looks at already-parsed evidence and emits
/// findings in plain words — with a fix, where Dr Robot has one. Rules never
/// run anything on the phone.
public enum Rules {

    /// Publishers whose preinstalled apps count as part of the system for
    /// security purposes (device admins, accessibility services).
    public static let trustedPrefixes = [
        "com.android.", "com.google.", "com.samsung.", "com.sec.", "com.qualcomm.", "com.qti.",
        "com.mediatek.", "com.motorola.", "com.xiaomi.", "com.miui.", "com.oneplus.", "com.oppo.",
        "com.vivo.", "com.lge.", "com.huawei.", "com.hihonor.", "com.blu.",
    ]

    public static func isTrustedPublisher(_ packageID: String) -> Bool {
        trustedPrefixes.contains { packageID.hasPrefix($0) }
    }

    /// Rights that are alarming on an app with no icon.
    public static let invisibleDanger: Set<String> = Indicators.sms.union(Indicators.callLog).union([
        Indicators.recordAudio, Indicators.contacts, Indicators.installPackages,
        "android.permission.BIND_DEVICE_ADMIN", "android.permission.BIND_ACCESSIBILITY_SERVICE",
    ])

    static let adminPoliciesThatAlarm: Set<String> = ["wipe-data", "force-lock", "expire-password", "reset-password"]

    public static func evaluate(_ c: Checkup, history: [DebloatRecord] = [], now: Date = Date()) -> [Finding] {
        var f: [Finding] = []
        let users = c.userPackages

        func setting(_ key: String) -> String? {
            guard let v = c.settings[key], v != "null", !v.isEmpty else { return nil }
            return v
        }
        func manual(_ rule: String, _ subject: String?, _ title: String, _ detail: String, _ steps: [String]) -> Fix {
            Recipes.manual(id: "manual:\(rule):\(subject ?? "phone")", title: title, detail: detail,
                           steps: steps, openPackage: subject, rule: rule)
        }
        func byMemory(_ prefix: Int = 8) -> [AndroidPackage] {
            c.packages.filter { ($0.memoryKB ?? 0) > 0 }
                .sorted { ($0.memoryKB ?? 0) > ($1.memoryKB ?? 0) }.prefix(prefix).map { $0 }
        }

        // MARK: Security

        // D01 — third-party device admins
        for a in c.admins where !isTrustedPublisher(a.packageID) {
            let label = c.label(for: a.packageID)
            let alarming = !Set(a.policies).isDisjoint(with: adminPoliciesThatAlarm)
            f.append(Finding(
                rule: "D01", severity: alarming ? .critical : .high,
                title: alarming ? "\(label) can lock or erase this phone" : "\(label) has administrator rights over this phone",
                evidence: a.policies.map { "Can: \($0)" },
                whatItMeans: "Administrator rights let an app lock the screen, reset the PIN or wipe the phone, and make it hard to uninstall. Genuine apps rarely need them — trojans use them to stay in control.",
                whatYouCanDo: "If you did not set this up on purpose, deactivate it now.",
                subject: a.packageID,
                fixes: [manual("D01", a.packageID, "Turn off administrator rights for \(label)",
                               "This is done on the phone — Android does not let a computer remove an administrator.",
                               ["Settings → Apps → Special access → Device admin apps.",
                                "Tap \(label) → Deactivate.",
                                "If you do not recognize the app, uninstall it afterwards."])]))
        }

        // D02 — accessibility services from outside the system
        for s in c.accessibilityServices {
            let pkg = ParseSecurity.package(ofComponent: s)
            if isTrustedPublisher(pkg) { continue }
            let label = c.label(for: pkg)
            f.append(Finding(
                rule: "D02", severity: .critical,
                title: "\(label) can see and control your screen",
                evidence: ["Service: \(s)", c.accessibilityEnabled ? "Accessibility is switched on" : "Accessibility is switched off"],
                whatItMeans: "An accessibility service can read everything on the screen, type and tap for you. Banks warn about this because it is how fraud apps steal passwords and confirm payments.",
                whatYouCanDo: "Keep it only if it is a tool you chose — a screen reader, a password manager. Otherwise turn it off.",
                subject: pkg,
                fixes: [
                    Recipes.disableAccessibility(component: s, packageID: pkg, label: label,
                                                 current: c.accessibilityServices, enabled: c.accessibilityEnabled),
                    manual("D02", pkg, "Turn the service off yourself",
                           "The same change, done by hand on the phone.",
                           ["Settings → Accessibility → find \(label) in Installed apps or Services.",
                            "Switch it off.",
                            "If you do not recognize the app, uninstall it."]),
                ]))
        }

        // D03 — drawing over other apps
        for pkg in c.overlayAllowed {
            guard let p = c.package(pkg), p.isUserInstalled, !isTrustedPublisher(pkg) else { continue }
            let label = p.displayName
            f.append(Finding(
                rule: "D03", severity: Indicators.isSideloaded(p) ? .high : .medium,
                title: "\(label) can draw over other apps",
                evidence: [Indicators.isSideloaded(p) ? "Installed outside the Play Store" : "Installed from the Play Store"],
                whatItMeans: "It can put its own windows on top of whatever is open. That is how fake login screens are made — and how taps get hijacked.",
                whatYouCanDo: "Take the permission away unless the app needs a floating window or bubble.",
                subject: pkg,
                fixes: [Recipes.revokeOverlay(pkg, label: label),
                        manual("D03", pkg, "Take the permission back yourself",
                               "The same change, done by hand on the phone.",
                               ["Settings → Apps → \(label) → Display over other apps.",
                                "Switch it off."])]))
        }

        // D04 — notification listeners from outside the system
        for component in c.notificationListeners {
            let pkg = ParseSecurity.package(ofComponent: component)
            guard let p = c.package(pkg), p.isUserInstalled, !isTrustedPublisher(pkg) else { continue }
            let label = p.displayName
            f.append(Finding(
                rule: "D04", severity: .high,
                title: "\(label) can read all your notifications",
                evidence: ["Service: \(component)"],
                whatItMeans: "Every notification — including one-time security codes and private messages — passes through this app.",
                whatYouCanDo: "Keep it only for a tool you chose, such as a wearable or a notification-history app.",
                subject: pkg,
                fixes: [manual("D04", pkg, "Stop \(label) from reading notifications",
                               "This is done on the phone.",
                               ["Settings → Notifications → Device & app notifications.",
                                "Switch \(label) off."])]))
        }

        // D05 — apps from outside the Play Store
        let sideloaded = users.filter { Indicators.isSideloaded($0) && $0.enabled }
        if !sideloaded.isEmpty {
            let worst = sideloaded.compactMap { p in c.risks.first { $0.packageID == p.packageID }?.level }.max() ?? .low
            f.append(Finding(
                rule: "D05", severity: worst >= .high ? .high : (worst == .medium ? .medium : .low),
                title: "\(sideloaded.count) app\(sideloaded.count == 1 ? "" : "s") installed from outside the Play Store",
                evidence: sideloaded.sorted { $0.packageID < $1.packageID }.map { p in
                    let via = p.installer.map { " via \($0)" } ?? " — installer unknown"
                    return "\(p.displayName) [\(p.packageID)]\(via)"
                },
                whatItMeans: "Apps installed from websites, other stores or by a computer are never checked by Google. That is fine for apps you chose yourself — worth a second look for the rest.",
                whatYouCanDo: "Check the Malware section for how much access each one has.",
                subject: "sideloaded"))
        }

        // D06 — app checking switched off
        if setting("global/package_verifier_enable") == "0" {
            f.append(Finding(
                rule: "D06", severity: .high,
                title: "Google Play Protect's app checking is turned off",
                evidence: ["package_verifier_enable = 0"],
                whatItMeans: "Google normally checks every app you install for harmful behavior. With this off, harmful apps can install unnoticed.",
                whatYouCanDo: "Turn app checking back on.",
                subject: "verifier",
                fixes: [Recipes.enableVerifier(previous: c.settings["global/package_verifier_enable"])]))
        }

        // D07 — invisible apps with sensitive rights
        for p in users where p.enabled && p.hasLauncher == false {
            let dangerous = Set(p.requestedPermissions).intersection(invisibleDanger)
            guard !dangerous.isEmpty, !isTrustedPublisher(p.packageID) else { continue }
            f.append(Finding(
                rule: "D07", severity: .high,
                title: "An invisible app can read texts, calls or audio",
                evidence: dangerous.sorted().map { "Asked for: \(String($0.dropFirst("android.permission.".count)))" },
                whatItMeans: "\(p.packageID) has no icon and runs hidden, yet it asked for permissions over your messages, calls or microphone. Useful apps normally show an icon.",
                whatYouCanDo: "Uninstall it unless you know exactly what it is for.",
                subject: p.packageID,
                fixes: [Recipes.uninstallApp(p.packageID, label: p.packageID,
                                             reason: "It has no icon and holds sensitive permissions."),
                        manual("D07", p.packageID, "Look at the app first",
                               "Opens the app's info screen on the phone.",
                               ["Review what App info shows: storage, permissions, battery use.",
                                "Uninstall it there if you do not recognize it."])]))
        }

        // D08 — boot integrity
        let boot = c.device.verifiedBootState.lowercased()
        if !boot.isEmpty && boot != "green" {
            f.append(Finding(
                rule: "D08", severity: boot == "red" ? .critical : .high, subject: "verified-boot",
                title: boot == "red" ? "Android could not verify this phone's software" : "This phone's software has been modified",
                evidence: ["Verified boot state: \(c.device.verifiedBootState)"],
                whatItMeans: boot == "red"
                    ? "The operating system failed Android's own integrity check. It may be corrupted or tampered with."
                    : "The bootloader is unlocked or the phone runs custom software. Nothing is necessarily wrong — but banking apps may refuse to run and Dr Robot's readings are less trustworthy.",
                whatYouCanDo: "If you did not unlock the phone yourself, have it checked by the manufacturer."))
        }
        if c.device.buildTags.contains("test-keys") {
            f.append(Finding(rule: "D08", severity: .medium, subject: "build-keys",
                             title: "This phone runs an unofficial Android build",
                             evidence: ["Build tags: \(c.device.buildTags)"],
                             whatItMeans: "Official releases are signed with release keys. Test keys mean a custom or engineering build.",
                             whatYouCanDo: "If you did not install this software yourself, reflash the official one."))
        }
        if c.device.debuggable {
            f.append(Finding(rule: "D08", severity: .high, subject: "debug-build",
                             title: "This phone is running a test build of Android",
                             evidence: ["ro.debuggable = 1"],
                             whatItMeans: "A debuggable build lets any connected computer take full control of the phone.",
                             whatYouCanDo: "Reflash the official release for this model."))
        }
        if c.device.suPresent {
            f.append(Finding(rule: "D08", severity: .medium, subject: "rooted",
                             title: "This phone is rooted",
                             evidence: ["A `su` binary answers on the phone"],
                             whatItMeans: "Rooting removes Android's safety rails. Every app can potentially take full control, and Dr Robot cannot tell malware from modifications.",
                             whatYouCanDo: "That is your choice — just know that this report is less certain on a rooted phone."))
        }

        // D09 — managed by an organization
        if let owner = c.deviceOwner {
            f.append(Finding(
                rule: "D09", severity: .info, subject: "device-owner",
                title: "This phone is managed by an organization",
                evidence: ["Device owner: \(owner)"],
                whatItMeans: "An employer or school's management software is in charge. Dr Robot will diagnose the phone but never change it.",
                whatYouCanDo: "Ask your IT department about anything this report flags.",
                fixes: []))
        }
        if let owner = c.profileOwner {
            f.append(Finding(rule: "D09", severity: .info, subject: "profile-owner",
                             title: "This phone has a work profile",
                             evidence: ["Profile owner: \(owner)"],
                             whatItMeans: "Work apps live in a separate, managed space. Dr Robot only looks at your personal space.",
                             whatYouCanDo: "Nothing — this is informational."))
        }

        // D10 / D11 — debugging left on
        if setting("global/adb_wifi_enabled") == "1" {
            f.append(Finding(
                rule: "D10", severity: .low, subject: "adb-wifi",
                title: "Wireless debugging is switched on",
                evidence: ["adb_wifi_enabled = 1"],
                whatItMeans: "Computers on your Wi‑Fi that you authorized before can issue commands to the phone without a cable.",
                whatYouCanDo: "Turn it off when you are not using it.",
                fixes: [manual("D10", nil, "Turn off wireless debugging",
                               "Done on the phone.",
                               ["Settings → Developer options → Wireless debugging → off."])]))
        }
        if setting("global/adb_enabled") == "1" {
            f.append(Finding(rule: "D11", severity: .info, subject: "adb-usb",
                             title: "USB debugging is switched on",
                             evidence: ["adb_enabled = 1"],
                             whatItMeans: "Dr Robot needs this right now to read the phone. Left on, it lets a connected computer control the phone.",
                             whatYouCanDo: "Turn it off when you are done with Dr Robot.",
                             fixes: [manual("D11", nil, "Turn off USB debugging",
                                            "Done on the phone.",
                                            ["Settings → Developer options → USB debugging → off."])]))
        }

        // MARK: Performance & battery

        // D12 — memory pressure (DataHog's R15, lifted)
        if c.memory.totalKB > 0, c.memory.availableFraction <= 0.25 || c.memory.swapUsedFraction >= 0.4 {
            var ev = [String(format: "Memory available: %@ of %@ (%.0f%%)", fmtKB(c.memory.availableKB), fmtKB(c.memory.totalKB), c.memory.availableFraction * 100)]
            if c.memory.swapTotalKB > 0 {
                ev.append(String(format: "Swap in use: %@ of %@ (%.0f%%)", fmtKB(c.memory.swapUsedKB), fmtKB(c.memory.swapTotalKB), c.memory.swapUsedFraction * 100))
            }
            // Only an app caught misbehaving by D14–D16 gets a background restriction;
            // being large alone is not a reason to cut an app off.
            f.append(Finding(
                rule: "D12", severity: .high, subject: "memory",
                title: "The phone is running low on memory",
                evidence: ev + byMemory(6).map { "\($0.displayName) — \(fmtKB($0.memoryKB ?? 0))" },
                whatItMeans: "With this little memory free, Android keeps killing and restarting apps — that is what makes a phone feel slow and hot.",
                whatYouCanDo: "Clearing caches helps a little. An app above that keeps waking the phone gets a fix of its own under background battery use; preloaded apps can go in the Debloat section.",
                fixes: [Recipes.trimCaches()]))
        }

        // D13 — known preloads (DataHog's R13, lifted; one finding per category)
        let matches = BloatProfile.matches(in: c.packages)
        let byCategory = Dictionary(grouping: matches, by: { $0.profile?.category ?? .oem })
        for (category, pkgs) in byCategory.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            let heavy = category == .ads || category == .analytics
            f.append(Finding(
                rule: "D13", severity: heavy ? .medium : .low, subject: category.rawValue,
                title: "\(category.title) (\(pkgs.count) app\(pkgs.count == 1 ? "" : "s"))",
                evidence: pkgs.sorted { ($0.memoryKB ?? 0) > ($1.memoryKB ?? 0) }.prefix(8).map { p in
                    let mem = p.memoryKB.map { " — \(fmtKB($0))" } ?? ""
                    return "\(p.displayName) [\(p.packageID)]\(mem)"
                },
                whatItMeans: category.explanation,
                whatYouCanDo: "Review them in the Debloat section. Everything there can be turned back on.",
                // Only the unambiguous groups carry fixes here; the rest wait for the Debloat section,
                // where each app is chosen individually.
                fixes: pkgs.filter { category.defaultSelected && $0.profile?.caution == nil }
                    .map { Debloat.placeholder(for: $0.packageID, entry: $0.profile!) }))
        }

        if c.full {
            // D14 — alarm load
            for a in c.alarms.prefix(8) {
                guard let pkg = a.packageID, let p = c.package(pkg), p.isUserInstalled,
                      a.pending >= 20, Recipes.canRestrict(pkg, in: c) else { continue }
                f.append(Finding(
                    rule: "D14", severity: a.pending >= 100 ? .medium : .low, subject: pkg,
                    title: "\(p.displayName) schedules a lot of background wake-ups",
                    evidence: ["\(a.pending) alarms pending (Android allows 500 per app)"],
                    whatItMeans: "Each alarm wakes the phone to let the app run while you are not using it. That costs battery.",
                    whatYouCanDo: "Let it run only when you open it.",
                    fixes: [Recipes.restrictBackground(pkg, label: p.displayName)]))
            }
            // D15 — job load
            for j in c.jobs.prefix(8) {
                guard let pkg = j.packageID, let p = c.package(pkg), p.isUserInstalled,
                      j.registered >= 8, Recipes.canRestrict(pkg, in: c) else { continue }
                f.append(Finding(
                    rule: "D15", severity: .low, subject: pkg,
                    title: "\(p.displayName) keeps a lot of background work queued",
                    evidence: ["\(j.registered) scheduled jobs"],
                    whatItMeans: "The app has many pieces of work waiting to run in the background, each waking the phone.",
                    whatYouCanDo: "Let it run only when you open it.",
                    fixes: [Recipes.restrictBackground(pkg, label: p.displayName)]))
            }
            // D16 — background power
            for u in c.powerUsers.prefix(12) {
                guard let pkg = u.packageID, let p = c.package(pkg), p.isUserInstalled,
                      u.offScreenMah >= 100, Recipes.canRestrict(pkg, in: c) else { continue }
                f.append(Finding(
                    rule: "D16", severity: .medium, subject: pkg,
                    title: "\(p.displayName) used a lot of battery in the background",
                    evidence: [String(format: "About %.0f mAh while you were not using it, since the last charge", u.offScreenMah)],
                    whatItMeans: "The app kept the processor, radio or sensors busy while it was off screen.",
                    whatYouCanDo: "Let it run only when you open it — its notifications may then arrive late.",
                    fixes: [Recipes.restrictBackground(pkg, label: p.displayName)]))
            }
        }

        // D17 — battery health and temperature
        if let b = c.battery {
            if let code = b.healthCode, code != 2, code != 1 {
                f.append(Finding(rule: "D17", severity: .medium, subject: "health",
                                 title: "The battery reports a problem: \(b.health)",
                                 evidence: ["Battery health: \(b.health)"],
                                 whatItMeans: "Android's own battery diagnostics are not reporting a healthy battery.",
                                 whatYouCanDo: "If the phone gets hot or swells, stop using it and have the battery replaced."))
            }
            if let t = b.temperatureC, t >= 40 {
                f.append(Finding(rule: "D17", severity: .info, subject: "temperature",
                                 title: String(format: "The phone is hot (%.0f°C)", t),
                                 evidence: [String(format: "Battery temperature: %.1f°C", t)],
                                 whatItMeans: "A phone this warm slows itself down to protect the battery. It is normal while charging or gaming; not normal at rest.",
                                 whatYouCanDo: "Take it out of the case and let it cool. If it stays hot while idle, check the background-battery findings."))
            }
        }

        // D18 — thermal throttling
        if let t = c.thermalStatus, !ParseHardware.thermalIsNominal(t) {
            f.append(Finding(rule: "D18", severity: .info, subject: "thermal",
                             title: "The phone is slowing itself down to stay cool",
                             evidence: ["Thermal status: \(t)"],
                             whatItMeans: "Android reports that the phone is warm enough to reduce performance.",
                             whatYouCanDo: "Let it cool down. If it happens often at rest, look at the background-battery findings."))
        }

        // D19 — storage
        if let s = c.storage, s.usedFraction >= 0.80 {
            f.append(Finding(
                rule: "D19", severity: s.usedFraction >= 0.92 ? .high : .medium, subject: "storage",
                title: String(format: "Storage is almost full (%.0f%%)", s.usedFraction * 100),
                evidence: ["\(fmtBytes(s.usedBytes)) of \(fmtBytes(s.totalBytes)) used; \(fmtBytes(s.freeBytes)) free"],
                whatItMeans: "A nearly full phone slows down, drops photos and videos, and stops updates from installing.",
                whatYouCanDo: "Clearing caches frees a little. For more, offload large videos and unused apps.",
                fixes: [Recipes.trimCaches(),
                        manual("D19", nil, "Free up more space",
                               "Done on the phone.",
                               ["Settings → Battery and device care → Storage (Samsung) or Settings → Storage.",
                                "Remove large videos and unused apps."])]))
        }

        // D20 — crashing apps
        for s in c.crashes where s.total >= 3 {
            guard let p = c.package(s.packageID), p.isUserInstalled else { continue }
            var fixes: [Fix] = []
            if c.supportsCacheClear { fixes.append(Recipes.clearCache(s.packageID, label: p.displayName)) }
            fixes.append(manual("D20", s.packageID, "Update or reinstall \(p.displayName)",
                                "A corrupted update is the usual cause of repeat crashes.",
                                ["Play Store → search for \(p.displayName) → Update.",
                                 "Still crashing? Uninstall and install it again."]))
            fixes.append(Recipes.clearData(s.packageID, label: p.displayName))
            f.append(Finding(
                rule: "D20", severity: .medium, subject: s.packageID,
                title: "\(p.displayName) keeps crashing",
                evidence: ["\(s.javaCrashes) app crash\(s.javaCrashes == 1 ? "" : "es"), \(s.nativeCrashes) low-level crash\(s.nativeCrashes == 1 ? "" : "es") in the recent log"],
                whatItMeans: "Repeat crashes usually mean a corrupted update or a bad settings file inside the app.",
                whatYouCanDo: "Updating the app fixes most of these. Clearing its cache is safe; erasing its data is the stronger option.",
                fixes: fixes))
        }

        // MARK: System

        // D21 — security patch age
        if let patch = Paths.parseDay(c.device.securityPatch) {
            let days = Int(now.timeIntervalSince(patch) / 86_400)
            if days >= 60 {
                f.append(Finding(
                    rule: "D21", severity: days >= 120 ? .high : .medium, subject: "patch",
                    title: "The security update is \(days) days old",
                    evidence: ["Security patch level: \(c.device.securityPatch)"],
                    whatItMeans: "Each monthly update closes security holes that malware uses. \(days) days is \(days >= 120 ? "well beyond" : "at the edge of") the usual window.",
                    whatYouCanDo: "Install the update — Settings → Software update → Download and install.",
                    fixes: [manual("D21", nil, "Install the system update",
                                   "Done on the phone; it takes 10–30 minutes and a restart.",
                                   ["Settings → Software update → Download and install.",
                                    "Keep the phone on the charger while it updates."])]))
            }
        }

        // D22 — a core app the user turned off
        for p in c.packages where !p.enabled && p.enabledState == 3 && BloatProfile.neverTouch.contains(p.packageID) {
            f.append(Finding(
                rule: "D22", severity: .high, subject: p.packageID,
                title: "A core system app (\(p.packageID)) is switched off",
                evidence: ["Disabled by the user"],
                whatItMeans: "Another cleaner or debloating tool probably did this. Core apps keep calling, the Play Store, messages and settings working.",
                whatYouCanDo: "Turn it back on.",
                fixes: [Recipes.enableCritical(p.packageID)]))
        }

        // D23 — removed preloads that came back (DataHog's R14, lifted)
        let present = Set(c.packages.filter { $0.installed && $0.enabled }.map { $0.packageID })
        for rec in history.reappeared(presentPackageIDs: present, serial: c.device.serial) {
            guard let entry = BloatProfile.entry(for: rec.packageID) else { continue }
            f.append(Finding(
                rule: "D23", severity: .medium, subject: rec.packageID,
                title: "\(entry.name) came back after you removed it",
                evidence: ["Removed on \(fmtDate(rec.date)); installed again now"],
                whatItMeans: "A system update re-installed an app you had removed. That is normal — Android keeps the original copy and updates restore it.",
                whatYouCanDo: "Remove it again the same way.",
                fixes: [Debloat.placeholder(for: rec.packageID, entry: entry)]))
        }

        // D24 — network state
        if let vpn = c.vpnPackage, !isTrustedPublisher(vpn) {
            f.append(Finding(rule: "D24", severity: .info, subject: "vpn",
                             title: "A VPN (\(c.label(for: vpn))) is active",
                             evidence: ["All network traffic goes through \(vpn)"],
                             whatItMeans: "Fine if you chose it. If you do not recognize the app, it can see everything the phone sends and receives.",
                             whatYouCanDo: "Check the Malware section for \(c.label(for: vpn))."))
        }
        if setting("global/airplane_mode_on") == "1" {
            f.append(Finding(rule: "D24", severity: .info, subject: "airplane-mode",
                             title: "Airplane mode is on",
                             evidence: ["airplane_mode_on = 1"],
                             whatItMeans: "Network-related checks could not see much. It does not affect the security or performance findings.",
                             whatYouCanDo: "Nothing — this is informational."))
        }

        // D25 — apps allowed to install other apps
        let installers = c.installAllowed.compactMap { c.package($0) }.filter { $0.isUserInstalled && !isTrustedPublisher($0.packageID) }
        if !installers.isEmpty {
            f.append(Finding(
                rule: "D25", severity: .low, subject: "installers",
                title: "\(installers.count) app\(installers.count == 1 ? "" : "s") can install other apps",
                evidence: installers.map { "\($0.displayName) [\($0.packageID)]" },
                whatItMeans: "Each of these can silently put more apps on the phone. Droppers use that right to install the real malware after the first app looks harmless.",
                whatYouCanDo: "Take the right away from any app you do not use to install things.",
                fixes: [manual("D25", nil, "Review “Install unknown apps”",
                               "Done on the phone.",
                               ["Settings → Apps → Special access → Install unknown apps.",
                                "Switch off every app you do not install from."])]))
        }

        // D26 — what changed recently. The install/update stamps are parsed per
        // app (ParseHardware.packageDetails); this is the "it worked yesterday"
        // suspect list — and the dropper pattern (sideloaded, then updated
        // fast) reads high.
        let recent = Triage.recentChanges(c, now: now)
        if !recent.isEmpty {
            let sideloadedRecent = recent.contains { $0.isSideloaded }
            let worstRisk = recent.map { $0.risk }.max() ?? .low
            let sev: Severity = sideloadedRecent ? .high : (worstRisk >= .medium ? .medium : .info)
            f.append(Finding(
                rule: "D26", severity: sev, subject: "recent",
                title: "\(recent.count) app\(recent.count == 1 ? "" : "s") installed or updated in the last 3 days",
                evidence: recent.map { ch in
                    let source = ch.isSideloaded ? "outside the Play Store"
                        : (ch.installer == "com.sec.android.app.samsungapps" ? "from the Galaxy Store" : "from the Play Store")
                    return "\(ch.label) [\(ch.packageID)] — \(ch.kind) \(ch.whenText), \(source)"
                },
                whatItMeans: "The short list of what changed before the trouble started. Most breakages trace to a change — and droppers install quietly, then update themselves quickly.",
                whatYouCanDo: "Open each one and check you recognize it. Uninstall anything you don't.",
                fixes: [manual("D26", nil, "Review the recent changes",
                               "Done on the phone; Dr Robot can open each app's own screen.",
                               recent.prefix(4).map { "Settings → Apps → \($0.label) — \($0.kind) \($0.whenText)." }
                                   + ["Uninstall any app on this list you do not recognize."])]))
        }

        f.sort { $0.severity == $1.severity ? $0.id < $1.id : $0.severity > $1.severity }
        return f
    }
}
