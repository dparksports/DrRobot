import Foundation

/// Dr Robot's two permission levels, stored as sentinel files under the data
/// dir and checked inside the engine — so neither the CLI nor the GUI can
/// change a phone that the user has not explicitly allowed it to change.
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
    reports. Nothing is uploaded — everything stays on this Mac. Reading changes nothing on \
    the phone.
    """

    public static let modifyText = """
    Fixing issues means changing the phone: trimming caches, turning off permissions, or \
    disabling and removing apps. Dr Robot asks before it does any of this, explains each \
    change in plain words, and records how to undo it. Only use it on a phone you own or \
    have been asked to fix.
    """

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
