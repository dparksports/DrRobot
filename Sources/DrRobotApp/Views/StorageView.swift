import SwiftUI
import DrRobotCore

/// Storage usage analyzer for the connected Android phone: shows top folders,
/// largest files (>10 MB), per-app storage hogs, and safe ways to free space
/// (clear app caches, save-to-Mac & remove, move to microSD card, or delete).
struct StorageView: View {
    @EnvironmentObject var model: AppModel
    @PlainState private var confirmDelete: StorageFile? = nil
    @PlainState private var confirmMoveSD: StorageFile? = nil

    var body: some View {
        Page("Storage") {
            summaryCard

            if let a = model.storageAnalysis {
                if !a.notes.isEmpty {
                    Card(title: "Notes", bookmarkAccent: Theme.amberWarning) {
                        ForEach(a.notes, id: \.self) { n in
                            Text("• " + n).font(.callout).foregroundStyle(Theme.paperInk)
                        }
                    }
                }
                if !a.topFolders.isEmpty { foldersCard(a) }
                largestFilesCard(a)
                if !a.topApps.isEmpty { appsCard(a) }
            } else {
                Card {
                    Text("Click Scan Storage to see which folders, large files, and apps are using space on your phone.")
                        .font(.callout)
                        .foregroundStyle(Theme.paperSecondaryInk)
                }
            }
        }
        .alert("Remove this file from your phone?", isPresented: Binding(
            get: { confirmDelete != nil },
            set: { if !$0 { confirmDelete = nil } })) {
            Button("Cancel", role: .cancel) { confirmDelete = nil }
            Button("Remove from Phone", role: .destructive) {
                if let f = confirmDelete {
                    Task { await model.prunePhoneFile(f, saveToMacFirst: false) }
                }
                confirmDelete = nil
            }
        } message: {
            Text(confirmDelete.map { "“\($0.name)” (\(fmtBytes($0.bytes))) will be permanently deleted from /\($0.folder)." } ?? "")
        }
        .alert("Move this file to the SD card?", isPresented: Binding(
            get: { confirmMoveSD != nil },
            set: { if !$0 { confirmMoveSD = nil } })) {
            Button("Cancel", role: .cancel) { confirmMoveSD = nil }
            Button("Move to SD Card") {
                if let f = confirmMoveSD, let sd = model.storageAnalysis?.externalSD {
                    Task { await model.movePhoneFileToSD(f, sdMountPath: sd.mountPath) }
                }
                confirmMoveSD = nil
            }
        } message: {
            Text(confirmMoveSD.map { "“\($0.name)” (\(fmtBytes($0.bytes))) will be copied to your SD card, verified, and removed from internal storage." } ?? "")
        }
    }

    var summaryCard: some View {
        Card(title: "Phone storage", bookmarkAccent: Theme.coralAccent) {
            if let a = model.storageAnalysis, a.totalBytes > 0 {
                let used = max(0, a.totalBytes - a.freeBytes)
                let frac = Double(used) / Double(a.totalBytes)
                let pct = Int((frac * 100).rounded())
                VitalMeterTile(
                    icon: "internaldrive",
                    title: "Internal storage",
                    value: "\(fmtBytes(a.freeBytes)) free",
                    detail: "\(pct)% used of \(fmtBytes(a.totalBytes))",
                    fraction: frac,
                    tint: frac > 0.88 ? Theme.coralAccent : (frac > 0.75 ? Theme.amberWarning : Theme.tealHealthy)
                )

                if let sd = a.externalSD {
                    Label("\(sd.name): \(fmtBytes(sd.freeBytes)) free of \(fmtBytes(sd.totalBytes))", systemImage: "sdcard.fill")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(Theme.tealHealthy)
                }
            }

            HStack(spacing: 12) {
                Button {
                    Task { await model.analyzePhoneStorage() }
                } label: {
                    Label("Scan Storage", systemImage: "magnifyingglass")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(model.busy || !model.ready)

                Button {
                    Task { await model.clearCachesFromStorage() }
                } label: {
                    Label("Clear App Caches", systemImage: "sparkles")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .disabled(model.busy || !model.ready || model.isManaged)
            }
        }
    }

    func foldersCard(_ a: StorageAnalysis) -> some View {
        let maxBytes = max(1, a.topFolders.first?.bytes ?? 1)
        return Card(title: "Largest folders") {
            ForEach(a.topFolders) { f in
                HStack(spacing: 12) {
                    Text(f.displayName)
                        .font(.callout.weight(.semibold))
                        .frame(width: 150, alignment: .leading)
                        .lineLimit(1)

                    Canvas { ctx, size in
                        let frac = max(0.02, Double(f.bytes) / Double(maxBytes))
                        ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4),
                                 with: .color(Theme.paperWell))
                        ctx.fill(Path(roundedRect: CGRect(x: 0, y: 0, width: size.width * frac, height: size.height), cornerRadius: 4),
                                 with: .color(Theme.tealHealthy))
                    }
                    .frame(height: 10)

                    Text(fmtBytes(f.bytes))
                        .font(.callout.weight(.semibold))
                        .monospacedDigit()
                        .frame(width: 80, alignment: .trailing)
                }
            }
        }
    }

    func largestFilesCard(_ a: StorageAnalysis) -> some View {
        Card(title: "Largest files (≥ 10 MB)", bookmarkAccent: Theme.amberWarning) {
            if a.largestFiles.isEmpty {
                Text("No files over 10 MB were found in shared storage.")
                    .font(.callout)
                    .foregroundStyle(Theme.paperSecondaryInk)
            } else {
                ForEach(a.largestFiles) { file in
                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.name)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(Theme.paperInk)
                                .lineLimit(1)
                            Text("\(file.folder) · \(fmtBytes(file.bytes))")
                                .font(.callout)
                                .foregroundStyle(Theme.paperSecondaryInk)
                                .monospacedDigit()
                        }
                        Spacer(minLength: 8)
                        if a.externalSD != nil {
                            Button("Move to SD") { confirmMoveSD = file }
                                .buttonStyle(.bordered)
                                .disabled(model.busy || !model.ready)
                        }
                        Button("Save to Mac & Remove") {
                            Task { await model.prunePhoneFile(file, saveToMacFirst: true) }
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.busy || !model.ready)

                        Button("Delete…", role: .destructive) { confirmDelete = file }
                            .buttonStyle(.bordered)
                            .disabled(model.busy || !model.ready)
                    }
                    Divider()
                }
            }
        }
    }

    func appsCard(_ a: StorageAnalysis) -> some View {
        Card(title: "Largest apps & app data") {
            ForEach(a.topApps.prefix(15)) { app in
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.checkup?.label(for: app.packageID) ?? app.packageID)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(Theme.paperInk)
                        Text("Total \(fmtBytes(app.totalBytes)) · Data \(fmtBytes(app.dataBytes)) · Cache \(fmtBytes(app.cacheBytes))")
                            .font(.callout)
                            .foregroundStyle(Theme.paperSecondaryInk)
                            .monospacedDigit()
                    }
                    Spacer()
                    Button("Open on Phone") {
                        Task { await model.openAppStorage(app.packageID) }
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.busy || !model.ready)
                }
                Divider()
            }
        }
    }
}
