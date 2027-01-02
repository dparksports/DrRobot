import Foundation

public struct StorageFolder: Identifiable, Codable, Sendable, Equatable {
    public let path: String
    public let displayName: String
    public let bytes: Int64
    public var id: String { path }
}

public struct StorageFile: Identifiable, Codable, Sendable, Equatable {
    public let path: String
    public let name: String
    public let folder: String
    public let bytes: Int64
    public var id: String { path }
}

public struct AppStorageHog: Identifiable, Codable, Sendable, Equatable {
    public let packageID: String
    public let appBytes: Int64
    public let dataBytes: Int64
    public let cacheBytes: Int64
    public var totalBytes: Int64 { appBytes + dataBytes + cacheBytes }
    public var id: String { packageID }
}

public struct ExternalSDCard: Codable, Sendable, Equatable {
    public let mountPath: String
    public let name: String
    public let freeBytes: Int64
    public let totalBytes: Int64
}

public struct StorageAnalysis: Codable, Sendable, Equatable {
    public let scannedAt: Date
    public let totalBytes: Int64
    public let freeBytes: Int64
    public let externalSD: ExternalSDCard?
    public let topFolders: [StorageFolder]
    public let largestFiles: [StorageFile]
    public let topApps: [AppStorageHog]
    public let notes: [String]
}

/// Read-only storage usage analyzer for `/sdcard` + `dumpsys diskstats`, plus
/// explicitly confirmed, audited pruning actions (clear caches, save-to-Mac & delete).
public enum StorageAnalyzer {

    public static func analyze(adb: Adb, serial: String) async -> StorageAnalysis {
        var notes: [String] = []

        // 1. Overall capacity from `df -k /data`
        let df = await adb.capture(serial, ["df", "-k", "/data"], timeout: 15)
        let storageInfo = ParseHardware.storage(df.text)
        let totalBytes = storageInfo?.totalBytes ?? 0
        let freeBytes = storageInfo?.freeBytes ?? 0

        // 2. Top folders in /sdcard (depth 1-2, non-fatal if restricted)
        let du = await adb.capture(serial, ["du", "-k", "-d", "2", "/sdcard"], timeout: 45)
        let topFolders = parseFolders(du.text)
        if !du.ok && topFolders.isEmpty {
            notes.append("Could not list /sdcard folders (\(du.note ?? "restricted")).")
        }

        // 3. Largest files >= 10 MB in /sdcard
        let findOut = await adb.capture(serial, ["sh", "-c", "find /sdcard -maxdepth 5 -type f -size +10M -exec ls -ln {} + 2>/dev/null"], timeout: 45)
        let largestFiles = parseLargeFiles(findOut.text)

        // 4. Per-app storage & cache via `dumpsys diskstats`
        let ds = await adb.capture(serial, ["dumpsys", "diskstats"], timeout: 25)
        let topApps = parseDiskstats(ds.text)
        if !ds.ok && topApps.isEmpty {
            notes.append("Per-app diskstats unavailable on this device.")
        }

        // 5. External microSD card (if inserted)
        let externalSD = await detectExternalSDCard(adb: adb, serial: serial)

        return StorageAnalysis(
            scannedAt: Date(),
            totalBytes: totalBytes,
            freeBytes: freeBytes,
            externalSD: externalSD,
            topFolders: topFolders,
            largestFiles: largestFiles,
            topApps: topApps,
            notes: notes
        )
    }

    public static func detectExternalSDCard(adb: Adb, serial: String) async -> ExternalSDCard? {
        let ls = await adb.capture(serial, ["ls", "-1", "/storage"], timeout: 10)
        guard ls.ok else { return nil }
        for raw in ls.text.components(separatedBy: .newlines) {
            let entry = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if entry.isEmpty || entry == "emulated" || entry == "self" { continue }
            let mount = "/storage/\(entry)"
            let df = await adb.capture(serial, ["df", "-k", mount], timeout: 10)
            if let info = ParseHardware.storage(df.text), info.totalBytes > 0 {
                return ExternalSDCard(mountPath: mount, name: "SD Card (\(entry))", freeBytes: info.freeBytes, totalBytes: info.totalBytes)
            }
        }
        return nil
    }

    // MARK: - Parsers

    public static func parseFolders(_ text: String) -> [StorageFolder] {
        var out: [StorageFolder] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let parts = line.split(maxSplits: 1, whereSeparator: { $0 == "\t" || $0 == " " })
            guard parts.count == 2, let kb = Int64(parts[0].trimmingCharacters(in: .whitespaces)) else { continue }
            let path = String(parts[1]).trimmingCharacters(in: .whitespaces)
            if path == "/sdcard" || path == "/sdcard/" { continue }
            let display = path.hasPrefix("/sdcard/") ? String(path.dropFirst("/sdcard/".count)) : path
            if display.isEmpty || kb <= 0 { continue }
            out.append(StorageFolder(path: path, displayName: display, bytes: kb * 1024))
        }
        // Keep depth-1 folders or top 12 distinct folders largest first
        let depth1 = out.filter { !$0.displayName.contains("/") }
        let chosen = depth1.isEmpty ? out : depth1
        return Array(chosen.sorted { $0.bytes > $1.bytes }.prefix(12))
    }

    public static func parseLargeFiles(_ text: String) -> [StorageFile] {
        var out: [StorageFile] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("-") else { continue }
            // `ls -ln` format: perms links uid gid SIZE YYYY-MM-DD HH:MM /sdcard/...
            let toks = line.split(maxSplits: 7, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard toks.count == 8, let bytes = Int64(toks[4]) else { continue }
            let path = String(toks[7])
            guard path.hasPrefix("/sdcard/") || path.hasPrefix("/storage/emulated/0/") else { continue }
            let url = URL(fileURLWithPath: path)
            let name = url.lastPathComponent
            let folder = url.deletingLastPathComponent().path
                .replacingOccurrences(of: "/sdcard/", with: "")
                .replacingOccurrences(of: "/storage/emulated/0/", with: "")
            out.append(StorageFile(path: path, name: name, folder: folder, bytes: bytes))
        }
        return Array(out.sorted { $0.bytes > $1.bytes }.prefix(40))
    }

    public static func parseDiskstats(_ text: String) -> [AppStorageHog] {
        func extractArray(_ prefix: String) -> [String] {
            for raw in text.components(separatedBy: .newlines) {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix(prefix) {
                    let rest = line.dropFirst(prefix.count)
                    guard let open = rest.firstIndex(of: "["), let close = rest.lastIndex(of: "]"), open < close else { continue }
                    let inner = rest[rest.index(after: open)..<close]
                    return inner.split(separator: ",").map {
                        $0.trimmingCharacters(in: .whitespacesAndNewlines)
                            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                    }
                }
            }
            return []
        }

        let pkgs = extractArray("Package Names:")
        let appSizes = extractArray("App Sizes:").compactMap { Int64($0) }
        let dataSizes = extractArray("App Data Sizes:").compactMap { Int64($0) }
        let cacheSizes = extractArray("Cache Sizes:").compactMap { Int64($0) }

        let n = min(pkgs.count, min(appSizes.count, min(dataSizes.count, cacheSizes.count)))
        guard n > 0 else { return [] }

        var out: [AppStorageHog] = []
        for i in 0..<n {
            let pkg = pkgs[i]
            guard !pkg.isEmpty else { continue }
            out.append(AppStorageHog(packageID: pkg, appBytes: appSizes[i], dataBytes: dataSizes[i], cacheBytes: cacheSizes[i]))
        }
        return Array(out.sorted { $0.totalBytes > $1.totalBytes }.prefix(25))
    }

    // MARK: - Safe Pruning Actions (Audited)

    public static func clearAppCaches(adb: Adb, serial: String, dataDir: String) async -> (ok: Bool, note: String) {
        let audit = Audit(dataDir: dataDir)
        guard let r = await adb.shell(serial, ["pm", "trim-caches", "999999999999"], timeout: 30) else {
            return (false, "Could not reach the phone over USB.")
        }
        let note = r.ok ? "Cleared temporary app caches on the phone." : "Could not clear app caches."
        audit.record(AuditEvent(serial: serial, fixID: "trim-caches", phase: "storage",
                                command: ["pm", "trim-caches", "999999999999"], exitCode: r.code, ok: r.ok, verified: nil, note: note))
        return (r.ok, note)
    }

    /// Deletes a user-selected file strictly inside `/sdcard/` or `/storage/emulated/0/`.
    /// Optionally copies the file to `backupFolder` on this Mac first and verifies it landed before deleting.
    public static func pruneFile(adb: Adb, serial: String, remotePath: String,
                                 saveToMacFolder: String?, dataDir: String) async -> (ok: Bool, note: String) {
        let audit = Audit(dataDir: dataDir)
        guard (remotePath.hasPrefix("/sdcard/") || remotePath.hasPrefix("/storage/emulated/0/")),
              !remotePath.contains("..") else {
            return (false, "Refused: only user files inside shared storage (/sdcard/) can be pruned.")
        }

        if let folder = saveToMacFolder {
            let fm = FileManager.default
            try? fm.createDirectory(atPath: folder, withIntermediateDirectories: true)
            let name = URL(fileURLWithPath: remotePath).lastPathComponent
            var dest = (folder as NSString).appendingPathComponent(name)
            if fm.fileExists(atPath: dest) {
                dest = (folder as NSString).appendingPathComponent("\(Int(Date().timeIntervalSince1970))-\(name)")
            }
            let pullRes = try? await adb.transport.run(["-s", serial, "pull", remotePath, dest], timeout: 120)
            let attrs = try? fm.attributesOfItem(atPath: dest)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            guard pullRes?.ok == true, fm.fileExists(atPath: dest), size > 0 else {
                let msg = "Could not copy “\(name)” to this Mac — nothing was deleted from the phone."
                audit.record(AuditEvent(serial: serial, fixID: "storage-prune", phase: "storage",
                                        command: ["pull", remotePath, dest], exitCode: pullRes?.code, ok: false, verified: nil, note: msg))
                return (false, msg)
            }
        }

        guard let rm = await adb.shell(serial, ["rm", "-f", remotePath], timeout: 20), rm.ok else {
            let msg = "Could not remove “\(URL(fileURLWithPath: remotePath).lastPathComponent)” from the phone."
            audit.record(AuditEvent(serial: serial, fixID: "storage-prune", phase: "storage",
                                    command: ["rm", "-f", remotePath], exitCode: nil, ok: false, verified: nil, note: msg))
            return (false, msg)
        }

        let name = URL(fileURLWithPath: remotePath).lastPathComponent
        let msg = saveToMacFolder != nil
            ? "Saved “\(name)” to your Mac and removed it from the phone."
            : "Removed “\(name)” from the phone."
        audit.record(AuditEvent(serial: serial, fixID: "storage-prune", phase: "storage",
                                command: ["rm", "-f", remotePath], exitCode: rm.code, ok: true, verified: true, note: msg))
        return (true, msg)
    }

    /// Moves a file from internal `/sdcard/` to `<sdMountPath>/DrRobotMoved/`,
    /// verifies the copied file exists & is non-empty, then deletes the internal copy.
    public static func moveFileToSDCard(adb: Adb, serial: String, remotePath: String,
                                        sdMountPath: String, dataDir: String) async -> (ok: Bool, note: String) {
        let audit = Audit(dataDir: dataDir)
        guard (remotePath.hasPrefix("/sdcard/") || remotePath.hasPrefix("/storage/emulated/0/")),
              !remotePath.contains(".."),
              sdMountPath.hasPrefix("/storage/"), !sdMountPath.contains("..") else {
            return (false, "Refused: invalid storage path.")
        }

        let name = URL(fileURLWithPath: remotePath).lastPathComponent
        let destDir = "\(sdMountPath)/DrRobotMoved"
        let destPath = "\(destDir)/\(name)"

        let mkdirRes = await adb.shell(serial, ["mkdir", "-p", destDir], timeout: 10)
        guard mkdirRes?.ok == true else {
            return (false, "SD card is read-only or unavailable.")
        }

        guard let cp = await adb.shell(serial, ["cp", remotePath, destPath], timeout: 180), cp.ok else {
            let msg = "Could not copy “\(name)” to the SD card — original file was kept."
            audit.record(AuditEvent(serial: serial, fixID: "storage-move-sd", phase: "storage",
                                    command: ["cp", remotePath, destPath], exitCode: nil, ok: false, verified: nil, note: msg))
            return (false, msg)
        }

        guard let check = await adb.shell(serial, ["test", "-s", destPath], timeout: 10), check.ok else {
            return (false, "Could not verify “\(name)” on the SD card — original file was kept.")
        }

        guard let rm = await adb.shell(serial, ["rm", "-f", remotePath], timeout: 20), rm.ok else {
            return (false, "Copied “\(name)” to SD card, but could not remove the original copy.")
        }

        let msg = "Moved “\(name)” to SD card (\(destDir))."
        audit.record(AuditEvent(serial: serial, fixID: "storage-move-sd", phase: "storage",
                                command: ["mv", remotePath, destPath], exitCode: rm.code, ok: true, verified: true, note: msg))
        return (true, msg)
    }

    public static func openAppStorageOnPhone(adb: Adb, serial: String, packageID: String) async -> Bool {
        guard let r = await adb.shell(serial, ["am", "start", "-a", "android.settings.APPLICATION_DETAILS_SETTINGS",
                                               "-d", "package:\(packageID)"], timeout: 10) else {
            return false
        }
        return r.ok
    }
}
