// Renders crisp 2K Titanium Editorial infographics for Dr Robot (CoreGraphics)
// Matches the brushed titanium gradient, warm archival paper, and coral
// bookmark ribbon from icon-3-titanium-editorial.png.
// Run: swift Scripts/make_infographics.swift
import Foundation
import CoreGraphics
import AppKit
import ImageIO
import UniformTypeIdentifiers

let outDir = "docs/infographics"
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let W = 2400
let H = 1350

func makeCtx() -> (CGContext, NSGraphicsContext) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
        data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high
    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
    return (ctx, nsCtx)
}

func drawTitaniumPaperFrame(_ ctx: CGContext) {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    // 1. Brushed Titanium diagonal gradient background
    let bgColors = [
        CGColor(red: 0.34, green: 0.36, blue: 0.40, alpha: 1.0),
        CGColor(red: 0.24, green: 0.26, blue: 0.30, alpha: 1.0),
        CGColor(red: 0.145, green: 0.16, blue: 0.19, alpha: 1.0),
    ] as CFArray
    let bgGrad = CGGradient(colorsSpace: space, colors: bgColors, locations: [0.0, 0.5, 1.0])!
    ctx.drawLinearGradient(bgGrad, start: CGPoint(x: 0, y: CGFloat(H)), end: CGPoint(x: CGFloat(W), y: 0), options: [])

    // Subtle studio sheen top-left
    let glowColors = [
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.10),
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.0),
    ] as CFArray
    let glow = CGGradient(colorsSpace: space, colors: glowColors, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: 500, y: 1150), startRadius: 0,
                           endCenter: CGPoint(x: 500, y: 1150), endRadius: 950, options: [])

    // 2. Warm archival paper card
    let cardRect = CGRect(x: 110, y: 95, width: CGFloat(W) - 220, height: CGFloat(H) - 190)
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: 44, cornerHeight: 44, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 48, color: CGColor(gray: 0, alpha: 0.38))
    ctx.setFillColor(CGColor(red: 0.98, green: 0.97, blue: 0.955, alpha: 1.0))
    ctx.addPath(cardPath)
    ctx.fillPath()
    ctx.restoreGState()

    // 3. Vermilion-coral swallowtail bookmark ribbon at top-right of card
    let rx: CGFloat = cardRect.maxX - 210
    let rw: CGFloat = 112
    let rTop: CGFloat = cardRect.maxY
    let rBot: CGFloat = rTop - 215
    let notch: CGFloat = 38

    let ribbon = CGMutablePath()
    ribbon.move(to: CGPoint(x: rx, y: rTop))
    ribbon.addLine(to: CGPoint(x: rx + rw, y: rTop))
    ribbon.addLine(to: CGPoint(x: rx + rw, y: rBot))
    ribbon.addLine(to: CGPoint(x: rx + rw / 2, y: rBot + notch))
    ribbon.addLine(to: CGPoint(x: rx, y: rBot))
    ribbon.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 14, color: CGColor(gray: 0, alpha: 0.18))
    ctx.setFillColor(CGColor(red: 0.945, green: 0.32, blue: 0.24, alpha: 1.0))
    ctx.addPath(ribbon)
    ctx.fillPath()
    ctx.restoreGState()
}

func drawText(_ text: String, at point: CGPoint, font: NSFont, color: NSColor, maxWidth: CGFloat? = nil, align: NSTextAlignment = .left) {
    let para = NSMutableParagraphStyle()
    para.alignment = align
    para.lineSpacing = 6
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
        .paragraphStyle: para,
    ]
    let str = NSAttributedString(string: text, attributes: attrs)
    if let w = maxWidth {
        let measured = str.boundingRect(with: CGSize(width: w, height: 400), options: [.usesLineFragmentOrigin]).size
        str.draw(in: CGRect(x: point.x, y: point.y - measured.height, width: w, height: measured.height))
    } else {
        str.draw(at: point)
    }
}

func drawTextCentered(_ text: String, in rect: CGRect, font: NSFont, color: NSColor) {
    let para = NSMutableParagraphStyle()
    para.alignment = .center
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
        .paragraphStyle: para,
    ]
    let str = NSAttributedString(string: text, attributes: attrs)
    let measured = str.boundingRect(with: CGSize(width: rect.width, height: rect.height), options: [.usesLineFragmentOrigin]).size
    str.draw(in: CGRect(x: rect.minX, y: rect.midY - measured.height / 2 - 1, width: rect.width, height: measured.height + 2))
}

func drawPill(_ ctx: CGContext, rect: CGRect, fill: CGColor) {
    let path = CGPath(roundedRect: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2, transform: nil)
    ctx.setFillColor(fill)
    ctx.addPath(path)
    ctx.fillPath()
}

func drawStepBox(_ ctx: CGContext, rect: CGRect) {
    let path = CGPath(roundedRect: rect, cornerWidth: 28, cornerHeight: 28, transform: nil)
    ctx.setFillColor(CGColor(red: 0.94, green: 0.925, blue: 0.90, alpha: 1.0))
    ctx.addPath(path)
    ctx.fillPath()
}

func drawSymbol(_ name: String, in rect: CGRect, color: NSColor) {
    if let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: rect.height * 0.72, weight: .semibold)) {
        let tinted = NSImage(size: img.size, flipped: false) { bounds in
            color.set()
            img.draw(in: bounds)
            bounds.fill(using: .sourceAtop)
            return true
        }
        let drawRect = CGRect(
            x: rect.midX - tinted.size.width / 2,
            y: rect.midY - tinted.size.height / 2,
            width: tinted.size.width,
            height: tinted.size.height
        )
        tinted.draw(in: drawRect)
    }
}

func savePNG(_ ctx: CGContext, _ filename: String) {
    let img = ctx.makeImage()!
    let url = URL(fileURLWithPath: outDir + "/" + filename)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, img, nil)
    CGImageDestinationFinalize(dest)
}

// Colors
let ink = NSColor(srgbRed: 0.12, green: 0.135, blue: 0.16, alpha: 1.0)
let secondaryInk = NSColor(srgbRed: 0.37, green: 0.36, blue: 0.335, alpha: 1.0)
let tealNS = NSColor(srgbRed: 0.05, green: 0.55, blue: 0.52, alpha: 1.0)
let coralNS = NSColor(srgbRed: 0.945, green: 0.32, blue: 0.24, alpha: 1.0)
let tealCG = CGColor(red: 0.05, green: 0.55, blue: 0.52, alpha: 1.0)
let coralCG = CGColor(red: 0.945, green: 0.32, blue: 0.24, alpha: 1.0)

// MARK: - Infographic 1: How It Works (Non-technical Users)
do {
    let (ctx, nsCtx) = makeCtx()
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx

    drawTitaniumPaperFrame(ctx)

    // Eyebrow + Title
    drawText("DR ROBOT · ANDROID DEVICE DOCTOR",
             at: CGPoint(x: 200, y: 1125),
             font: .systemFont(ofSize: 28, weight: .bold),
             color: coralNS)
    drawText("Erratic Android Phone? 3 Simple Steps.",
             at: CGPoint(x: 200, y: 1030),
             font: .systemFont(ofSize: 66, weight: .bold),
             color: ink)
    drawText("Plain-word diagnosis and safe, undoable fixes — right from your Mac.",
             at: CGPoint(x: 200, y: 965),
             font: .systemFont(ofSize: 34, weight: .medium),
             color: secondaryInk)

    let steps: [(num: String, title: String, sub: String, icon: String, accent: NSColor, cg: CGColor)] = [
        ("1", "Plug In USB", "Nothing is installed\non your phone.", "cable.connector", tealNS, tealCG),
        ("2", "Plain Checkup", "Clear health score\n& what went wrong.", "stethoscope", coralNS, coralCG),
        ("3", "Safe, Undoable Fix", "Every change is\nrecorded & reversible.", "checkmark.shield.fill", tealNS, tealCG),
    ]

    let boxW: CGFloat = 620
    let boxH: CGFloat = 530
    let gap: CGFloat = 65
    let startX: CGFloat = 200
    let boxY: CGFloat = 340

    for (i, s) in steps.enumerated() {
        let x = startX + CGFloat(i) * (boxW + gap)
        let box = CGRect(x: x, y: boxY, width: boxW, height: boxH)
        drawStepBox(ctx, rect: box)

        // Number badge
        let badgeRect = CGRect(x: x + 44, y: box.maxY - 104, width: 64, height: 64)
        drawPill(ctx, rect: badgeRect, fill: s.cg)
        drawTextCentered(s.num, in: badgeRect, font: .systemFont(ofSize: 34, weight: .bold), color: .white)

        // Large SF Symbol icon
        drawSymbol(s.icon, in: CGRect(x: x + 44, y: box.midY - 25, width: 130, height: 130), color: s.accent)

        // Large Title & Short Subtitle
        drawText(s.title, at: CGPoint(x: x + 44, y: boxY + 175),
                 font: .systemFont(ofSize: 44, weight: .bold), color: ink)
        drawText(s.sub, at: CGPoint(x: x + 44, y: boxY + 150),
                 font: .systemFont(ofSize: 32, weight: .medium), color: secondaryInk, maxWidth: boxW - 88)
    }

    // Bottom Trust Strip
    let footerRect = CGRect(x: 200, y: 165, width: 2000, height: 98)
    drawPill(ctx, rect: footerRect, fill: CGColor(red: 0.12, green: 0.135, blue: 0.16, alpha: 1.0))
    drawTextCentered("100% Local on Your Mac  ·  Nothing Uploaded  ·  Also Scans Mac Downloads & Startup Items",
                     in: footerRect, font: .systemFont(ofSize: 32, weight: .semibold), color: .white)

    NSGraphicsContext.restoreGraphicsState()
    savePNG(ctx, "drrobot-how-it-works.png")
}

// MARK: - Infographic 2: Graphics Engine, Speed & Memory Efficiency
do {
    let (ctx, nsCtx) = makeCtx()
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx

    drawTitaniumPaperFrame(ctx)

    drawText("DR ROBOT · NATIVE MACOS ARCHITECTURE",
             at: CGPoint(x: 200, y: 1125),
             font: .systemFont(ofSize: 28, weight: .bold),
             color: coralNS)
    drawText("Fast, Light & Smooth by Design.",
             at: CGPoint(x: 200, y: 1030),
             font: .systemFont(ofSize: 66, weight: .bold),
             color: ink)
    drawText("Built with native SwiftUI & Metal-backed vector graphics — zero browser bloat.",
             at: CGPoint(x: 200, y: 965),
             font: .systemFont(ofSize: 34, weight: .medium),
             color: secondaryInk)

    let cards: [(stat: String, title: String, sub: String, icon: String, accent: NSColor, cg: CGColor)] = [
        ("120 fps", "Metal Vector UI", "SwiftUI Canvas draws\ncrisp gauges with zero\nbitmap memory bloat.", "sparkles", tealNS, tealCG),
        ("2.5 MB", "Tiny Native App", "Pure Swift & Foundation.\nNo Electron or bundled\nbrowser eating RAM.", "memorychip", coralNS, coralCG),
        ("0 Cloud", "Instant USB Scan", "Direct adb over USB.\nPrivate, offline, and\nzero telemetry.", "bolt.shield.fill", tealNS, tealCG),
    ]

    let boxW: CGFloat = 620
    let boxH: CGFloat = 530
    let gap: CGFloat = 65
    let startX: CGFloat = 200
    let boxY: CGFloat = 340

    for (i, c) in cards.enumerated() {
        let x = startX + CGFloat(i) * (boxW + gap)
        let box = CGRect(x: x, y: boxY, width: boxW, height: boxH)
        drawStepBox(ctx, rect: box)

        drawSymbol(c.icon, in: CGRect(x: x + 44, y: box.maxY - 140, width: 96, height: 96), color: c.accent)

        // Hero Stat
        drawText(c.stat, at: CGPoint(x: x + 44, y: box.midY + 25),
                 font: .systemFont(ofSize: 84, weight: .bold), color: c.accent)

        // Title + short readable body
        drawText(c.title, at: CGPoint(x: x + 44, y: boxY + 195),
                 font: .systemFont(ofSize: 40, weight: .bold), color: ink)
        drawText(c.sub, at: CGPoint(x: x + 44, y: boxY + 170),
                 font: .systemFont(ofSize: 30, weight: .medium), color: secondaryInk, maxWidth: boxW - 88)
    }

    let footerRect = CGRect(x: 200, y: 165, width: 2000, height: 98)
    drawPill(ctx, rect: footerRect, fill: CGColor(red: 0.12, green: 0.135, blue: 0.16, alpha: 1.0))
    drawTextCentered("Native Apple Silicon  ·  Daylight Paper & Night Titanium Themes  ·  Zero Third-Party Dependencies",
                     in: footerRect, font: .systemFont(ofSize: 32, weight: .semibold), color: .white)

    NSGraphicsContext.restoreGraphicsState()
    savePNG(ctx, "drrobot-speed-engine.png")
}

print("Infographics written to \(outDir)/")
