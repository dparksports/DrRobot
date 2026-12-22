import SwiftUI
import DrRobotCore

// Shared building blocks — deliberately plain, system-colored, VoiceOver-friendly.

struct SeverityBadge: View {
    let severity: Severity

    var body: some View {
        Text(severity.badge)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
            .accessibilityLabel("\(severity.label) severity")
    }

    var color: Color {
        switch severity {
        case .critical: return .red
        case .high: return .orange
        case .medium: return Color(red: 0.70, green: 0.47, blue: 0)
        case .low: return .blue
        case .info: return .secondary
        }
    }
}

struct ClassBadge: View {
    let cls: FixClass

    var body: some View {
        Text(cls.title)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.16), in: Capsule())
            .foregroundStyle(color)
    }

    var color: Color {
        switch cls {
        case .safe: return .green
        case .reversible: return .orange
        case .irreversible: return .red
        case .manual: return .blue
        }
    }
}

/// A scrolling page with a large title — the layout of every detail screen.
struct Page<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(title).font(.largeTitle.bold())
                content()
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct Card<Content: View>: View {
    var title: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title { Text(title).font(.headline) }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
    }
}

struct SetupRow: View {
    let done: Bool
    let title: String
    let detail: String
    var action: (label: String, handler: () -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(done ? Color.green : Color.orange)
                .font(.title2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let action, !done {
                Button(action.label, action: action.handler)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// One fix, as it appears in a list: what it does, what it costs, whether it can be undone.
struct FixSummary: View {
    let fix: Fix
    var showClass: Bool = true
    /// The "can be undone" line; off where the surrounding card already says it once.
    var showUndoNote: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                if showClass { ClassBadge(cls: fix.cls) }
                if fix.cautionNote != nil {
                    Text("Think first").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                }
            }
            Text(fix.detail).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let caution = fix.cautionNote {
                Text(caution).font(.callout).italic().foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if fix.cls == .irreversible {
                Label("This cannot be undone.", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout.weight(.semibold)).foregroundStyle(.red)
            } else if showUndoNote && !fix.undo.isEmpty {
                Text("Can be undone from the Issues tab.").font(.caption).foregroundStyle(.secondary)
            }
            if !fix.steps.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(fix.steps.enumerated()), id: \.offset) { i, step in
                        Text("\(i + 1). \(step)").font(.callout)
                    }
                }
            }
        }
    }
}

extension View {
    /// The status strip at the bottom of the window while Dr Robot is working.
    func workIndicator(_ model: AppModel) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            if model.busy || model.installingTools {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text(model.progress).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.bar)
            }
        }
    }
}

extension View {
    /// A short confirmation ("Saved", "Done") that fades out on its own.
    func infoBanner(_ model: AppModel) -> some View {
        overlay(alignment: .top) {
            if let m = model.message {
                Text(m)
                    .font(.callout)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 8)
                    .task {
                        try? await Task.sleep(nanoseconds: 6_000_000_000)
                        model.message = nil
                    }
            }
        }
        .animation(.default, value: model.message)
    }
}
