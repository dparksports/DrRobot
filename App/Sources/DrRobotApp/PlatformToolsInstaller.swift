import CryptoKit
import Foundation
import DrRobotCore

/// Downloads Google's official platform-tools zip, verifies it against the
/// checksum published on Google's release page, and unpacks it to
/// `~/Android/platform-tools`. Nothing is installed unless every step checks out.
enum PlatformToolsInstaller {

    struct InstallError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func install(progress: @escaping (String) -> Void) async throws {
        progress("Reading the checksum from Google…")
        let (pageData, response) = try await URLSession.shared.data(from: PlatformTools.pageURL)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let html = String(data: pageData, encoding: .utf8),
              let expected = PlatformTools.darwinChecksum(inHTML: html) else {
            throw InstallError(message: "Google's page could not be read, so there is no checksum to verify against. Nothing was installed.")
        }

        progress("Downloading from Google…")
        let (zipURL, zipResponse) = try await URLSession.shared.download(from: PlatformTools.zipURL)
        guard (zipResponse as? HTTPURLResponse)?.statusCode == 200 else {
            throw InstallError(message: "The download from Google failed. Nothing was installed.")
        }

        progress("Verifying the download…")
        let zipData = try Data(contentsOf: zipURL)
        let actual = SHA256.hash(data: zipData).map { String(format: "%02x", $0) }.joined()
        guard actual.lowercased() == expected.lowercased() else {
            try? FileManager.default.removeItem(at: zipURL)
            throw InstallError(message: "The downloaded file does not match Google's published checksum. Nothing was installed.")
        }

        progress("Installing…")
        let target = PlatformTools.installDir()
        let parent = (target as NSString).deletingLastPathComponent
        Paths.ensure(parent)
        // Replace an older copy rather than merging into it.
        try? FileManager.default.removeItem(atPath: target)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", zipURL.path, parent]
        try p.run()
        p.waitUntilExit()
        try? FileManager.default.removeItem(at: zipURL)
        guard p.terminationStatus == 0, FileManager.default.isExecutableFile(atPath: target + "/adb") else {
            throw InstallError(message: "Unpacking did not produce an adb binary. Nothing was installed.")
        }
        progress("Done.")
    }
}
