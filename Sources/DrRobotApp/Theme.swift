import SwiftUI
import DrRobotCore

/// Titanium Editorial design system inspired by brushed titanium hardware
/// and warm archival paper with a vermilion bookmark accent.
enum Theme {
    // MARK: - Titanium Canvas
    static let titaniumTop = Color(red: 0.34, green: 0.36, blue: 0.40)
    static let titaniumMid = Color(red: 0.24, green: 0.26, blue: 0.30)
    static let titaniumBottom = Color(red: 0.15, green: 0.17, blue: 0.20)

    static let titaniumGradient = LinearGradient(
        colors: [titaniumTop, titaniumMid, titaniumBottom],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    // MARK: - Editorial Paper Surfaces & Ink
    static let paperSurface = Color(red: 0.98, green: 0.97, blue: 0.955)
    static let paperWell = Color(red: 0.935, green: 0.922, blue: 0.898)
    static let paperHairline = Color.black.opacity(0.08)

    static let paperInk = Color(red: 0.12, green: 0.135, blue: 0.16)
    static let paperSecondaryInk = Color(red: 0.38, green: 0.37, blue: 0.345)

    // MARK: - Accents & Semantic Colors
    static let coralAccent = Color(red: 0.945, green: 0.32, blue: 0.24)
    static let tealHealthy = Color(red: 0.05, green: 0.56, blue: 0.53)
    static let amberWarning = Color(red: 0.82, green: 0.50, blue: 0.04)
    static let slateLow = Color(red: 0.22, green: 0.45, blue: 0.72)

    static func severityColor(_ s: Severity) -> Color {
        switch s {
        case .critical: return coralAccent
        case .high: return amberWarning
        case .medium: return Color(red: 0.72, green: 0.52, blue: 0.08)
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
                .fill(Theme.paperWell.opacity(0.55))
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
