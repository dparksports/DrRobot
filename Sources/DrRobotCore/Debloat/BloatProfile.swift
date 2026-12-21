import Foundation

public enum BloatCategory: String, CaseIterable, Codable, Sendable, Identifiable {
    case ads, analytics, carrier, oem, google
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .ads: return "Lockscreen ads & promo content"
        case .analytics: return "Telemetry & analytics"
        case .carrier: return "Carrier setup & services"
        case .oem: return "Samsung preloads"
        case .google: return "Preloaded Google extras"
        }
    }

    public var explanation: String {
        switch self {
        case .ads:
            return "Apps that push advertising or promotional content to your lock screen or notifications. Removing them does not affect calling, texting or data service."
        case .analytics:
            return "Apps that collect usage statistics for the manufacturer or carrier and otherwise do nothing for you."
        case .carrier:
            return "Apps your carrier uses to set up or manage service. Removing them can affect activation or plan management — only remove them if your service already works."
        case .oem:
            return "Extra Samsung apps that came on the phone. Some are handy; each entry says what you lose."
        case .google:
            return "Extra Google apps that came on the phone. Most can be reinstalled from the Play Store at any time."
        }
    }

    /// Selected for removal by default. Only the two unambiguous groups.
    public var defaultSelected: Bool { self == .ads || self == .analytics }
}

/// One known preload, authored from Dr Robot's own device census.
public struct BloatEntry: Codable, Sendable, Equatable, Hashable {
    public let packageID: String
    public let name: String
    public let detail: String
    public let category: BloatCategory
    /// Non-nil: "think first". The entry is only proposed when the user ticks it individually.
    public let caution: String?

    public init(packageID: String, name: String, detail: String, category: BloatCategory, caution: String? = nil) {
        self.packageID = packageID
        self.name = name
        self.detail = detail
        self.category = category
        self.caution = caution
    }
}

/// Categorized catalog of known preload bloat. Packages the phone has that are
/// NOT listed here stay unclassified and are never proposed for removal.
///
/// The Samsung set was authored from a census of a Galaxy S24 Ultra (SM-S928U1,
/// One UI on Android 17): only packages confirmed present on that phone are
/// listed, each with the common community experience of disabling them.
public enum BloatProfile {

    /// Hard no: packages that keep calling, texting, mobile data, the Play
    /// Store or Samsung's core services working. Never offered for removal
    /// anywhere — the CLI, the GUI and the engine all refuse.
    public static let neverTouch: Set<String> = [
        // Android & Google core
        "com.android.phone", "com.android.stk", "com.android.settings", "com.android.systemui",
        "com.android.launcher3", "com.android.launcher", "com.android.providers.telephony",
        "com.android.providers.contacts", "com.android.providers.settings", "com.android.providers.media.module",
        "com.android.packageinstaller", "com.google.android.packageinstaller", "com.android.permissioncontroller",
        "com.google.android.permissioncontroller", "com.google.android.configupdater", "com.google.android.onetimeinitializer",
        "com.google.android.ext.shared", "com.google.android.dialer", "com.google.android.contacts",
        "com.android.bluetooth", "com.android.nfc", "com.android.wifi", "com.android.se", "com.android.keychain",
        "com.android.inputmethod.latin", "com.android.webview", "com.google.android.webview",
        "com.android.vending", "com.google.android.gms", "com.google.android.gsf", "com.google.android.gsf.login",
        "com.google.android.tts", "com.google.android.location.fused", "com.google.android.ims",
        "com.android.networkstack.process", "com.android.networkstack", "com.google.android.as",
        "com.mediatek.ims", "com.mediatek.telephony",
        // Samsung core
        "com.samsung.android.lool", "com.samsung.android.sm", "com.samsung.android.sm.policy",
        "com.samsung.android.sm.providers", "com.samsung.android.samsungpositioning",
        "com.samsung.android.networkdiagnostic", "com.samsung.android.kgclient",
        "com.samsung.android.knox.containeragent", "com.samsung.android.rubin.app",
        "com.sec.android.app.launcher", "com.samsung.android.honeyboard", "com.samsung.android.app.aodservice",
        "com.samsung.android.providers.contacts", "com.samsung.android.incallui", "com.samsung.android.dialer",
        "com.samsung.android.mms", "com.samsung.android.app.contacts",
    ]

    /// Everything below, searched for every device regardless of make.
    public static let entries: [BloatEntry] = googleExtras + samsungPreloads + budgetCarrier

    /// Preloaded Google extras — the opt-in `google` category.
    static let googleExtras: [BloatEntry] = [
        BloatEntry(packageID: "com.google.android.apps.tachyon", name: "Google Meet",
                   detail: "Video calling. Reinstallable from the Play Store.", category: .google),
        BloatEntry(packageID: "com.google.android.videos", name: "Google TV",
                   detail: "Movie and TV storefront. Reinstallable from the Play Store.", category: .google),
        BloatEntry(packageID: "com.google.android.apps.youtube.music", name: "YouTube Music",
                   detail: "Music streaming. Reinstallable from the Play Store.", category: .google),
        BloatEntry(packageID: "com.google.android.apps.docs", name: "Google Drive",
                   detail: "Cloud storage. Reinstallable from the Play Store.", category: .google),
        BloatEntry(packageID: "com.google.android.gm", name: "Gmail",
                   detail: "Email. Reinstallable from the Play Store.", category: .google),
        BloatEntry(packageID: "com.google.android.apps.maps", name: "Google Maps",
                   detail: "Maps and navigation. Reinstallable from the Play Store.", category: .google),
        BloatEntry(packageID: "com.google.android.apps.photos", name: "Google Photos",
                   detail: "Gallery and photo backup.",
                   category: .google, caution: "Only remove if you don't back up your photos with it."),
        BloatEntry(packageID: "com.google.android.apps.adm", name: "Find My Device",
                   detail: "Remote locate, lock and erase.",
                   category: .google, caution: "Only remove if you never use Find My Device."),
        BloatEntry(packageID: "com.google.android.apps.messaging", name: "Messages by Google",
                   detail: "Google's SMS/RCS app.",
                   category: .google, caution: "Samsung Messages takes over only if it is your default SMS app. Skip if unsure."),
        BloatEntry(packageID: "com.google.ambient.streaming", name: "Google Ambient Streaming",
                   detail: "Powers casting to Chromecast and Nest/Google TV devices.",
                   category: .google, caution: "Skip if you cast to Google/Nest displays or speakers."),
        BloatEntry(packageID: "com.google.android.projection.gearhead", name: "Android Auto",
                   detail: "Phone projection in the car.",
                   category: .google, caution: "Skip if your car uses Android Auto."),
        BloatEntry(packageID: "com.google.android.apps.wellbeing", name: "Digital Wellbeing",
                   detail: "Screen-time stats and focus mode. Samsung features partly rely on it.",
                   category: .google, caution: "Removing it disables screen-time stats and some focus features."),
    ]

    /// Samsung One UI preloads — the opt-in `oem` category, plus two `ads`/`analytics` entries.
    static let samsungPreloads: [BloatEntry] = [
        BloatEntry(packageID: "com.samsung.android.app.spage", name: "Samsung Briefing",
                   detail: "News and promo cards on the leftmost home screen.", category: .ads),
        BloatEntry(packageID: "com.samsung.android.app.tips", name: "Samsung Tips",
                   detail: "Preinstalled tips app that also sends promotional notifications.", category: .analytics),
        BloatEntry(packageID: "com.samsung.android.aremoji", name: "AR Emoji",
                   detail: "Camera avatar stickers.", category: .oem),
        BloatEntry(packageID: "com.samsung.android.kidsinstaller", name: "Samsung Kids installer",
                   detail: "Installs the Samsung Kids mode on first use.", category: .oem),
        BloatEntry(packageID: "com.samsung.android.service.peoplestripe", name: "People edge",
                   detail: "Contacts strip in the Edge panel.", category: .oem),
        BloatEntry(packageID: "com.samsung.android.app.watchmanagerstub", name: "Galaxy Wearable installer",
                   detail: "Installs the Galaxy Wearable app when a watch or earbuds connect.", category: .oem),
        BloatEntry(packageID: "com.samsung.android.mdx", name: "Link to Windows",
                   detail: "Connects the phone to a Windows PC (Phone Link).", category: .oem),
        BloatEntry(packageID: "com.microsoft.appmanager", name: "Link to Windows (Microsoft)",
                   detail: "Microsoft half of Phone Link. Runs in the background after first setup.", category: .oem),
        BloatEntry(packageID: "com.microsoft.skydrive", name: "OneDrive",
                   detail: "Microsoft cloud storage. Reinstallable from the Play Store.", category: .oem),
        BloatEntry(packageID: "com.facebook.appmanager", name: "Facebook App Manager",
                   detail: "Keeps Facebook's other components updated, even if you never open Facebook.", category: .ads),
        BloatEntry(packageID: "com.facebook.services", name: "Facebook Services",
                   detail: "Background helper for Facebook's apps.", category: .ads),
        BloatEntry(packageID: "com.facebook.system", name: "Facebook App Installer",
                   detail: "Silent installer for Facebook's apps.", category: .ads),
        BloatEntry(packageID: "com.facebook.orca", name: "Messenger",
                   detail: "Facebook's chat app.",
                   category: .oem, caution: "Remove only if you don't use Facebook Messenger."),
        BloatEntry(packageID: "com.facebook.katana", name: "Facebook",
                   detail: "The Facebook app.",
                   category: .oem, caution: "Remove only if you don't use Facebook."),
        BloatEntry(packageID: "com.samsung.android.game.gamehome", name: "Game Launcher",
                   detail: "Game library and game-time stats.",
                   category: .oem, caution: "Skip if you use Game Launcher or Game Booster."),
        BloatEntry(packageID: "com.samsung.android.game.gametools", name: "Game Booster",
                   detail: "In-game tools and performance presets.",
                   category: .oem, caution: "Skip if you use Game Launcher or Game Booster."),
        BloatEntry(packageID: "com.samsung.android.game.gos", name: "Game Optimizing Service",
                   detail: "Tunes performance while you play.",
                   category: .oem, caution: "Needed by Game Launcher and Game Booster."),
        BloatEntry(packageID: "com.samsung.android.bixby.agent", name: "Bixby Voice",
                   detail: "Samsung's voice assistant.",
                   category: .oem, caution: "The Bixby side-button action stops working."),
        BloatEntry(packageID: "com.samsung.android.bixby.wakeup", name: "Bixby wake-up",
                   detail: "Listens for “Hi Bixby”.",
                   category: .oem, caution: "Needed by Bixby Voice."),
        BloatEntry(packageID: "com.samsung.android.visionintelligence", name: "Bixby Vision",
                   detail: "Camera tool that searches what it sees.", category: .oem),
        BloatEntry(packageID: "com.samsung.android.bixbyvision.framework", name: "Bixby Vision services",
                   detail: "Support package for Bixby Vision.", category: .oem),
        BloatEntry(packageID: "com.samsung.android.spay", name: "Samsung Wallet",
                   detail: "Payments, tickets and digital keys.",
                   category: .oem, caution: "Skip if you pay with your phone or keep cards/keys in Samsung Wallet."),
        BloatEntry(packageID: "com.samsung.android.spaymini", name: "Samsung Wallet (mini)",
                   detail: "Companion package for Samsung Wallet.",
                   category: .oem, caution: "Needed by Samsung Wallet."),
        BloatEntry(packageID: "com.samsung.android.scloud", name: "Samsung Cloud",
                   detail: "Syncs Samsung Internet, Calendar, Contacts and Gallery.",
                   category: .oem, caution: "Skip if you sync or back up with Samsung Cloud."),
        BloatEntry(packageID: "com.samsung.android.app.reminder", name: "Samsung Reminder",
                   detail: "Reminders app.",
                   category: .oem, caution: "Skip if you use Samsung Reminder."),
        BloatEntry(packageID: "com.samsung.android.app.watchmanager", name: "Galaxy Wearable",
                   detail: "Manages Galaxy watches and earbuds.",
                   category: .oem, caution: "Skip if you pair a Galaxy watch or earbuds."),
        BloatEntry(packageID: "com.sec.android.app.samsungapps", name: "Galaxy Store",
                   detail: "Samsung's app store; also delivers themes, watch faces and Samsung app updates.",
                   category: .oem, caution: "Samsung apps, watch plugins and themes stop updating."),
        BloatEntry(packageID: "com.sec.android.app.sbrowser", name: "Samsung Internet",
                   detail: "Samsung's browser. Reinstallable from Galaxy Store or Play Store.", category: .oem),
        BloatEntry(packageID: "com.samsung.android.app.sharelive", name: "Quick Share",
                   detail: "Shares files with nearby Samsung and Windows devices.",
                   category: .oem, caution: "Skip if you use Quick Share."),
        BloatEntry(packageID: "com.samsung.android.smartmirroring", name: "Smart View",
                   detail: "Screen mirroring to TVs.",
                   category: .oem, caution: "Skip if you mirror your screen to a TV."),
    ]

    /// Budget-carrier preloads (TruConnect/BLU class) — carried over from DataHog's census.
    static let budgetCarrier: [BloatEntry] = [
        BloatEntry(packageID: "com.huub.tango", name: "Tango lockscreen content (Huub)",
                   detail: "Shows news/promo cards on the lock screen. One of the two biggest memory users on carrier-bought phones.", category: .ads),
        BloatEntry(packageID: "us.sliide.tango", name: "Tango lockscreen content (Sliide)",
                   detail: "The other half of the lockscreen content/ads platform.", category: .ads),
        BloatEntry(packageID: "com.aura.oobe.sliide", name: "Sliide setup wizard",
                   detail: "Onboarding companion for the lockscreen-content platform.", category: .ads),
        BloatEntry(packageID: "com.sliide.is", name: "Sliide service",
                   detail: "Background service for the lockscreen promo platform.", category: .ads),
        BloatEntry(packageID: "com.example.motionlog", name: "Motion log (preload test app)",
                   detail: "Factory/test app logging device motion; found on budget handsets.", category: .analytics),
        BloatEntry(packageID: "com.mediatek.smartratswitch", name: "Smart RAT switch (MediaTek)",
                   detail: "Automatically switches network technology. Repeatedly resident in memory.", category: .analytics),
        BloatEntry(packageID: "com.truconnect.my", name: "TruConnect app",
                   detail: "Carrier account/plan manager plus Wi-Fi optimization service.",
                   category: .carrier, caution: "Removes in-app plan management; keep if you manage your Lifeline plan in-app."),
        BloatEntry(packageID: "com.oma.dm", name: "OMA Device Management",
                   detail: "Carrier remote-provisioning agent — the channel that can re-apply carrier settings (and bloat) after updates.",
                   category: .carrier, caution: "Some MVNOs use it to push service configuration. Restore it if calls or data stop configuring."),
        BloatEntry(packageID: "com.oma.dm.sub", name: "OMA Device Management (sub)",
                   detail: "Secondary provisioning agent instance.",
                   category: .carrier, caution: "Same caution as the primary DM agent."),
        BloatEntry(packageID: "com.oma.camas", name: "OMA CAMAS",
                   detail: "Carrier messaging provisioning helper on some MediaTek phones.",
                   category: .carrier, caution: "May affect RCS/messaging provisioning on some carriers."),
        BloatEntry(packageID: "com.android.simappdialog", name: "SIM app dialog",
                   detail: "Shows carrier SIM-offer popups on first boot.",
                   category: .carrier, caution: "Harmless to remove in practice, but part of the activation flow on some networks."),
    ]

    public static func entry(for packageID: String) -> BloatEntry? {
        entries.first { $0.packageID == packageID }
    }

    public static func isNeverTouch(_ packageID: String) -> Bool { neverTouch.contains(packageID) }

    /// Categories selected for removal: the profile defaults, or a comma list
    /// from `--only ads,oem` (CLI). Unknown names are ignored; "all" selects everything.
    public static func defaults(from only: String?) -> Set<BloatCategory> {
        guard let only, !only.isEmpty else {
            return Set(BloatCategory.allCases.filter { $0.defaultSelected })
        }
        let names = Set(only.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() })
        if names.contains("all") { return Set(BloatCategory.allCases) }
        return Set(BloatCategory.allCases.filter { names.contains($0.rawValue.lowercased()) })
    }

    /// Installed, enabled packages that match a profile entry and are not protected.
    public static func matches(in packages: [AndroidPackage]) -> [AndroidPackage] {
        packages.filter { p in
            p.installed && p.enabled && p.profile != nil && !neverTouch.contains(p.packageID)
        }
    }
}
