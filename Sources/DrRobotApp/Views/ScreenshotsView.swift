import SwiftUI
import DrRobotCore

/// Screenshots of the phone: one deliberate button press per shot, saved to a folder
/// the user can change. There is no timer and no background capture — the point is to
/// let someone show what is on the screen, never to watch it.
struct ScreenshotsView: View {
    @EnvironmentObject var model: AppModel
    @PlainState private var selected: Shot? = nil

    var body: some View {
        Page("Screenshots") {
            Card(title: "How this works") {
                Text("Dr Robot asks the phone for a picture of what is on its screen right now, and saves it on this Mac. Nothing is installed on the phone, nothing is sent anywhere, and every shot is listed in Dr Robot's activity log.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !model.shotsAllowed {
                Card {
                    Label("Dr Robot is not allowed to take screenshots yet.", systemImage: "lock")
                        .font(.headline)
                    HStack {
                        Button("Allow screenshots…") { model.showScreenshotsConsent = true }
                        Text("Its own permission, separate from reading the phone.").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }

            captureCard
            folderCard

            if model.shots.isEmpty {
                if model.shotsAllowed {
                    Card {
                        Text("No screenshots yet.").font(.callout).foregroundStyle(.secondary)
                    }
                }
            } else {
                historyCard
            }
        }
        .sheet(item: $selected) { shot in
            ShotPreview(shot: shot).environmentObject(model)
        }
    }

    // MARK: take a shot

    var captureCard: some View {
        Card(title: "Take a screenshot") {
            HStack(spacing: 12) {
                Button {
                    Task { await model.takeScreenshot() }
                } label: {
                    Label("Take screenshot", systemImage: "camera")
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.busy || !model.shotsAllowed)
                .help("Saves a picture of the phone's screen as it is right now")

                if model.currentDevice == nil {
                    Text("No phone is connected.").font(.callout).foregroundStyle(.secondary)
                } else if !model.ready {
                    Text("Accept the USB-debugging prompt on the phone first.").font(.callout).foregroundStyle(.secondary)
                } else if let d = model.currentDevice {
                    Text("Phone: \(d.displayName)").font(.callout).foregroundStyle(.secondary)
                }
            }

            Text("Some apps — banking, video — block screenshots to protect themselves. Those come out black. That is the app, not a fault with the phone.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: where they go

    var folderCard: some View {
        Card(title: "Saved in") {
            HStack {
                Text(FileDisplay.homeTilde(model.shotFolder))
                    .font(.callout).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Choose folder…") { chooseFolder() }
                Button("Show in Finder") { model.revealShotFolderInFinder() }
            }
            Text("Only on this Mac. If you pick a folder that iCloud syncs, the screenshots sync with it.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: history

    var historyCard: some View {
        Card(title: "Saved screenshots (\(model.shots.count))") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], alignment: .leading, spacing: 12) {
                ForEach(model.shots) { shot in
                    shotTile(shot)
                }
            }
        }
    }

    func shotTile(_ shot: Shot) -> some View {
        let exists = Screenshots.fileExists(shot)
        return Button {
            if exists { selected = shot }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .underPageBackgroundColor))
                    if exists, let img = NSImage(contentsOfFile: shot.path) {
                        Image(nsImage: img)
                            .resizable().aspectRatio(contentMode: .fit)
                            .frame(maxHeight: 150)
                    } else {
                        Image(systemName: exists ? "photo" : "questionmark.square.dashed")
                            .font(.system(size: 28)).foregroundStyle(.secondary)
                            .frame(height: 100)
                    }
                }
                .frame(height: 150)
                .frame(maxWidth: .infinity)
                Text(shot.fileName)
                    .font(.caption).lineLimit(1).truncationMode(.middle)
                Text(shot.date, style: .date)
                    .font(.caption2).foregroundStyle(.secondary)
                if !exists {
                    Text("File missing").font(.caption2).foregroundStyle(.orange)
                }
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .controlBackgroundColor)))
        }
        .buttonStyle(.plain)
        .contextMenu {
            if exists {
                Button("Show in Finder") { model.revealShotInFinder(shot) }
            }
        }
        .help(exists ? "Click to view" : "The file was moved or deleted in Finder")
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Save screenshots here"
        panel.message = "Choose the folder to save phone screenshots in."
        if panel.runModal() == .OK, let u = panel.urls.first {
            model.setShotFolder(u.path)
        }
    }
}

/// A larger look at one shot: what it is, when it was taken, and where to find it.
struct ShotPreview: View {
    let shot: Shot
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let img = NSImage(contentsOfFile: shot.path) {
                Image(nsImage: img)
                    .resizable().aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 640, maxHeight: 640)
            } else {
                Text("The file is no longer there.").foregroundStyle(.secondary)
            }
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(shot.fileName).font(.headline).lineLimit(1).truncationMode(.middle)
                    Text("\(shot.date.formatted(date: .complete, time: .shortened)) · \(shot.model.isEmpty ? "Phone" : shot.model)")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(shot.displayFolder).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Button("Show in Finder") { model.revealShotInFinder(shot) }
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 700)
    }
}
