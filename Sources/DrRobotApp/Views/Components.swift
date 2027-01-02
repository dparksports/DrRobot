import SwiftUI
import DrRobotCore

// Shared building blocks — Titanium Editorial paper-on-titanium styling,
// high-contrast readable typography, and VoiceOver-friendly labels.

struct SeverityBadge: View {
    let severity: Severity

    var body: some View {
        Text(severity.badge)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
            .accessibilityLabel("\(severity.label) severity")
    }

    var color: Color { Theme.severityColor(severity) }
}

struct ClassBadge: View {
    let cls: FixClass

    var body: some View {
        Text(cls.title)
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
    }

    var color: Color {
        switch cls {
        case .safe: return Theme.tealHealthy
        case .reversible: return Theme.amberWarning
        case .irreversible: return Theme.coralAccent
        case .manual: return Theme.slateLow
        }
    }
}

/// A scrolling page on the brushed Titanium canvas with crisp white editorial header.
struct Page<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        ZStack {
            Theme.titaniumGradient
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(title)
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.canvasTitleInk)
                        .padding(.bottom, 2)
                    content()
                }
                .padding(24)
                .frame(maxWidth: 960, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }
}

/// Warm archival paper card resting on the titanium canvas.
struct Card<Content: View>: View {
    var title: String? = nil
    var bookmarkAccent: Color? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                HStack(spacing: 10) {
                    if let accent = bookmarkAccent {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(accent)
                            .frame(width: 4, height: 20)
                    }
                    Text(title)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(Theme.paperInk)
                }
            }
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(Theme.paperInk)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.paperSurface)
                .shadow(color: Color.black.opacity(0.14), radius: 10, x: 0, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Theme.paperHairline, lineWidth: 1)
        )
    }
}

struct SetupRow: View {
    let done: Bool
    let title: String
    let detail: String
    var action: (label: String, handler: () -> Void)? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(done ? Theme.tealHealthy : Theme.amberWarning)
                .font(.title2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(Theme.paperInk)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(Theme.paperSecondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let action, !done {
                Button(action.label, action: action.handler)
                    .buttonStyle(.borderedProminent)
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
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if showClass { ClassBadge(cls: fix.cls) }
                if fix.cautionNote != nil {
                    Text("Think first")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.amberWarning)
                }
            }
            Text(fix.detail)
                .font(.callout)
                .foregroundStyle(Theme.paperSecondaryInk)
                .fixedSize(horizontal: false, vertical: true)
            if let caution = fix.cautionNote {
                Text(caution)
                    .font(.callout)
                    .italic()
                    .foregroundStyle(Theme.paperSecondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if fix.cls == .irreversible {
                Label("This cannot be undone.", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(Theme.coralAccent)
            } else if showUndoNote && !fix.undo.isEmpty {
                Text("Can be undone from the Issues tab.")
                    .font(.callout)
                    .foregroundStyle(Theme.paperSecondaryInk)
            }
            if !fix.steps.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(fix.steps.enumerated()), id: \.offset) { i, step in
                        Text("\(i + 1). \(step)")
                            .font(.callout)
                            .foregroundStyle(Theme.paperInk)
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
                    Text(model.progress)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial)
            }
        }
    }
}

extension View {
    /// A short confirmation ("Saved", "Done") or a persistent "Full diagnosis is complete"
    /// banner with a button to view the full diagnosis without auto-jumping.
    func infoBanner(_ model: AppModel) -> some View {
        overlay(alignment: .top) {
            if model.fullDiagnosisComplete {
                HStack(spacing: 14) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.title3)
                        .foregroundStyle(Theme.tealHealthy)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Full diagnosis is complete")
                            .font(.headline)
                            .foregroundStyle(Theme.paperInk)
                        if let c = model.checkup {
                            Text("\(c.findings.count) finding\(c.findings.count == 1 ? "" : "s") ready to review.")
                                .font(.callout)
                                .foregroundStyle(Theme.paperSecondaryInk)
                        }
                    }
                    Button("See full diagnosis") {
                        model.viewFullDiagnosis()
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Dismiss") {
                        model.fullDiagnosisComplete = false
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Theme.paperSurface)
                        .shadow(color: Color.black.opacity(0.22), radius: 12, x: 0, y: 4)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Theme.paperHairline, lineWidth: 1)
                )
                .padding(.top, 12)
            } else if let m = model.message {
                Label(m, systemImage: "checkmark.circle.fill")
                    .font(.callout.weight(.medium))
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .background(.regularMaterial, in: Capsule())
                    .shadow(color: Color.black.opacity(0.18), radius: 8, x: 0, y: 3)
                    .padding(.top, 12)
                    .task {
                        try? await Task.sleep(nanoseconds: 6_000_000_000)
                        model.message = nil
                    }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.message)
        .animation(.easeInOut(duration: 0.2), value: model.fullDiagnosisComplete)
    }
}
