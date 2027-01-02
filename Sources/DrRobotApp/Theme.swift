import AppKit
import SwiftUI
import DrRobotCore

/// User-selectable appearance mode for eye comfort.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light (Daylight Paper)"
        case .dark: return "Dark (Night Titanium)"
        }
    }

    var symbol: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon.stars"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// Adaptive Titanium Editorial design system:
/// - Light ("Daylight Paper"): soft brushed silver-titanium canvas + warm archival paper cards.
/// - Dark ("Night Titanium"): deep brushed titanium canvas + warm graphite cards (no pitch-black halation).
enum Theme {
    private static func dynamic(
        light: (CGFloat, CGFloat, CGFloat, CGFloat),
        dark: (CGFloat, CGFloat, CGFloat, CGFloat)
    ) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let c = isDark ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: c.3)
        })
    }

    // MARK: - Titanium Canvas
    static let titaniumTop = dynamic(
        light: (0.90, 0.915, 0.935, 1.0),
        dark: (0.20, 0.22, 0.255, 1.0)
    )
    static let titaniumMid = dynamic(
        light: (0.85, 0.87, 0.895, 1.0),
        dark: (0.145, 0.16, 0.19, 1.0)
    )
    static let titaniumBottom = dynamic(
        light: (0.80, 0.82, 0.855, 1.0),
        dark: (0.10, 0.11, 0.135, 1.0)
    )

    static var titaniumGradient: LinearGradient {
        LinearGradient(
            colors: [titaniumTop, titaniumMid, titaniumBottom],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static let canvasTitleInk = dynamic(
        light: (0.11, 0.125, 0.15, 1.0),
        dark: (0.95, 0.94, 0.92, 1.0)
    )

    // MARK: - Editorial Paper Surfaces & Ink
    static let paperSurface = dynamic(
        light: (0.98, 0.97, 0.955, 1.0),
        dark: (0.18, 0.195, 0.225, 1.0)
    )
    static let paperWell = dynamic(
        light: (0.935, 0.922, 0.898, 1.0),
        dark: (0.235, 0.25, 0.285, 1.0)
    )
    static let paperHairline = dynamic(
        light: (0.0, 0.0, 0.0, 0.07),
        dark: (1.0, 1.0, 1.0, 0.09)
    )

    static let paperInk = dynamic(
        light: (0.12, 0.135, 0.16, 1.0),
        dark: (0.945, 0.935, 0.91, 1.0)
    )
    static let paperSecondaryInk = dynamic(
        light: (0.37, 0.36, 0.335, 1.0),
        dark: (0.68, 0.665, 0.635, 1.0)
    )

    // MARK: - Accents & Semantic Colors
    static let coralAccent = dynamic(
        light: (0.93, 0.31, 0.23, 1.0),
        dark: (1.0, 0.42, 0.34, 1.0)
    )
    static let tealHealthy = dynamic(
        light: (0.05, 0.55, 0.52, 1.0),
        dark: (0.18, 0.77, 0.72, 1.0)
    )
    static let amberWarning = dynamic(
        light: (0.80, 0.48, 0.04, 1.0),
        dark: (0.96, 0.68, 0.22, 1.0)
    )
    static let slateLow = dynamic(
        light: (0.22, 0.45, 0.72, 1.0),
        dark: (0.42, 0.66, 0.94, 1.0)
    )

    static func severityColor(_ s: Severity) -> Color {
        switch s {
        case .critical: return coralAccent
        case .high: return amberWarning
        case .medium: return dynamic(
            light: (0.70, 0.50, 0.08, 1.0),
            dark: (0.92, 0.74, 0.28, 1.0)
        )
        case .low: return slateLow
        case .info: return paperSecondaryInk
        }
    }
}

// MARK: - GPU-Accelerated Vector Infographics (SwiftUI Canvas)

/// At-a-glance health score ring rendered via SwiftUI Canvas (Metal-backed, zero bitmap bloat).
struct HealthGaugeRing: View {
    let score: Int          // 0...100
    let statusColor: Color
    let label: String

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                let lineWidth: CGFloat = 11
                let inset = lineWidth / 2 + 2
                let rect = CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset)
                let center = CGPoint(x: rect.midX, y: rect.midY)
                let radius = min(rect.width, rect.height) / 2

                var track = Path()
                track.addArc(center: center, radius: radius,
                             startAngle: .degrees(-90), endAngle: .degrees(270), clockwise: false)
                ctx.stroke(track, with: .color(Theme.paperWell),
                           style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))

                let clamped = max(0, min(100, score))
                let endDeg = -90.0 + (360.0 * Double(clamped) / 100.0)
                var arc = Path()
                arc.addArc(center: center, radius: radius,
                           startAngle: .degrees(-90), endAngle: .degrees(endDeg), clockwise: false)
                ctx.stroke(arc, with: .color(statusColor),
                           style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            }
            .frame(width: 96, height: 96)

            VStack(spacing: 1) {
                Text("\(score)")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Theme.paperInk)
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.paperSecondaryInk)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Health score \(score) out of 100, \(label)")
    }
}

/// Compact, high-contrast vital metric tile with large readable type and a smooth vector bar.
struct VitalMeterTile: View {
    let icon: String
    let title: String
    let value: String
    let detail: String
    let fraction: Double?   // 0...1 if meter bar should be shown
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.paperSecondaryInk)
            }

            Text(value)
                .font(.title2.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(Theme.paperInk)
                .lineLimit(1)
                .minimumScaleFactor(0.85)

            if let fraction {
                Canvas { ctx, size in
                    let clamped = max(0.03, min(1.0, fraction))
                    let bg = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2)
                    ctx.fill(bg, with: .color(Theme.paperWell))
                    let fillRect = CGRect(x: 0, y: 0, width: size.width * clamped, height: size.height)
                    let fg = Path(roundedRect: fillRect, cornerRadius: size.height / 2)
                    ctx.fill(fg, with: .color(tint))
                }
                .frame(height: 7)
            }

            Text(detail)
                .font(.callout)
                .foregroundStyle(Theme.paperSecondaryInk)
                .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Theme.paperWell.opacity(0.60))
        )
        .accessibilityElement(children: .combine)
    }
}

/// Single proportional horizontal bar + large-type legend replacing cramped multi-box grids.
struct SeverityBarChart: View {
    let findings: [Finding]

    private var counts: [(Severity, Int)] {
        Severity.allCases.reversed().compactMap { s in
            let n = findings.filter { $0.severity == s }.count
            return n > 0 ? (s, n) : nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if findings.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.title2)
                        .foregroundStyle(Theme.tealHealthy)
                    Text("No issues detected in this checkup.")
                        .font(.headline)
                        .foregroundStyle(Theme.paperInk)
                }
            } else {
                Canvas { ctx, size in
                    let total = max(1, findings.count)
                    var x: CGFloat = 0
                    let gap: CGFloat = counts.count > 1 ? 3 : 0
                    let usableWidth = size.width - gap * CGFloat(max(0, counts.count - 1))
                    for (idx, item) in counts.enumerated() {
                        let w = max(8, usableWidth * CGFloat(item.1) / CGFloat(total))
                        let rect = CGRect(x: x, y: 0, width: w, height: size.height)
                        let path = Path(roundedRect: rect, cornerRadius: size.height / 2)
                        ctx.fill(path, with: .color(Theme.severityColor(item.0)))
                        x += w + (idx < counts.count - 1 ? gap : 0)
                    }
                }
                .frame(height: 12)

                HStack(spacing: 16) {
                    ForEach(counts, id: \.0) { severity, count in
                        HStack(spacing: 6) {
                            Circle()
                                .fill(Theme.severityColor(severity))
                                .frame(width: 10, height: 10)
                            Text("\(count) \(severity.badge)")
                                .font(.callout.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(Theme.paperInk)
                        }
                    }
                }
            }
        }
    }
}
