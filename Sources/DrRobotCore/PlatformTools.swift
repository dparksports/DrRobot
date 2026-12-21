import Foundation

/// Locating and installing Google's Android platform-tools (adb). Dr Robot never
/// bundles adb; it finds the user's copy, or installs Google's official zip
/// after verifying it against the checksum Google publishes.
public enum PlatformTools {

    public static let pageURL = URL(string: "https://developer.android.com/tools/releases/platform-tools")!
    public static let zipURL = URL(string: "https://dl.google.com/android/repository/platform-tools-latest-darwin.zip")!

    /// Where Google's zip unpacks to: `~/Android/platform-tools/adb`.
    public static func installDir() -> String {
        let home = ProcessInfo.processInfo.environment["HOME"] ?? NSHomeDirectory()
        return home + "/Android/platform-tools"
    }

    public static func isInstalled() -> Bool {
        FileManager.default.isExecutableFile(atPath: installDir() + "/adb")
    }

    /// The SHA-256 Google publishes for the macOS zip: the first 64-hex digest
    /// after the download link in the release page's HTML.
    public static func darwinChecksum(inHTML html: String) -> String? {
        if let link = html.range(of: "platform-tools-latest-darwin.zip"),
           let after = Rx("[0-9a-f]{64}").first(in: String(html[link.upperBound...])) {
            return after[0]
        }
        return Rx("[0-9a-f]{64}").first(in: html)?[0]
    }
}
