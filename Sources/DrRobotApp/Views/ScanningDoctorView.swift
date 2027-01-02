import SwiftUI

/// Calm, Metal-backed vector animation of Dr Robot using a stethoscope to
/// listen to the device/chest while a scan or triage check is in progress.
struct ScanningDoctorCard: View {
    let progress: String
    var title: String = "Dr Robot is listening…"

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Card(bookmarkAccent: Theme.tealHealthy) {
            HStack(alignment: .center, spacing: 20) {
                DoctorAuscultationCanvas(paused: reduceMotion)
                    .frame(width: 156, height: 118)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 8) {
                    Text(title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Theme.paperInk)

                    Text(progress.isEmpty ? "Reading device vitals over USB…" : progress)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(Theme.paperSecondaryInk)
                        .lineLimit(2)

                    EKGWaveformCanvas(paused: reduceMotion)
                        .frame(height: 26)
                        .padding(.top, 2)
                }

                Spacer(minLength: 4)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) \(progress)")
    }
}

/// Animated Dr Robot + stethoscope chest-check scene rendered via SwiftUI Canvas.
private struct DoctorAuscultationCanvas: View {
    let paused: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: paused)) { timeline in
            let t = paused ? 0.45 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { ctx, size in
                let w = size.width
                let h = size.height

                // Subtle breathing bob for Dr Robot
                let bob = paused ? 0.0 : sin(t * 2.4) * 2.2

                // 1. Soft backdrop well
                let bg = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 14)
                ctx.fill(bg, with: .color(Theme.paperWell.opacity(0.75)))

                // 2. Phone / chest target on the right side
                let phoneRect = CGRect(x: w * 0.63, y: h * 0.16, width: w * 0.28, height: h * 0.68)
                let phonePath = Path(roundedRect: phoneRect, cornerRadius: 9)
                ctx.fill(phonePath, with: .color(Color(red: 0.14, green: 0.17, blue: 0.22)))
                let screenRect = phoneRect.insetBy(dx: 3.5, dy: 5)
                ctx.fill(Path(roundedRect: screenRect, cornerRadius: 6),
                         with: .color(Color(red: 0.08, green: 0.11, blue: 0.16)))

                // 3. Dr Robot on the left side
                let rx = w * 0.30
                let ry = h * 0.44 + bob

                // Lab coat shoulders
                let coatRect = CGRect(x: rx - 30, y: h * 0.63 + bob * 0.4, width: 60, height: h * 0.37)
                ctx.fill(Path(roundedRect: coatRect, cornerRadius: 16), with: .color(.white))

                // Teal scrub V-collar
                var collar = Path()
                collar.move(to: CGPoint(x: rx - 12, y: coatRect.minY))
                collar.addLine(to: CGPoint(x: rx, y: coatRect.minY + 15))
                collar.addLine(to: CGPoint(x: rx + 12, y: coatRect.minY))
                collar.closeSubpath()
                ctx.fill(collar, with: .color(Theme.tealHealthy))

                // Antenna
                ctx.fill(Path(CGRect(x: rx - 1.5, y: ry - 32, width: 3, height: 11)),
                         with: .color(Color(red: 0.78, green: 0.83, blue: 0.89)))
                let glowAlpha = paused ? 0.9 : (0.65 + 0.35 * sin(t * 3.8))
                ctx.fill(Path(ellipseIn: CGRect(x: rx - 4, y: ry - 38, width: 8, height: 8)),
                         with: .color(Theme.tealHealthy.opacity(glowAlpha)))

                // Robot head
                let headRect = CGRect(x: rx - 27, y: ry - 22, width: 54, height: 38)
                ctx.fill(Path(roundedRect: headRect, cornerRadius: 12), with: .color(.white))
                ctx.stroke(Path(roundedRect: headRect, cornerRadius: 12),
                           with: .color(Color.black.opacity(0.08)), lineWidth: 1)

                // Forehead doctor mirror
                ctx.fill(Path(ellipseIn: CGRect(x: rx - 5.5, y: ry - 24, width: 11, height: 11)),
                         with: .color(Color(red: 0.82, green: 0.87, blue: 0.92)))
                ctx.fill(Path(ellipseIn: CGRect(x: rx - 1.8, y: ry - 20.3, width: 3.6, height: 3.6)),
                         with: .color(Color(red: 0.14, green: 0.19, blue: 0.26)))

                // Dark-glass visor
                let visorRect = CGRect(x: rx - 21, y: ry - 12, width: 42, height: 21)
                ctx.fill(Path(roundedRect: visorRect, cornerRadius: 6),
                         with: .color(Color(red: 0.08, green: 0.12, blue: 0.18)))

                // Glowing cyan eyes + smile
                let eyeColor = Color(red: 0.36, green: 0.94, blue: 0.86)
                ctx.fill(Path(ellipseIn: CGRect(x: rx - 13, y: ry - 6, width: 6.5, height: 6.5)), with: .color(eyeColor))
                ctx.fill(Path(ellipseIn: CGRect(x: rx + 6.5, y: ry - 6, width: 6.5, height: 6.5)), with: .color(eyeColor))

                var smile = Path()
                smile.addArc(center: CGPoint(x: rx, y: ry + 1.5), radius: 6,
                             startAngle: .degrees(20), endAngle: .degrees(160), clockwise: false)
                ctx.stroke(smile, with: .color(eyeColor), style: StrokeStyle(lineWidth: 2, lineCap: .round))

                // 4. Stethoscope chest-check motion on the phone/chest
                let sweep = paused ? 0.0 : sin(t * 1.9)
                let chestX = phoneRect.midX + sweep * 6.0
                let chestY = phoneRect.midY + cos(t * 1.9) * 11.0

                // Expanding heartbeat ripple rings around diaphragm
                if !paused {
                    for ringIdx in 0..<2 {
                        let phase = (t * 1.25 + Double(ringIdx) * 0.5).truncatingRemainder(dividingBy: 1.0)
                        let r = 8.0 + phase * 18.0
                        let alpha = (1.0 - phase) * 0.55
                        let ringRect = CGRect(x: chestX - r, y: chestY - r, width: r * 2, height: r * 2)
                        ctx.stroke(Path(ellipseIn: ringRect),
                                   with: .color(Theme.tealHealthy.opacity(alpha)), lineWidth: 2)
                    }
                }

                // Stethoscope tubing from Dr Robot's collar to the chest piece
                var tube = Path()
                tube.move(to: CGPoint(x: rx + 12, y: coatRect.minY + 4))
                tube.addCurve(
                    to: CGPoint(x: chestX, y: chestY),
                    control1: CGPoint(x: rx + 26, y: h * 0.88),
                    control2: CGPoint(x: chestX - 16, y: chestY + 26)
                )
                ctx.stroke(tube, with: .color(Color(red: 0.16, green: 0.21, blue: 0.28)),
                           style: StrokeStyle(lineWidth: 3.5, lineCap: .round))

                // Brushed-silver & teal stethoscope diaphragm
                let dR: CGFloat = 8.5
                ctx.fill(Path(ellipseIn: CGRect(x: chestX - dR, y: chestY - dR, width: dR * 2, height: dR * 2)),
                         with: .color(Color(red: 0.88, green: 0.91, blue: 0.95)))
                ctx.fill(Path(ellipseIn: CGRect(x: chestX - 5.2, y: chestY - 5.2, width: 10.4, height: 10.4)),
                         with: .color(Theme.tealHealthy))
            }
        }
    }
}

/// Lightweight scrolling EKG heartbeat strip rendered via SwiftUI Canvas.
private struct EKGWaveformCanvas: View {
    let paused: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: paused)) { timeline in
            let shift = paused ? 0.0 : (timeline.date.timeIntervalSinceReferenceDate * 52.0).truncatingRemainder(dividingBy: 90.0)
            Canvas { ctx, size in
                let midY = size.height / 2
                let period: CGFloat = 90
                var path = Path()
                var x: CGFloat = -period + CGFloat(shift)
                var started = false

                while x < size.width + period {
                    let pts: [(CGFloat, CGFloat)] = [
                        (0, 0),
                        (24, 0),
                        (30, -3),
                        (35, 3),
                        (41, -10),
                        (46, 8),
                        (51, -2),
                        (56, 0),
                        (period, 0),
                    ]
                    for (dx, dy) in pts {
                        let p = CGPoint(x: x + dx, y: midY + dy)
                        if !started {
                            path.move(to: p)
                            started = true
                        } else {
                            path.addLine(to: p)
                        }
                    }
                    x += period
                }

                ctx.stroke(path, with: .color(Theme.tealHealthy.opacity(0.85)),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
        }
    }
}
