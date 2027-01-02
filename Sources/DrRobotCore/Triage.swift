import Foundation

/// The "Something's wrong" flow. A user arrives scared — the pull-down is
/// garbled, pop-ups appeared overnight, the battery is draining — and asks one
/// question: was this an attack? The checkup rules already cover the attack
/// surface; triage turns their evidence into a plain-word answer for that
/// question, adds the timeline of what changed recently ("what happened
/// before the trouble started"), and, for trouble that shows on the glass,
/// the screenshot differential: one saved picture, compared by the person
/// holding the phone, settles software against hardware better than any guess.
///
/// Like every checkup path this is read-only, and the honest limit is part of
/// the answer: adb sees user-installed apps, not the system software itself.
public enum Triage {

    /// What brought the user here, in their words. The CLI spells these as
    /// `--symptom display|popups|battery|unknown|watched|usb|acting|comms|other`.
    public enum Symptom: String, CaseIterable, Codable, Sendable, Identifiable {
        case displayBroken, popups, batteryDrain, unknownApp, feelingWatched
        case suspiciousUSB, actingOnOwn, interceptedComms, other

        public var id: String { rawValue }

        public var displayName: String {
            switch self {
            case .displayBroken: return "The screen or the pull-down looks broken"
            case .popups: return "Pop-ups and odd windows keep appearing"
            case .batteryDrain: return "The battery is draining fast"
            case .unknownApp: return "There is an app I did not install"
            case .feelingWatched: return "Someone may be watching this phone"
            case .suspiciousUSB: return "I plugged into a suspicious USB cable or charger"
            case .actingOnOwn: return "The phone is acting on its own or heating up suddenly"
            case .interceptedComms: return "Calls, texts, or 2FA codes seem intercepted"
            case .other: return "Something else is wrong"
            }
        }

        /// The one-word spelling used by `--symptom`.
        public var flag: String {
            switch self {
            case .displayBroken: return "display"
            case .popups: return "popups"
            case .batteryDrain: return "battery"
            case .unknownApp: return "unknown"
            case .feelingWatched: return "watched"
            case .suspiciousUSB: return "usb"
            case .actingOnOwn: return "acting"
            case .interceptedComms: return "comms"
            case .other: return "other"
            }
        }

        /// Whether this symptom represents an urgent security/attack scenario
        /// that warrants immediate physical containment guidance.
        public var isUrgentAttackVector: Bool {
            switch self {
            case .suspiciousUSB, .actingOnOwn, .interceptedComms, .feelingWatched:
                return true
            default:
                return false
            }
        }

        /// Plain-word summary of what Dr Robot checks when this choice is selected.
        public var whatItChecks: String {
            switch self {
            case .displayBroken:
                return "Checks boot integrity, recent app changes (last 3 days), overlays, and high-risk apps — then lets you take 1 screenshot to compare against the phone glass (software bug vs. display hardware)."
            case .popups:
                return "Checks screen-overlay permissions, ad-heavy/sideloaded apps, and what updated in the last 3 days to separate in-app ads from rogue overlay apps."
            case .batteryDrain:
                return "Checks crash buffers, recently updated apps, and high-risk background holders — and recommends a Full diagnosis for detailed battery, job, and alarm hogs."
            case .unknownApp:
                return "Builds a 3-day timeline of every app installed or updated, showing whether each came from the Play/Galaxy Store or was sideloaded."
            case .feelingWatched:
                return "Audits device administrators, accessibility services, notification listeners, screen overlays, VPNs, and high-risk sideloaded apps."
            case .suspiciousUSB:
                return "Checks for apps installed over USB/ADB (com.android.shell), sideloaded apps from the last 3 days, Play Protect, and high-risk rights — plus guides revoking USB authorizations and checking User CA certificates."
            case .actingOnOwn:
                return "Checks accessibility services, screen overlays, and high-risk apps — and guides unpairing unfamiliar Bluetooth HID devices, testing without the charger, and Safe Mode."
            case .interceptedComms:
                return "Audits SMS/notification readers and high-risk spyware apps on the phone, explains the SS7/carrier boundary, and guides checking call forwarding (*#21#), disabling 2G, and locking your SIM PIN."
            case .other:
                return "Runs the full read-only triage check across device integrity, persistence hooks, high-risk apps, and the 3-day change timeline."
            }
        }

        /// No flag given means the most common scary story: the display.
        public static func matching(_ flag: String?) -> Symptom? {
            guard let flag = flag?.trimmingCharacters(in: .whitespaces).lowercased(), !flag.isEmpty else { return .displayBroken }
            return allCases.first { $0.flag == flag }
        }
    }

    /// Calm 3-step physical containment ("Stop the Bleeding") before scanning.
    public static func emergencyFirstAid(for symptom: Symptom) -> [String] {
        switch symptom {
        case .suspiciousUSB:
            return [
                "Unplug any untrusted USB cable, charger, or kiosk immediately.",
                "Turn on Airplane Mode — it cuts Wi-Fi, Bluetooth, and wireless ADB while still letting USB work on your own Mac.",
                "Plug into your own Mac with a trusted cable and run the read-only Doctor Care scan below."
            ]
        case .interceptedComms:
            return [
                "Do not enter banking or email passwords on this phone right now.",
                "Turn on Airplane Mode if you suspect active remote access, or keep cellular on only long enough to dial *#21# to check call forwarding.",
                "Plug into your own Mac and run the read-only Doctor Care scan below to inspect SMS/notification readers."
            ]
        default:
            return [
                "Turn on Airplane Mode to immediately stop remote Wi-Fi, Bluetooth, or network activity (USB to your Mac still works).",
                "Do not factory-reset yet if you want to see what changed first.",
                "Plug into your own Mac with a trusted cable and run the read-only Doctor Care scan below."
            ]
        }
    }

    /// On-phone steps that unprivileged `adb` (uid 2000) cannot perform for the user.
    public static func manualSafetySteps(for symptom: Symptom) -> [String] {
        switch symptom {
        case .suspiciousUSB:
            return [
                "In Settings → Developer options, tap \"Revoke USB debugging authorizations\", then turn USB debugging OFF once finished.",
                "Check Settings → Security → Encryption & credentials → Trusted credentials → User, and remove any unfamiliar root certificates.",
                "Enable Auto Blocker (Samsung) or USB Protection (Android) so unknown USB data connections stay blocked while locked."
            ]
        case .actingOnOwn:
            return [
                "In Settings → Connected devices / Bluetooth, unpair any unfamiliar keyboard, mouse (HID), or unknown device.",
                "Check Settings → Accessibility → Installed apps and turn off anything you do not recognize.",
                "Restart the phone in Safe Mode if odd touches continue — if it stops in Safe Mode, a user app caused it."
            ]
        case .interceptedComms:
            return [
                "Dial *#21# on the phone keypad to check whether calls or SMS are being forwarded (dial ##002# to cancel all forwarding).",
                "In Settings → Network & internet → SIMs, turn OFF \"Allow 2G\" if your phone offers it (blocks IMSI-catcher downgrades).",
                "Call your carrier from another phone to set a SIM/port-out PIN lock, and change critical passwords from a separate, clean device."
            ]
        default:
            return [
                "When finished with Dr Robot, turn USB debugging OFF in Developer options.",
                "If you still suspect compromise, change banking and email passwords from a separate, clean device."
            ]
        }
    }

    /// One app that changed recently — the short list of suspects for
    /// "it worked yesterday".
    public struct RecentChange: Codable, Sendable, Equatable, Identifiable {
        public let packageID: String
        public let label: String
        /// `installed` or `updated`.
        public let kind: String
        public let when: Date
        /// The timestamp exactly as the phone printed it — evidence, not reformatted.
        public let whenText: String
        public let installer: String?
        public let isSideloaded: Bool
        public let risk: RiskLevel

        public var id: String { packageID + ":" + kind }
    }

    /// The answer to "was I hacked?", in plain words, with the evidence that
    /// produced it. Attached to the session before it is saved, so the report
    /// answers the question alongside the findings that back it up.
    public struct Verdict: Codable, Sendable, Equatable {
        public var symptom: Symptom
        public var headline: String
        public var evidence: [String]
        public var recentChanges: [RecentChange]
        public var caveat: String
        public var nextSteps: [String]
        public var indicatorsFound: Bool
    }

    /// What the person saw when comparing the saved picture with the glass.
    /// The comparison itself is human — deliberately: no vision model, nothing
    /// sent anywhere; the tool frames the question and records the answer.
    public enum DifferentialAnswer: String, CaseIterable, Codable, Sendable {
        case brokenInCapture, fineInCapture, blackCapture

        public var interpretation: String {
            switch self {
            case .brokenInCapture:
                return "The problem shows in the saved picture too — it is in the software. The recent-changes list is the suspect list."
            case .fineInCapture:
                return "The picture looks fine while the phone does not — the corruption is not in what the phone draws. That points to the display hardware: a repair, not an attack."
            case .blackCapture:
                return "The capture came out black — an app may be blocking screenshots. Try once more from the home screen before concluding anything."
            }
        }
    }

    /// The honest limit, the same one the malware module states: strong
    /// evidence, never proof.
    public static let caveat =
        "Dr Robot sees user-installed apps and their permissions, not the phone's system software — a firmware-level implant cannot be ruled out from here. This is strong evidence, not proof."

    /// Apps installed or updated inside the window, newest first. The stamps
    /// are device-local; against this Mac's clock a few hours of skew is
    /// nothing at a three-day window, so they are compared as-is.
    public static func recentChanges(_ c: Checkup, now: Date, window: TimeInterval = 72 * 3600) -> [RecentChange] {
        var out: [RecentChange] = []
        for p in c.userPackages where p.enabled {
            // `lastUpdateTime` is the newer fact; apps never updated print both
            // stamps identical, which reads as "installed", not "updated".
            guard let text = p.lastUpdate ?? p.firstInstall, !text.isEmpty,
                  let when = Paths.parseStamp(text) else { continue }
            let age = now.timeIntervalSince(when)
            guard age >= 0, age <= window else { continue }
            out.append(RecentChange(packageID: p.packageID,
                                     label: c.label(for: p.packageID),
                                     kind: text == p.firstInstall ? "installed" : "updated",
                                     when: when, whenText: text,
                                     installer: p.installer,
                                     isSideloaded: Indicators.isSideloaded(p),
                                     risk: c.risks.first { $0.packageID == p.packageID }?.level ?? .low))
        }
        return out.sorted { $0.when > $1.when }
    }

    /// Weighs the checkup's evidence for the question the user is actually
    /// asking. Nothing here runs on the phone; it reads what the checkup
    /// already collected.
    public static func verdict(_ c: Checkup, symptom: Symptom, now: Date = Date()) -> Verdict {
        // The findings that on their own mean "someone is in the phone": a
        // third-party admin, an accessibility service, an invisible app with
        // dangerous rights, broken boot integrity — or a high-risk app.
        let alarmRules: Set<String> = ["D01", "D02", "D07", "D08"]
        let alarms = c.findings.filter { alarmRules.contains($0.rule) && $0.severity >= .high }
        let risky = Indicators.notable(c.risks).filter { $0.level >= .high }
        let changes = recentChanges(c, now: now)
        let sideloaded = c.userPackages.filter { $0.enabled && Indicators.isSideloaded($0) }
        let shellInstalled = c.userPackages.filter { $0.enabled && $0.installer == "com.android.shell" }
        let d = c.device

        var headline: String
        var evidence: [String] = []
        let found = !alarms.isEmpty || !risky.isEmpty || (symptom == .suspiciousUSB && !shellInstalled.isEmpty)
        if found {
            headline = "Signs of compromise were found on this phone"
            for a in alarms { evidence.append("\(a.severity.label): \(a.title)") }
            for r in risky {
                evidence.append("High-risk app: \(r.packageID) — \(r.signals.first ?? "an unusual combination of rights")")
            }
            if !shellInstalled.isEmpty {
                evidence.append("Installed over USB/ADB (com.android.shell): " + shellInstalled.map { $0.packageID }.joined(separator: ", "))
            }
        } else {
            headline = "No signs of compromise in what Dr Robot can see"
            let boot = d.verifiedBootState.isEmpty ? "unknown" : d.verifiedBootState
            let loader: String
            if let locked = d.bootloaderLocked { loader = locked ? "locked" : "unlocked" } else { loader = "unknown" }
            var integrity = "Verified boot \(boot), bootloader \(loader)"
            integrity += d.suPresent ? " — but the phone is rooted, not standard" : " — standard integrity"
            evidence.append(integrity)
            if let patch = Paths.parseDay(d.securityPatch) {
                evidence.append("Security patch from \(fmtDate(patch))")
            }
            evidence.append(sideloaded.isEmpty
                ? "Nothing installed from outside the Play Store"
                : "\(sideloaded.count) app\(sideloaded.count == 1 ? "" : "s") from outside the Play Store: "
                    + sideloaded.map { $0.packageID }.joined(separator: ", "))
            evidence.append(changes.isEmpty
                ? "Nothing installed or updated in the last 3 days"
                : "\(changes.count) app\(changes.count == 1 ? "" : "s") changed in the last 3 days — listed below")
            let a11y = c.accessibilityServices.filter { !Rules.isTrustedPublisher(ParseSecurity.package(ofComponent: $0)) }
            evidence.append(a11y.isEmpty
                ? "No unexpected accessibility services"
                : "Unexpected accessibility service\(a11y.count == 1 ? "" : "s"): " + a11y.joined(separator: ", "))
            let overlays = c.overlayAllowed.filter { !Rules.isTrustedPublisher($0) }
            evidence.append(overlays.isEmpty
                ? "No unexpected apps drawing over the screen"
                : "Unexpected app\(overlays.count == 1 ? "" : "s") drawing over the screen: " + overlays.joined(separator: ", "))
            let admins = c.admins.filter { !Rules.isTrustedPublisher($0.packageID) }
            evidence.append(admins.isEmpty
                ? "No third-party device administrators"
                : "Third-party device administrator\(admins.count == 1 ? "" : "s"): " + admins.map { $0.packageID }.joined(separator: ", "))
            let listeners = c.notificationListeners.filter { !Rules.isTrustedPublisher(ParseSecurity.package(ofComponent: $0)) }
            evidence.append(listeners.isEmpty
                ? "No unexpected notification readers"
                : "Unexpected notification reader\(listeners.count == 1 ? "" : "s"): " + listeners.joined(separator: ", "))
            if c.crashes.isEmpty && c.anrCount == 0 {
                evidence.append("No app crashes on record")
            }
        }

        var next: [String] = []
        if found {
            next.append("Open Fix issues — Dr Robot has fixes ready for the findings above.")
            next.append("The Malware section lists every app holding a worrying combination of rights.")
            if symptom == .unknownApp {
                next.append("The list below shows what changed and when — an app you don't recognize usually lands there.")
            }
        } else {
            switch symptom {
            case .displayBroken:
                next.append("Make the phone show the problem, then take one screenshot — the Screenshots screen, or `DrRobot triage --with-shot`.")
                next.append("If the saved picture shows the breakage too, it is in the software — and with no compromise indicators, a compositing bug or a bad update is the likely story.")
                next.append("If the saved picture looks fine while the glass does not, the corruption is not in what the phone draws: that is failing display hardware. A repair shop fixes that — nothing here is an attack.")
            case .popups:
                next.append("Pop-ups with the checks above clean are usually ads inside one app or one website, not malware. Note which app is open when they appear.")
                next.append("If they show on the home screen too, look for a recently auto-updated ad-heavy app — the list below is where to look.")
            case .batteryDrain:
                next.append("Run a Full check — it reads battery, background jobs and alarms, and names the hogs.")
                next.append("A battery that changed overnight usually traces to one app misbehaving after an update; the list below narrows it down.")
            case .unknownApp:
                next.append("The list below shows everything installed or updated in the last 3 days, and where each came from. Anything not on it was there before.")
                next.append("If you don't recognize an app on the list, uninstall it — Android asks for confirmation, so nothing is lost by trying.")
            case .feelingWatched:
                next.append("Watching software needs rights: an accessibility service, a notification reader, a device admin or a VPN. The checks above show this phone has none from outside the system.")
                next.append("If you are still in doubt, a factory reset removes every user-space app there is — and change your passwords from another device first.")
            case .suspiciousUSB:
                next.append("No USB-installed or high-risk apps appeared in what Dr Robot can read. Follow the on-phone USB safety steps below (especially Revoke USB debugging authorizations).")
                next.append("Check the 3-day recent-changes list below for any app installed around the time the cable was plugged in.")
            case .actingOnOwn:
                next.append("No rogue accessibility, overlay, or high-risk user apps were found. Unpair unfamiliar Bluetooth devices and check if ghost touches stop with the charger unplugged (faulty chargers can cause phantom touches).")
                next.append("Run a Full check to inspect background jobs, thermal spikes, and recent crashes.")
            case .interceptedComms:
                next.append("No third-party notification readers or high-risk spyware apps were found on the phone itself. SS7/carrier interception happens on the telecom network, outside the phone.")
                next.append("Follow the carrier & 2G safety steps below (dial *#21#, disable 2G, and lock your SIM/port-out PIN with your carrier).")
            case .other:
                next.append("Run a Full check for the complete picture — Findings lists everything worth acting on.")
            }
        }
        return Verdict(symptom: symptom, headline: headline, evidence: evidence,
                       recentChanges: changes, caveat: caveat, nextSteps: next, indicatorsFound: found)
    }

    /// Writes the user's comparison of the saved picture into the audit log —
    /// the same append-only ledger as everything else Dr Robot did on a phone.
    /// Nothing is sent anywhere; the point is that the record says what was
    /// compared, and what it pointed to.
    public static func recordDifferential(serial: String, dataDir: String, sessionID: String?, answer: DifferentialAnswer) {
        var note = answer.interpretation
        if let sessionID { note += " (triage session \(sessionID))" }
        Audit(dataDir: dataDir).record(AuditEvent(serial: serial, fixID: "triage", phase: "triage",
                                                   command: nil, exitCode: nil, ok: true, verified: nil, note: note))
    }
}
