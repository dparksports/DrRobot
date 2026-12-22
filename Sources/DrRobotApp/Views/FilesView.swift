import SwiftUI
import DrRobotCore

/// The file check on this Mac: what to look at, what was found, and what is waiting in quarantine.
/// Every move asks — the fix modes are for phones and do not apply here.
struct FilesView: View {
    @EnvironmentObject var model: AppModel
    @PlainState private var confirm: FileTarget? = nil
    @PlainState private var showAllUnchecked = false

    var body: some View {
        Page("Files on this Mac") {
            Card(title: "How to read this") {
                Text("Dr Robot looks at the files in the folders below, and at what is set to start automatically. It is not an antivirus: it recognizes the tricks that catch people out — a program named like a photo, a document with macros, a script that downloads and runs — not specific malware by name. Nothing is uploaded.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            foldersCard

            if !model.filesAllowed {
                Card {
                    Label("Dr Robot is not allowed to look at files on this Mac yet.", systemImage: "lock")
                        .font(.headline)
                    HStack {
                        Button("Allow the file check…") { model.showFilesConsent = true }
                        Text("Its own permission, separate from the phone's.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            if let r = model.fileScan { results(r) }
            quarantineCard
        }
        .alert("Move this to quarantine?", isPresented: Binding(
            get: { confirm != nil },
            set: { if !$0 { confirm = nil } })) {
            Button("Cancel", role: .cancel) { confirm = nil }
            Button("Move to quarantine") {
                if let t = confirm { model.quarantine(t) }
                confirm = nil
            }
            .keyboardShortcut(.defaultAction)
        } message: {
            Text(confirm.map { "“\($0.name)” is moved out of the way, into Dr Robot's quarantine folder. Nothing is deleted — it can be put back from Quarantine below at any time." } ?? "")
        }
    }

    // MARK: what to look at

    var foldersCard: some View {
        Card(title: "Folders to check") {
            ForEach(FileScan.defaultFolders(), id: \.self) { path in
                Toggle(isOn: Binding(
                    get: { model.fileFolders.contains(path) },
                    set: { model.toggleFolder(path, on: $0) })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text((path as NSString).lastPathComponent)
                        Text(FileDisplay.homeTilde(path)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.checkbox)
            }
            ForEach(model.extraFolders, id: \.self) { path in
                HStack(spacing: 8) {
                    Image(systemName: "folder").foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Text(FileDisplay.homeTilde(path))
                        .lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer()
                    Button {
                        model.removeFolder(path)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .help("Stop checking this folder (nothing in it is changed)")
                    .accessibilityLabel("Remove \(path)")
                }
            }
            Divider()
            HStack(spacing: 12) {
                Button {
                    addFolder()
                } label: {
                    Label("Add folder…", systemImage: "plus")
                }
                .disabled(model.busy)
                Button {
                    Task { await model.scanFiles() }
                } label: {
                    Label("Check files", systemImage: "magnifyingglass")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(model.busy || model.foldersToCheck.isEmpty)
                .help("Reads names, sizes, types and the first part of each file. Changes nothing")
                Spacer(minLength: 0)
                if model.foldersToCheck.isEmpty {
                    Text("Choose at least one folder.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Text("macOS itself asks once for permission to read each folder. A folder it does not let Dr Robot read is listed as could not be checked.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: results

    func results(_ r: FileScanResult) -> some View {
        Group {
            Card {
                VStack(alignment: .leading, spacing: 6) {
                    if r.flagged.isEmpty && r.startupItems.isEmpty {
                        Label("Nothing suspicious was found by these checks.", systemImage: "checkmark.shield.fill")
                            .font(.title3).foregroundStyle(.green)
                        Text("That is not a guarantee — Dr Robot is not an antivirus.").font(.callout).foregroundStyle(.secondary)
                    } else {
                        Text(summaryLine(r)).font(.title3)
                    }
                    Text("Checked \(fmtDate(r.startedAt)) · \(r.scanned) files (\(FileDisplay.size(r.bytes))) · \(Int(r.durationSeconds)) s"
                         + (r.startupChecked > 0 ? " · \(r.startupChecked) startup items" : ""))
                        .font(.caption).foregroundStyle(.secondary)
                    if r.cancelled {
                        Label("Stopped early — the rest was not checked.", systemImage: "exclamationmark.triangle")
                            .font(.callout).foregroundStyle(.orange)
                    }
                    if r.skippedTrees > 0 {
                        Text("\(r.skippedTrees) folders of tool-managed libraries (such as node_modules or venv) were not entered — they hold generated code, not saved files.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if let d = r.diff, let line = diffLine(d) {
                        Text(line).font(.callout).foregroundStyle(.secondary)
                    }
                    if let p = r.reportPath {
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)])
                        } label: {
                            Label("Show report in Finder", systemImage: "doc.text")
                        }
                        .controlSize(.small)
                    }
                }
            }

            if !r.flagged.isEmpty {
                Text("Needs a look (\(r.flagged.count))").font(.title3.bold())
                    .padding(.top, 4)
                ForEach(r.flagged) { v in fileCard(v) }
            }
            if !r.startupItems.isEmpty {
                Text("Starts automatically (\(r.startupItems.count) flagged)").font(.title3.bold())
                    .padding(.top, 4)
                ForEach(r.startupItems) { item in startupCard(item) }
            }
            if !r.unchecked.isEmpty {
                Card(title: "Could not be checked (\(r.unchecked.count))") {
                    ForEach(Array((showAllUnchecked ? r.unchecked : Array(r.unchecked.prefix(6))).enumerated()), id: \.offset) { _, u in
                        Text("• " + u).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if r.unchecked.count > 6 {
                        Button(showAllUnchecked ? "Show fewer" : "Show all \(r.unchecked.count)") { showAllUnchecked.toggle() }
                            .controlSize(.small)
                    }
                }
            }
            if !r.warnings.isEmpty {
                Card(title: "Notes") {
                    ForEach(r.warnings, id: \.self) { w in
                        Text("• " + w).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    /// What changed since the last file check; nil when this scan was saved without a comparison or nothing changed.
    func diffLine(_ d: LedgerDiff) -> String? {
        let changed = !(d.new.isEmpty && d.persisting.isEmpty && d.resolved.isEmpty && d.regressed.isEmpty && d.reopened.isEmpty)
        guard changed else { return nil }
        let first = !d.new.isEmpty && d.persisting.isEmpty && d.resolved.isEmpty && d.regressed.isEmpty && d.reopened.isEmpty
        return first ? "First file check of this Mac — everything below is new." : "Since the last file check: \(d.summary)."
    }

    func summaryLine(_ r: FileScanResult) -> String {
        var parts: [String] = []
        if !r.flagged.isEmpty { parts.append("\(r.flagged.count) file\(r.flagged.count == 1 ? "" : "s") need\(r.flagged.count == 1 ? "s" : "") a look") }
        if !r.startupItems.isEmpty { parts.append("\(r.startupItems.count) startup item\(r.startupItems.count == 1 ? "" : "s") flagged") }
        if !r.unchecked.isEmpty { parts.append("\(r.unchecked.count) could not be checked") }
        return parts.joined(separator: " · ")
    }

    func fileCard(_ v: FileVerdict) -> some View {
        Card {
            HStack(alignment: .top, spacing: 10) {
                SeverityBadge(severity: v.severity)
                VStack(alignment: .leading, spacing: 3) {
                    Text(v.name).font(.headline).textSelection(.enabled)
                    Text(v.displayPath).font(.caption).foregroundStyle(.secondary)
                        .textSelection(.enabled).lineLimit(3)
                }
                Spacer()
                if v.size > 0 {
                    Text(FileDisplay.size(v.size)).font(.caption).foregroundStyle(.secondary)
                }
            }
            Text("Says it is \(v.claimed) · really \(v.actual)").font(.callout)
            if let src = v.source {
                Text(src.prefix(1).uppercased() + src.dropFirst()).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(v.signals) { s in
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.title).font(.callout.weight(.semibold))
                    Text(s.detail).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("What to do: " + v.signals[0].advice).font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: v.path)])
                }
                if v.canQuarantine {
                    Button("Move to quarantine…") { confirm = .file(v) }
                        .disabled(model.busy)
                        .help("Asks first. Nothing is deleted, and the file can be put back")
                }
            }
            if !v.canQuarantine {
                Text("Dr Robot will not move this one — it belongs to the system.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    func startupCard(_ item: StartupItem) -> some View {
        Card {
            HStack(alignment: .top, spacing: 10) {
                SeverityBadge(severity: item.severity)
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.label).font(.headline).textSelection(.enabled)
                    Text(item.displayPath).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
                Spacer()
            }
            if let p = item.programPath {
                Text("Program: \(p)").font(.caption).foregroundStyle(.secondary)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            if !item.command.isEmpty {
                Text("Runs: " + item.command).font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(item.signals) { s in
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.title).font(.callout.weight(.semibold))
                    Text(s.detail).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text("What to do: " + item.signals[0].advice).font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                }
                if item.canQuarantine {
                    Button("Move to quarantine…") { confirm = .startup(item) }
                        .disabled(model.busy)
                        .help("Asks first. Nothing is deleted, and the item can be put back")
                }
            }
            if !item.canQuarantine {
                Text("Dr Robot will not move this one — it belongs to the system. Removing it needs an administrator, and it keeps running until you log out.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    var quarantineCard: some View {
        Card(title: "Quarantine") {
            if model.fileQuarantine.isEmpty {
                Text("Nothing is in quarantine. A file you move out of the way waits here until you put it back — nothing is ever deleted.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(model.fileQuarantine.enumerated()), id: \.element.id) { i, r in
                if i > 0 { Divider() }
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "shippingbox").foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.name).font(.headline).textSelection(.enabled)
                        Text("Was at \(FileDisplay.homeTilde(r.originalPath)) · moved \(fmtDate(r.date)) · \(FileDisplay.size(r.size))")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Why: " + r.reason).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button("Put back") { model.restore(r) }
                        .disabled(model.busy)
                        .help("Moves it back to where it was. It never overwrites another file")
                }
            }
        }
    }

    func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Check this folder"
        panel.message = "Choose a folder to check. macOS asks once for permission to read it."
        guard panel.runModal() == .OK else { return }
        for u in panel.urls { model.addFolder(u) }
    }
}
