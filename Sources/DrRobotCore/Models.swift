import Foundation

// MARK: - Severity

public enum Severity: Int, CaseIterable, Comparable, Sendable, Codable {
    case info = 0, low, medium, high, critical

    public static func < (a: Severity, b: Severity) -> Bool { a.rawValue < b.rawValue }

    public var label: String {
        switch self {
        case .info: return "Info"
        case .low: return "Low"
        case .medium: return "Medium"
        case .high: return "High"
        case .critical: return "Critical"
        }
    }

    /// Plain-language badge for the scorecard.
    public var badge: String {
        switch self {
        case .info: return "Worth knowing"
        case .low: return "Minor"
        case .medium: return "Should fix"
        case .high: return "Important"
        case .critical: return "Urgent"
        }
    }
}

// MARK: - Fixes

/// How much trust a fix asks of the user. The fix mode (below) turns this into
/// "runs after one confirmation", "confirm each", or "never batched".
public enum FixClass: String, Sendable, Codable, CaseIterable {
    /// Reversible and phone-wide (caches, a security switch) — affects no single app.
    case safe
    /// Reversible and recorded with its undo, but changes what one specific app can do.
    case reversible
    /// Deletes something for good (an app, or an app's data). Never batched.
    case irreversible
    /// Needs taps on the phone; Dr Robot explains and can open the right screen.
    case manual

    public var title: String {
        switch self {
        case .safe: return "Runs automatically"
        case .reversible: return "Needs your OK"
        case .irreversible: return "Cannot be undone"
        case .manual: return "Do it yourself"
        }
    }
}

/// How the executor confirms a fix really took effect.
public enum FixVerification: Sendable, Codable, Equatable, Hashable {
    case exitOnly
    case packageDisabled(String)
    case packageEnabled(String)
    case packageAbsent(String)
    case appOp(package: String, op: String, mode: String)
    case setting(namespace: String, key: String, equals: String)
}

/// One concrete action Dr Robot can take on a phone.
public struct Fix: Identifiable, Sendable, Codable, Equatable, Hashable {
    /// Stable across sessions: `trim-caches`, `restrict-background:com.example`, `debloat:com.example`.
    public var id: String
    public var title: String
    public var detail: String
    public var cls: FixClass
    /// The rule that proposed it (`D03`, or `DEBLOAT` for profile removals).
    public var rule: String
    public var subject: String?
    /// Commands to run on the device, as `adb shell` argument lists, in order.
    public var commands: [[String]]
    /// The exact reverse commands, recorded before anything runs.
    public var undo: [[String]]
    public var verify: FixVerification?
    /// Manual fixes: what to do on the phone, step by step.
    public var steps: [String]
    /// Manual fixes: open this app's info screen on the phone.
    public var openPackage: String?
    /// "Think first" text from the debloat profile, shown before confirmation.
    public var cautionNote: String?

    public init(id: String, title: String, detail: String, cls: FixClass, rule: String,
                subject: String? = nil, commands: [[String]] = [], undo: [[String]] = [],
                verify: FixVerification? = nil, steps: [String] = [], openPackage: String? = nil,
                cautionNote: String? = nil) {
        self.id = id
        self.title = title
        self.detail = detail
        self.cls = cls
        self.rule = rule
        self.subject = subject
        self.commands = commands
        self.undo = undo
        self.verify = verify
        self.steps = steps
        self.openPackage = openPackage
        self.cautionNote = cautionNote
    }
}

// MARK: - Findings

/// Something the checkup noticed, in plain words. `id` is rule + subject so the
/// issue ledger can track each app (not just each rule) across sessions.
public struct Finding: Identifiable, Sendable, Codable, Equatable {
    public let rule: String
    public let severity: Severity
    public let title: String
    public var evidence: [String]
    public var whatItMeans: String
    public var whatYouCanDo: String
    public var subject: String?
    public var fixes: [Fix]

    public init(rule: String, severity: Severity, title: String, evidence: [String] = [],
                whatItMeans: String = "", whatYouCanDo: String = "", subject: String? = nil,
                fixes: [Fix] = []) {
        self.rule = rule
        self.severity = severity
        self.title = title
        self.evidence = evidence
        self.whatItMeans = whatItMeans
        self.whatYouCanDo = whatYouCanDo
        self.subject = subject
        self.fixes = fixes
    }

    /// Convenience with `subject` right after `severity`.
    public init(rule: String, severity: Severity, subject: String?, title: String,
                evidence: [String] = [], whatItMeans: String = "", whatYouCanDo: String = "", fixes: [Fix] = []) {
        self.init(rule: rule, severity: severity, title: title, evidence: evidence, whatItMeans: whatItMeans,
                  whatYouCanDo: whatYouCanDo, subject: subject, fixes: fixes)
    }

    public var id: String { rule + (subject.map { "#" + $0 } ?? "") }
}

// MARK: - Device

public enum AndroidDeviceState: String, Sendable, Codable {
    case ready, unauthorized, offline, unknown

    public var isUsable: Bool { self == .ready }
}

public struct AndroidDevice: Identifiable, Sendable, Codable, Equatable {
    public let serial: String
    public var model: String
    public var product: String
    public var device: String
    public var state: AndroidDeviceState
    public var brand: String
    public var manufacturer: String
    public var androidVersion: String
    public var apiLevel: String
    public var securityPatch: String
    public var buildTags: String
    public var verifiedBootState: String
    public var bootloaderLocked: Bool?
    public var debuggable: Bool
    public var suPresent: Bool
    public var totalRAMKB: Int64

    public init(serial: String, model: String = "", product: String = "", device: String = "",
                state: AndroidDeviceState = .unknown, brand: String = "", manufacturer: String = "",
                androidVersion: String = "", apiLevel: String = "", securityPatch: String = "",
                buildTags: String = "", verifiedBootState: String = "", bootloaderLocked: Bool? = nil,
                debuggable: Bool = false, suPresent: Bool = false, totalRAMKB: Int64 = 0) {
        self.serial = serial
        self.model = model
        self.product = product
        self.device = device
        self.state = state
        self.brand = brand
        self.manufacturer = manufacturer
        self.androidVersion = androidVersion
        self.apiLevel = apiLevel
        self.securityPatch = securityPatch
        self.buildTags = buildTags
        self.verifiedBootState = verifiedBootState
        self.bootloaderLocked = bootloaderLocked
        self.debuggable = debuggable
        self.suPresent = suPresent
        self.totalRAMKB = totalRAMKB
    }

    public var id: String { serial }
    public var displayName: String {
        if !model.isEmpty { return model }
        if !product.isEmpty { return product }
        return "Android phone"
    }
    public var isSamsung: Bool { brand.lowercased().contains("samsung") }
}

// MARK: - Packages

public struct AndroidPackage: Identifiable, Sendable, Codable, Equatable, Hashable {
    public let packageID: String
    public var path: String?
    public var uid: Int?
    public var installer: String?
    public var system: Bool
    /// Not in `pm list packages -d`.
    public var enabled: Bool
    /// `dumpsys package`'s enabled state for user 0: 0 default, 1 enabled,
    /// 2 disabled, 3 disabled by the user, 4 disabled until used. Fetched only
    /// for user apps and for disabled core packages.
    public var enabledState: Int?
    /// Installed for the primary user (user 0).
    public var installed: Bool
    public var memoryKB: Int64?
    public var versionName: String?
    public var targetSDK: Int?
    public var requestedPermissions: [String]
    public var grantedPermissions: [String]
    public var hasLauncher: Bool?
    public var firstInstall: String?
    public var lastUpdate: String?
    public var profile: BloatEntry?

    public init(packageID: String, path: String? = nil, uid: Int? = nil, installer: String? = nil,
                system: Bool = true, enabled: Bool = true, installed: Bool = true) {
        self.packageID = packageID
        self.path = path
        self.uid = uid
        self.installer = installer
        self.system = system
        self.enabled = enabled
        self.installed = installed
        enabledState = nil
        memoryKB = nil
        targetSDK = nil
        requestedPermissions = []
        grantedPermissions = []
        hasLauncher = nil
        firstInstall = nil
        lastUpdate = nil
        profile = nil
        versionName = nil
    }

    public var id: String { packageID }
    public var displayName: String { profile?.name ?? packageID }

    /// Installed by the user (not preloaded), as opposed to a system image app.
    public var isUserInstalled: Bool { !system && installed }
}

// MARK: - Memory

public struct AndroidMemory: Sendable, Codable, Equatable {
    public var totalKB: Int64
    public var availableKB: Int64
    public var swapTotalKB: Int64
    public var swapFreeKB: Int64

    public init(totalKB: Int64 = 0, availableKB: Int64 = 0, swapTotalKB: Int64 = 0, swapFreeKB: Int64 = 0) {
        self.totalKB = totalKB
        self.availableKB = availableKB
        self.swapTotalKB = swapTotalKB
        self.swapFreeKB = swapFreeKB
    }

    public var availableFraction: Double {
        totalKB > 0 ? Double(availableKB) / Double(totalKB) : 0
    }
    public var swapUsedFraction: Double {
        swapTotalKB > 0 ? Double(swapTotalKB - swapFreeKB) / Double(swapTotalKB) : 0
    }
    public var swapUsedKB: Int64 { max(0, swapTotalKB - swapFreeKB) }
}

// MARK: - Parsed evidence

public struct DeviceAdmin: Sendable, Codable, Equatable {
    public var component: String
    public var packageID: String
    public var uid: Int?
    public var policies: [String]

    public init(component: String, packageID: String, uid: Int? = nil, policies: [String] = []) {
        self.component = component
        self.packageID = packageID
        self.uid = uid
        self.policies = policies
    }
}

public struct BatteryInfo: Sendable, Codable, Equatable {
    public var level: Int?
    /// `health` as Android reports it: 2 = good, 3 = overheat, 4 = dead, 5 = over-voltage, 7 = cold.
    public var healthCode: Int?
    public var health: String
    public var status: String
    public var temperatureC: Double?
    public var cycleCount: Int?
    public var technology: String?

    public init(level: Int? = nil, healthCode: Int? = nil, health: String = "", status: String = "",
                temperatureC: Double? = nil, cycleCount: Int? = nil, technology: String? = nil) {
        self.level = level
        self.healthCode = healthCode
        self.health = health
        self.status = status
        self.temperatureC = temperatureC
        self.cycleCount = cycleCount
        self.technology = technology
    }

    public static func healthName(_ code: Int) -> String {
        switch code {
        case 1: return "unknown"
        case 2: return "good"
        case 3: return "overheating"
        case 4: return "dead"
        case 5: return "over-voltage"
        case 6: return "unspecified failure"
        case 7: return "cold"
        default: return "code \(code)"
        }
    }
}

public struct StorageInfo: Sendable, Codable, Equatable {
    public var totalBytes: Int64
    public var usedBytes: Int64
    public var freeBytes: Int64

    public init(totalBytes: Int64, usedBytes: Int64, freeBytes: Int64) {
        self.totalBytes = totalBytes
        self.usedBytes = usedBytes
        self.freeBytes = freeBytes
    }

    public var usedFraction: Double { totalBytes > 0 ? Double(usedBytes) / Double(totalBytes) : 0 }
}

/// One line of `Estimated power use (mAh)`: `UID u0a131: 1587 fg: … bg: … fgs: …`.
public struct PowerUser: Sendable, Codable, Equatable {
    public var uidString: String
    public var packageID: String?
    public var mah: Double
    public var foregroundMah: Double?
    public var backgroundMah: Double?
    public var foregroundServiceMah: Double?

    public init(uidString: String, packageID: String?, mah: Double,
                foregroundMah: Double? = nil, backgroundMah: Double? = nil, foregroundServiceMah: Double? = nil) {
        self.uidString = uidString
        self.packageID = packageID
        self.mah = mah
        self.foregroundMah = foregroundMah
        self.backgroundMah = backgroundMah
        self.foregroundServiceMah = foregroundServiceMah
    }

    /// Power spent while the app was not on screen.
    public var offScreenMah: Double { (backgroundMah ?? 0) + (foregroundServiceMah ?? 0) }
}

public struct JobStat: Sendable, Codable, Equatable {
    public var uidString: String
    public var packageID: String?
    public var registered: Int

    public init(uidString: String, packageID: String?, registered: Int) {
        self.uidString = uidString
        self.packageID = packageID
        self.registered = registered
    }
}

public struct AlarmStat: Sendable, Codable, Equatable {
    public var uidString: String
    public var packageID: String?
    public var pending: Int

    public init(uidString: String, packageID: String?, pending: Int) {
        self.uidString = uidString
        self.packageID = packageID
        self.pending = pending
    }
}

public struct CrashStat: Sendable, Codable, Equatable {
    public var packageID: String
    public var javaCrashes: Int
    public var nativeCrashes: Int

    public init(packageID: String, javaCrashes: Int = 0, nativeCrashes: Int = 0) {
        self.packageID = packageID
        self.javaCrashes = javaCrashes
        self.nativeCrashes = nativeCrashes
    }

    public var total: Int { javaCrashes + nativeCrashes }
}

public enum RiskLevel: String, Sendable, Codable, Comparable {
    case low, medium, high, critical

    public static func < (a: RiskLevel, b: RiskLevel) -> Bool {
        ["low": 0, "medium": 1, "high": 2, "critical": 3][a.rawValue, default: 0]
            < ["low": 0, "medium": 1, "high": 2, "critical": 3][b.rawValue, default: 0]
    }
}

/// The malware module's verdict on one user-installed app.
public struct AppRisk: Identifiable, Sendable, Codable, Equatable {
    public var packageID: String
    public var score: Int
    public var level: RiskLevel
    /// Plain-language reasons, most serious first.
    public var signals: [String]

    public init(packageID: String, score: Int, level: RiskLevel, signals: [String]) {
        self.packageID = packageID
        self.score = score
        self.level = level
        self.signals = signals
    }

    public var id: String { packageID }
}

// MARK: - Checkup

/// Everything one checkup learned about a phone. Encoded as JSON per session;
/// the raw dumps it was parsed from are saved alongside as plain text.
public struct Checkup: Sendable, Codable {
    public var version: String
    public var startedAt: Date
    public var durationSeconds: Double
    public var full: Bool
    public var device: AndroidDevice
    public var packages: [AndroidPackage]
    public var memory: AndroidMemory
    public var rssByProcess: [String: Int64]
    public var admins: [DeviceAdmin]
    public var deviceOwner: String?
    public var profileOwner: String?
    public var accessibilityServices: [String]
    public var accessibilityEnabled: Bool
    public var notificationListeners: [String]
    public var overlayAllowed: [String]
    public var installAllowed: [String]
    public var backgroundRestricted: [String]
    /// `"global/package_verifier_enable" → "1"` (`"null"` when unset on the device).
    public var settings: [String: String]
    public var battery: BatteryInfo?
    public var thermalStatus: String?
    public var storage: StorageInfo?
    public var powerUsers: [PowerUser]
    public var jobs: [JobStat]
    public var alarms: [AlarmStat]
    public var crashes: [CrashStat]
    public var anrCount: Int
    public var vpnPackage: String?
    public var supportsCacheClear: Bool
    public var launcherPackages: Set<String>
    public var warnings: [String]
    public var missingSources: [String]
    public var sourceSizes: [String: Int]
    public var findings: [Finding]
    public var risks: [AppRisk]
    /// Set only when the checkup ran as "Something's wrong" — the plain-word
    /// answer to the question the user actually asked, with the evidence that
    /// produced it. Old sessions decode this as nil.
    public var triage: Triage.Verdict?

    /// Raw captures of this session — never encoded into the JSON (they are
    /// written to disk as separate files) and never sent anywhere.
    public var raw: [String: String] = [:]
    /// Where this session was saved, when it was saved.
    public var sessionDir: String?

    enum CodingKeys: String, CodingKey {
        case version, startedAt, durationSeconds, full, device, packages, memory, rssByProcess
        case admins, deviceOwner, profileOwner, accessibilityServices, accessibilityEnabled
        case notificationListeners, overlayAllowed, installAllowed, backgroundRestricted, settings
        case battery, thermalStatus, storage, powerUsers, jobs, alarms, crashes, anrCount
        case vpnPackage, supportsCacheClear, launcherPackages, warnings, missingSources
        case sourceSizes, findings, risks, triage
    }

    public init(device: AndroidDevice, full: Bool = false, startedAt: Date = Date()) {
        version = AppVersion.current
        self.startedAt = startedAt
        durationSeconds = 0
        self.full = full
        self.device = device
        packages = []
        memory = AndroidMemory()
        rssByProcess = [:]
        admins = []
        deviceOwner = nil
        profileOwner = nil
        accessibilityServices = []
        accessibilityEnabled = false
        notificationListeners = []
        overlayAllowed = []
        installAllowed = []
        backgroundRestricted = []
        settings = [:]
        battery = nil
        thermalStatus = nil
        storage = nil
        powerUsers = []
        jobs = []
        alarms = []
        crashes = []
        anrCount = 0
        vpnPackage = nil
        supportsCacheClear = false
        launcherPackages = []
        warnings = []
        missingSources = []
        sourceSizes = [:]
        findings = []
        risks = []
        triage = nil
    }

    public var userPackages: [AndroidPackage] { packages.filter { $0.isUserInstalled } }

    public func package(_ id: String) -> AndroidPackage? { packages.first { $0.packageID == id } }

    public func label(for packageID: String) -> String { package(packageID)?.displayName ?? packageID }

    /// Findings that carry an executable fix.
    public var fixable: [Finding] { findings.filter { !$0.fixes.isEmpty } }

    /// Every fix proposed by the findings, deduplicated by id, most serious finding first.
    public var allFixes: [Fix] {
        var seen = Set<String>()
        var out: [Fix] = []
        for f in findings.sorted(by: { $0.severity > $1.severity }) {
            for fix in f.fixes where !seen.contains(fix.id) {
                seen.insert(fix.id)
                out.append(fix)
            }
        }
        return out
    }
}
