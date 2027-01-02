import Foundation

/// Dr Robot's permission levels, stored as sentinel files under the data
/// dir and checked inside the engine — so neither the CLI nor the GUI can
/// change a phone that the user has not explicitly allowed it to change,
/// take a screenshot of one, or read folders on this Mac.
public enum Consent {
    static let analysisFile = ".consent"
    static let modifyFile = ".modify_consent"

    public enum Level: String, Sendable {
        /// No acknowledgement yet — nothing runs.
        case none
        /// The user agreed to read-only analysis.
        case analysis
        /// The user additionally agreed that Dr Robot may change the phone, after confirmations.
        case modify

        public var allowsReading: Bool { self != .none }
        public var allowsModifying: Bool { self == .modify }
    }

    /// What the read-only consent screen explains. All copy that leaves the
    /// engine goes through here so the GUI and CLI say the same thing.
    public static let analysisText = """
    Dr Robot reads information from your phone over a USB connection: its model and Android \
    version, the list of installed apps, battery and memory figures, and system diagnostic \
    reports. The phone may also be connected over your Wi-Fi instead of a cable — wireless \
    debugging, paired once with the code the phone itself shows. Nothing is uploaded — \
    everything stays on this Mac. Reading changes nothing on the phone.
    """

    public static let modifyText = """
    Fixing issues means changing the phone: trimming caches, turning off permissions, or \
    disabling and removing apps. Dr Robot asks before it does any of this, explains each \
    change in plain words, and records how to undo it. Only use it on a phone you own or \
    have been asked to fix.
    """

    public static let filesText = """
    Dr Robot can also look for risky files in folders on this Mac — by default Downloads, \
    Documents and Desktop. It reads each file's name, size and type, and the first part of its \
    contents, to tell whether a file is what it claims to be and whether it could harm this Mac \
    or a phone. Nothing is uploaded. Nothing is changed: a file is moved only when you say so, \
    for that file, and it can be restored. macOS itself will ask once for permission to read \
    each folder.
    """

    public static let screenshotsText = """
    A screenshot shows everything on the phone's screen right now — messages, photos, \
    notifications, whatever is open. Taking one is its own permission, separate from reading \
    the phone. Dr Robot saves the picture only on this Mac, in the folder you chose, and never \
    uploads it. Nothing is installed or changed on the phone. Every shot is written down in \
    the audit log. Only take one of a phone you own or have been asked to fix, and only while \
    the person holding it knows.
    """

    /// Screenshots are their own permission — a picture of someone's screen is
    /// personal content, a step beyond the checkup's numbers and lists.
    static let screenshotsFile = ".screenshots_consent"

    public static func allowsScreenshots(dataDir: String) -> Bool {
        FileManager.default.fileExists(atPath: dataDir + "/" + screenshotsFile)
    }

    public static func grantScreenshots(dataDir: String) {
        Paths.ensure(dataDir)
        write(dataDir + "/" + screenshotsFile, value: "acknowledged")
    }

    public static func revokeScreenshots(dataDir: String) {
        try? FileManager.default.removeItem(atPath: dataDir + "/" + screenshotsFile)
    }

    /// Reading files on this Mac is its own permission, separate from reading a phone.
    static let filesFile = ".files_consent"

    public static func allowsReadingFiles(dataDir: String) -> Bool {
        FileManager.default.fileExists(atPath: dataDir + "/" + filesFile)
    }

    public static func grantFiles(dataDir: String) {
        Paths.ensure(dataDir)
        write(dataDir + "/" + filesFile, value: "acknowledged")
    }

    public static func revokeFiles(dataDir: String) {
        try? FileManager.default.removeItem(atPath: dataDir + "/" + filesFile)
    }

    public static func level(dataDir: String) -> Level {
        let fm = FileManager.default
        if fm.fileExists(atPath: dataDir + "/" + modifyFile) { return .modify }
        if fm.fileExists(atPath: dataDir + "/" + analysisFile) { return .analysis }
        return .none
    }

    public static func grantAnalysis(dataDir: String) {
        Paths.ensure(dataDir)
        write(dataDir + "/" + analysisFile, value: "acknowledged")
    }

    public static func grantModify(dataDir: String) {
        grantAnalysis(dataDir: dataDir)
        write(dataDir + "/" + modifyFile, value: "acknowledged")
    }

    /// Withdraws permission to change phones. Read-only consent is kept.
    public static func revokeModify(dataDir: String) {
        try? FileManager.default.removeItem(atPath: dataDir + "/" + modifyFile)
    }

    private static func write(_ path: String, value: String) {
        let fm = FileManager.default
        if fm.fileExists(atPath: path) { return }
        fm.createFile(atPath: path, contents: Data(value.utf8),
                      attributes: [.posixPermissions: 0o600])
    }
}
