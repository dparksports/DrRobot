import SwiftUI
import DrRobotCore

/// The fix screen. The mode selector at the top decides how the rest is
/// grouped: what runs after one confirmation, what waits for its own OK, and
/// what the user does on the phone.
struct FixView: View {
    @EnvironmentObject var model: AppModel
    @PlainState private var confirmGroup: [Fix]? = nil
    @PlainState private var confirmFix: Fix? = nil

    var body: some View {
        Page("Fix issues") {
            if let c = model.checkup {
                if model.isManaged {
                    Card {
                        Label("This phone is managed by an organization, so Dr Robot will diagnose it but never change it.",
                              systemImage: "building.2")
                            .foregroundStyle(.secondary)
                    }
                }
                modeCard
                if !model.outcomes.isEmpty { resultsCard }
                if let plan = model.plan {
                    let manual = manualFixes(plan)
                    if plan.executable.isEmpty && manual.isEmpty {
                        Card {
                            Text(emptyMessage(model.mode, c.findings.isEmpty))
                                .foregroundStyle(.secondary)
                        }
                    }
                    if model.mode == .custom { customList }
                    groupCard("Runs automatically", plan.automatic, runAll: true,
                              intro: "One confirmation covers all of these.")
                    groupCard("Needs your OK", plan.needsOK, runAll: false,
                              intro: "Each of these changes what one app can do, so they wait for your OK one at a time. After running, each has an Undo button.")
                    manualCard(manual)
                    if !plan.skipped.isEmpty && model.mode != .custom { skippedCard(plan.skipped) }
                }
            } else {
                Card {
                    Text("Check the phone first — Dr Robot proposes fixes from what it finds.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .alert("Run these \(confirmGroup?.count ?? 0) changes?",
               isPresented: Binding(get: { confirmGroup != nil }, set: { if !$0 { confirmGroup = nil } })) {
            Button("Cancel", role: .cancel) { confirmGroup = nil }
            Button("Run", role: .destructive) {
                if let g = confirmGroup { Task { await model.apply(g) } }
                confirmGroup = nil
            }
        } message: {
            Text(groupSummary(confirmGroup ?? []))
        }
        .alert(confirmFix?.cls == .irreversible ? "This cannot be undone" : "Run this change?",
               isPresented: Binding(get: { confirmFix != nil }, set: { if !$0 { confirmFix = nil } })) {
            Button("Cancel", role: .cancel) { confirmFix = nil }
            Button(confirmFix?.cls == .irreversible ? "Uninstall" : "Run", role: .destructive) {
                if let f = confirmFix { Task { await model.apply([f]) } }
                confirmFix = nil
            }
        } message: {
            Text(oneSummary(confirmFix))
        }
    }

    var modeCard: some View {
        Card(title: "How much should Dr Robot decide?") {
            Picker("Fix mode", selection: Binding(get: { model.mode }, set: { model.setMode($0) })) {
                ForEach(FixMode.allCases) { m in Text(m.title).tag(m) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Text(model.mode.blurb)
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Text(model.plan?.summary ?? "").font(.callout).fontWeight(.medium)
                if !model.canModify && model.mode != .diagnoseOnly {
                    Label("Changing the phone needs your permission first.", systemImage: "lock")
                        .font(.callout).foregroundStyle(.secondary)
                    Button("Allow changes") { model.showModifyConsent = true }
                }
            }
        }
    }

    func groupCard(_ title: String, _ fixes: [Fix], runAll: Bool, intro: String) -> some View {
        Group {
            if !fixes.isEmpty {
                Card(title: "\(title) (\(fixes.count))") {
                    Text(intro).font(.callout).foregroundStyle(.secondary)
                    ForEach(fixes) { FixActionRow(fix: $0) { confirmFix = $0 } }
                    if runAll {
                        Button("Run all \(fixes.count)") { confirmGroup = fixes }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .padding(.top, 4)
                            .disabled(model.busy || !model.ready || model.isManaged)
                    }
                }
            }
        }
    }

    /// What only the user can do on the phone. In Custom mode these are not
    /// tickable, so the plan files them under `skipped` — they are shown either way.
    func manualFixes(_ plan: FixPlan) -> [Fix] {
        var seen = Set<String>()
        return (plan.manual + plan.skipped).filter { $0.cls == .manual && seen.insert($0.id).inserted }
    }

    func emptyMessage(_ mode: FixMode, _ nothingFound: Bool) -> String {
        if mode == .custom { return "Nothing is ticked yet — choose the changes you want from the list below." }
        return nothingFound
            ? "Nothing to fix — the checkup found no issues."
            : "Nothing Dr Robot can fix in this mode. The Findings tab explains what you can do yourself."
    }

    func manualCard(_ fixes: [Fix]) -> some View {
        Group {
            if !fixes.isEmpty {
                Card(title: "Do it yourself (\(fixes.count))") {
                    Text("Android keeps these in the phone's own Settings. Dr Robot can open the right screen for you.")
                        .font(.callout).foregroundStyle(.secondary)
                    ForEach(fixes) { fix in
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(fix.title).font(.headline)
                                FixSummary(fix: fix, showClass: false, showUndoNote: false)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            if let pkg = fix.openPackage {
                                Button("Open on phone") { Task { await model.openAppInfo(pkg) } }
                                    .disabled(!model.ready || model.busy)
                            }
                        }
                    }
                }
            }
        }
    }

    var customList: some View {
        // "Do it yourself" steps are not listed: Dr Robot cannot run them, so a tick would do nothing.
        let all = ((model.plan?.skipped ?? []) + (model.plan?.executable ?? [])).filter { $0.cls != .manual }
        return Card(title: "Choose what to run (\(model.customSelection.count) selected)") {
            Text("Tick exactly the changes you want. Anything that cannot be undone still asks separately.")
                .font(.callout).foregroundStyle(.secondary)
            ForEach(all) { fix in
                // Takes the value the checkbox reports; flipping blindly can undo the tick.
                Toggle(isOn: Binding(get: { model.customSelection.contains(fix.id) },
                                     set: { model.setCustom(fix.id, on: $0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(fix.title).fontWeight(.medium)
                            ClassBadge(cls: fix.cls)
                        }
                        Text(fix.detail).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .toggleStyle(.checkbox)
            }
        }
    }

    func skippedCard(_ fixes: [Fix]) -> some View {
        Card(title: "Not run in \(model.mode.title) mode (\(fixes.count))") {
            DisclosureGroup("Show them") {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(fixes) { fix in
                        HStack(spacing: 8) {
                            ClassBadge(cls: fix.cls)
                            Text(fix.title)
                        }
                    }
                    Text("Switch the mode above to run them, or pick them one by one in Custom mode.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.top, 6)
            }
        }
    }

    var resultsCard: some View {
        Card(title: "Last run") {
            ForEach(Array(model.outcomes.prefix(12).enumerated()), id: \.offset) { _, o in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: o.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        .foregroundStyle(o.ok ? Color.green : Color.red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(o.title)
                        Text(o.note).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let fix = model.appliedFixes.first(where: { $0.id == o.fixID }) {
                        Button("Undo") { Task { await model.undo(fix) } }
                            .disabled(model.busy || !model.ready)
                    }
                }
            }
        }
    }

    func groupSummary(_ fixes: [Fix]) -> String {
        fixes.map { "• " + $0.title }.joined(separator: "\n")
            + "\n\nEvery change here can be undone from this screen or the Issues tab."
    }

    func oneSummary(_ fix: Fix?) -> String {
        guard let fix else { return "" }
        let tail = fix.undo.isEmpty ? "This cannot be undone." : "You can undo this afterwards."
        return fix.detail + (fix.cautionNote.map { "\n\nThink first: " + $0 } ?? "") + "\n\n" + tail
    }
}

struct FixActionRow: View {
    @EnvironmentObject var model: AppModel
    let fix: Fix
    let confirm: (Fix) -> Void

    var body: some View {
        // The card title already says the class, and "Last run" holds the Undo button.
        VStack(alignment: .leading, spacing: 4) {
            Text(fix.title).font(.headline)
            FixSummary(fix: fix, showClass: false, showUndoNote: false)
            if model.mode.confirmation(for: fix.cls) == .each {
                Button(fix.cls == .irreversible ? "Review and run…" : "Review and run") { confirm(fix) }
                    .disabled(model.busy || !model.ready || model.isManaged)
            }
        }
        .padding(.vertical, 4)
    }
}

/// Preloaded apps, each with what it does and what you lose. Selected apps are
/// turned off or removed; everything is restorable from the history below.
struct DebloatView: View {
    @EnvironmentObject var model: AppModel
    @PlainState private var selected: Set<String> = []
    @PlainState private var action: DebloatAction = .disable
    @PlainState private var confirm: [Fix] = []
    @PlainState private var seeded = false

    var matches: [AndroidPackage] { BloatProfile.matches(in: model.checkup?.packages ?? []) }

    var fixes: [Fix] {
        selected.sorted().compactMap { id -> Fix? in
            guard let entry = BloatProfile.entry(for: id) else { return nil }
            return Debloat.resolve(Debloat.placeholder(for: id, entry: entry), action: action,
                                   entry: entry, isSystem: model.checkup?.package(id)?.system ?? true)
        }
    }

    var body: some View {
        Page("Debloat") {
            whatItLooksForCard
            if model.checkup != nil {
                if matches.isEmpty {
                    Card {
                        Text("None of the preloaded apps Dr Robot knows about are on this phone.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    introCard
                    ForEach(BloatCategory.allCases) { cat in
                        let pkgs = matches.filter { $0.profile?.category == cat }
                        if !pkgs.isEmpty { categoryCard(cat, pkgs) }
                    }
                }
                historyCard
            } else {
                Card {
                    Text("Check the phone first — Dr Robot lists this phone's preloads once it has read them.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onAppear { seed() }
        .onChange(of: model.checkup?.startedAt) { _ in seed() }
        .alert(action == .disable ? "Turn off \(confirm.count) apps?" : "Remove \(confirm.count) apps?",
               isPresented: Binding(get: { !confirm.isEmpty }, set: { if !$0 { confirm = [] } })) {
            Button("Cancel", role: .cancel) { confirm = [] }
            Button(action == .disable ? "Turn off" : "Remove", role: .destructive) {
                let chosen = confirm
                confirm = []
                Task {
                    await model.apply(chosen)
                    selected.subtract(chosen.compactMap { $0.subject })
                }
            }
        } message: {
            Text(debloatSummary(confirm))
        }
    }

    func seed() {
        guard !seeded, !matches.isEmpty else { return }
        seeded = true
        action = Debloat.defaultAction(for: model.mode)
        for p in matches where p.profile?.caution == nil && (p.profile?.category.defaultSelected ?? false) {
            selected.insert(p.packageID)
        }
    }

    var whatItLooksForCard: some View {
        Card(title: "What Debloat looks for", bookmarkAccent: Theme.tealHealthy) {
            Text("Matches installed packages against 5 curated preload categories (unknown apps are never touched, core calling/texting/Play Store packages are protected by neverTouch, and every change is restorable):")
                .font(.callout)
                .foregroundStyle(Theme.paperSecondaryInk)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(BloatCategory.allCases) { cat in
                    VStack(alignment: .leading, spacing: 1) {
                        Text("• \(cat.title)\(cat.defaultSelected ? " (selected by default)" : "")")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(Theme.paperInk)
                        Text(cat.explanation)
                            .font(.callout)
                            .foregroundStyle(Theme.paperSecondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    var introCard: some View {
        Card(title: "Preloaded apps you can do without") {
            Text("Phone makers and carriers preload apps you may never use. Each one below says what it does and what you lose.")
                .font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Picker("How", selection: $action) {
                Text("Turn off — one tap to switch back on").tag(DebloatAction.disable)
                Text("Remove for this user — restored by Dr Robot").tag(DebloatAction.uninstall)
            }
            .pickerStyle(.radioGroup)
            HStack(spacing: 10) {
                Button("Apply to \(selected.count) app\(selected.count == 1 ? "" : "s")") { confirm = fixes }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(fixes.isEmpty || model.busy || !model.ready || model.isManaged)
                if !model.canModify {
                    Text("Changing the phone needs your permission first.").font(.callout).foregroundStyle(.secondary)
                    Button("Allow changes") { model.showModifyConsent = true }
                }
            }
        }
    }

    func categoryCard(_ cat: BloatCategory, _ pkgs: [AndroidPackage]) -> some View {
        Card(title: cat.title) {
            Text(cat.explanation).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(pkgs) { p in
                Toggle(isOn: Binding(get: { selected.contains(p.packageID) },
                                     set: { on in if on { selected.insert(p.packageID) } else { selected.remove(p.packageID) } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(p.displayName).fontWeight(.medium)
                            if p.profile?.caution != nil {
                                Text("think first").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                            }
                        }
                        Text(p.profile?.detail ?? "").font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let caution = p.profile?.caution {
                            Text(caution).font(.caption).italic()
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(spacing: 8) {
                            Text(p.packageID).font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                            if let kb = p.memoryKB {
                                Text("· \(fmtKB(kb)) in memory").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .toggleStyle(.checkbox)
                .disabled(!model.ready)
            }
        }
    }

    var historyCard: some View {
        Group {
            if !model.debloatRecords.isEmpty {
                Card(title: "What Dr Robot changed on this phone") {
                    ForEach(model.debloatRecords) { r in
                        HistoryRow(record: r)
                    }
                }
            }
        }
    }

    func debloatSummary(_ fixes: [Fix]) -> String {
        let tail = action == .disable ? "You can switch any of them back on later."
                                      : "Dr Robot keeps a Restore button for each."
        return fixes.map { "• " + $0.title }.joined(separator: "\n") + "\n\n" + tail
    }
}

struct HistoryRow: View {
    @EnvironmentObject var model: AppModel
    let record: DebloatRecord

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "clock.arrow.circlepath").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.name).fontWeight(.medium)
                Text(historyText).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if record.canRestore {
                Button(record.action == .disable ? "Turn back on" : "Restore") {
                    Task { await model.undo(record: record) }
                }
                .disabled(model.busy || !model.ready)
            }
        }
    }

    var historyText: String {
        let verb = record.action == .disable ? "Turned off" : "Removed"
        let text = verb + " on " + fmtDate(record.date)
        return record.canRestore ? text : text + " — cannot be restored automatically; reinstall it from the Play Store"
    }
}
