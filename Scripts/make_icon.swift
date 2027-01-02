// Renders the Dr Robot app icon (CoreGraphics) → Resources/AppIcon.icns
// Apple-style layered squircle featuring a friendly robot doctor with a
// dark-glass visor, doctor's head mirror, and draped stethoscope.
// Run: swift Scripts/make_icon.swift && iconutil -c icns Resources/icon.iconset -o Resources/AppIcon.icns
import Foundation
import CoreGraphics
import AppKit
import ImageIO
import UniformTypeIdentifiers

let outDir = "Resources/icon.iconset"
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func circle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r), transform: nil)
}

func linearGradient(_ colors: [(CGFloat, CGFloat, CGFloat, CGFloat)], locations: [CGFloat]) -> CGGradient {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let cgColors = colors.map { CGColor(red: $0.0, green: $0.1, blue: $0.2, alpha: $0.3) } as CFArray
    return CGGradient(colorsSpace: space, colors: cgColors, locations: locations)!
}

func draw(_ size: Int) -> CGImage {
    let s = CGFloat(size)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // 1. macOS squircle tile with drop shadow
    let inset = s * 0.055
    let tile = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let tileRadius = tile.width * 0.225
    let tilePath = rounded(tile, tileRadius)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.015), blur: s * 0.032,
                  color: CGColor(gray: 0, alpha: 0.28))
    ctx.setFillColor(CGColor(red: 0.06, green: 0.35, blue: 0.55, alpha: 1))
    ctx.addPath(tilePath)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle for all interior artwork
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()

    // Deep medical teal → sapphire → indigo background gradient
    let bgGrad = linearGradient([
        (0.05, 0.68, 0.64, 1.0),
        (0.11, 0.45, 0.74, 1.0),
        (0.22, 0.22, 0.68, 1.0)
    ], locations: [0.0, 0.52, 1.0])
    ctx.drawLinearGradient(bgGrad,
                           start: CGPoint(x: tile.minX, y: tile.maxY),
                           end: CGPoint(x: tile.maxX, y: tile.minY),
                           options: [])

    // Subtle top-left studio glow
    let glowGrad = linearGradient([
        (1.0, 1.0, 1.0, 0.22),
        (1.0, 1.0, 1.0, 0.0)
    ], locations: [0.0, 1.0])
    ctx.drawRadialGradient(glowGrad,
                           startCenter: CGPoint(x: s * 0.30, y: s * 0.80), startRadius: 0,
                           endCenter: CGPoint(x: s * 0.30, y: s * 0.80), endRadius: s * 0.55,
                           options: [])

    // 2. Robot shoulders / white lab-coat torso at bottom of tile
    let torsoRect = CGRect(x: s * 0.17, y: s * 0.01, width: s * 0.66, height: s * 0.33)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: s * 0.008), blur: s * 0.03,
                  color: CGColor(gray: 0, alpha: 0.22))
    ctx.addPath(rounded(torsoRect, s * 0.16))
    ctx.clip()
    let coatGrad = linearGradient([
        (0.98, 0.99, 1.0, 1.0),
        (0.86, 0.90, 0.94, 1.0)
    ], locations: [0.0, 1.0])
    ctx.drawLinearGradient(coatGrad,
                           start: CGPoint(x: s * 0.5, y: torsoRect.maxY),
                           end: CGPoint(x: s * 0.5, y: torsoRect.minY),
                           options: [])
    ctx.restoreGState()

    // Subtle V-neck scrub collar under the coat
    let collarPath = CGMutablePath()
    collarPath.move(to: CGPoint(x: s * 0.37, y: s * 0.34))
    collarPath.addLine(to: CGPoint(x: s * 0.50, y: s * 0.20))
    collarPath.addLine(to: CGPoint(x: s * 0.63, y: s * 0.34))
    collarPath.closeSubpath()
    ctx.setFillColor(CGColor(red: 0.07, green: 0.52, blue: 0.56, alpha: 1))
    ctx.addPath(collarPath)
    ctx.fillPath()

    // Neck connector
    let neckRect = CGRect(x: s * 0.43, y: s * 0.31, width: s * 0.14, height: s * 0.08)
    ctx.setFillColor(CGColor(red: 0.68, green: 0.74, blue: 0.80, alpha: 1))
    ctx.fill(neckRect)

    // 3. Stethoscope draped around neck & shoulders
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.010), blur: s * 0.022,
                  color: CGColor(gray: 0, alpha: 0.26))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    // Clean U-shaped tubing around the collar
    let tubePath = CGMutablePath()
    tubePath.move(to: CGPoint(x: s * 0.39, y: s * 0.35))
    tubePath.addCurve(to: CGPoint(x: s * 0.36, y: s * 0.165),
                      control1: CGPoint(x: s * 0.34, y: s * 0.30),
                      control2: CGPoint(x: s * 0.33, y: s * 0.21))
    tubePath.addCurve(to: CGPoint(x: s * 0.50, y: s * 0.135),
                      control1: CGPoint(x: s * 0.39, y: s * 0.135),
                      control2: CGPoint(x: s * 0.45, y: s * 0.135))
    tubePath.addCurve(to: CGPoint(x: s * 0.64, y: s * 0.165),
                      control1: CGPoint(x: s * 0.55, y: s * 0.135),
                      control2: CGPoint(x: s * 0.61, y: s * 0.135))
    tubePath.addCurve(to: CGPoint(x: s * 0.61, y: s * 0.35),
                      control1: CGPoint(x: s * 0.67, y: s * 0.21),
                      control2: CGPoint(x: s * 0.66, y: s * 0.30))

    // Short stem from right side of loop to chest piece
    let stemPath = CGMutablePath()
    stemPath.move(to: CGPoint(x: s * 0.625, y: s * 0.16))
    stemPath.addLine(to: CGPoint(x: s * 0.68, y: s * 0.175))

    ctx.setStrokeColor(CGColor(red: 0.14, green: 0.19, blue: 0.26, alpha: 1))
    ctx.setLineWidth(s * 0.034)
    ctx.addPath(tubePath)
    ctx.strokePath()
    ctx.addPath(stemPath)
    ctx.strokePath()
    ctx.restoreGState()

    // Subtle specular highlight along stethoscope tubing
    ctx.saveGState()
    ctx.setStrokeColor(CGColor(red: 0.40, green: 0.52, blue: 0.64, alpha: 0.45))
    ctx.setLineWidth(s * 0.009)
    ctx.setLineCap(.round)
    ctx.addPath(tubePath)
    ctx.strokePath()
    ctx.restoreGState()

    // Stethoscope metallic chest piece (diaphragm) on right-center of chest
    let cx = s * 0.695, cy = s * 0.185, cr = s * 0.066
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.008), blur: s * 0.018,
                  color: CGColor(gray: 0, alpha: 0.30))
    ctx.addPath(circle(cx, cy, cr))
    ctx.clip()
    let metalGrad = linearGradient([
        (0.95, 0.97, 0.99, 1.0),
        (0.62, 0.68, 0.75, 1.0)
    ], locations: [0.0, 1.0])
    ctx.drawLinearGradient(metalGrad,
                           start: CGPoint(x: cx - cr, y: cy + cr),
                           end: CGPoint(x: cx + cr, y: cy - cr),
                           options: [])
    ctx.restoreGState()

    // Inner teal-slate diaphragm face
    ctx.setFillColor(CGColor(red: 0.08, green: 0.55, blue: 0.58, alpha: 1))
    ctx.addPath(circle(cx, cy, cr * 0.62))
    ctx.fillPath()
    // Specular dot on diaphragm
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.45))
    ctx.addPath(circle(cx - cr * 0.20, cy + cr * 0.20, cr * 0.16))
    ctx.fillPath()

    // 4. Robot ear pods (left & right)
    let leftEar = CGRect(x: s * 0.175, y: s * 0.48, width: s * 0.06, height: s * 0.14)
    let rightEar = CGRect(x: s * 0.765, y: s * 0.48, width: s * 0.06, height: s * 0.14)
    for ear in [leftEar, rightEar] {
        ctx.setFillColor(CGColor(red: 0.74, green: 0.80, blue: 0.86, alpha: 1))
        ctx.addPath(rounded(ear, s * 0.025))
        ctx.fillPath()
    }

    // 5. Antenna
    ctx.setFillColor(CGColor(red: 0.84, green: 0.88, blue: 0.93, alpha: 1))
    ctx.fill(CGRect(x: s * 0.491, y: s * 0.73, width: s * 0.018, height: s * 0.10))
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.025, color: CGColor(red: 0.30, green: 0.95, blue: 0.88, alpha: 0.85))
    ctx.setFillColor(CGColor(red: 0.45, green: 0.96, blue: 0.88, alpha: 1))
    ctx.addPath(circle(s * 0.50, s * 0.855, s * 0.032))
    ctx.fillPath()
    ctx.restoreGState()

    // 6. Robot Head (pearl ceramic gradient + shadow)
    let head = CGRect(x: s * 0.22, y: s * 0.365, width: s * 0.56, height: s * 0.385)
    let headPath = rounded(head, s * 0.115)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.015), blur: s * 0.035,
                  color: CGColor(gray: 0, alpha: 0.26))
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.addPath(headPath)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(headPath)
    ctx.clip()
    let headGrad = linearGradient([
        (1.0, 1.0, 1.0, 1.0),
        (0.90, 0.93, 0.97, 1.0)
    ], locations: [0.0, 1.0])
    ctx.drawLinearGradient(headGrad,
                           start: CGPoint(x: s * 0.5, y: head.maxY),
                           end: CGPoint(x: s * 0.5, y: head.minY),
                           options: [])

    // Subtle doctor's headband strap across top of forehead
    ctx.setFillColor(CGColor(red: 0.78, green: 0.83, blue: 0.89, alpha: 1))
    ctx.fill(CGRect(x: head.minX, y: s * 0.665, width: head.width, height: s * 0.032))
    ctx.restoreGState()

    // Doctor's reflector head mirror on forehead
    let mx = s * 0.50, my = s * 0.682, mr = s * 0.056
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.005), blur: s * 0.014,
                  color: CGColor(gray: 0, alpha: 0.22))
    ctx.setFillColor(CGColor(red: 0.82, green: 0.87, blue: 0.92, alpha: 1))
    ctx.addPath(circle(mx, my, mr))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(circle(mx, my, mr * 0.80))
    ctx.clip()
    let mirrorGrad = linearGradient([
        (0.98, 0.99, 1.0, 1.0),
        (0.66, 0.76, 0.86, 1.0)
    ], locations: [0.0, 1.0])
    ctx.drawLinearGradient(mirrorGrad,
                           start: CGPoint(x: mx - mr, y: my + mr),
                           end: CGPoint(x: mx + mr, y: my - mr),
                           options: [])
    ctx.restoreGState()
    // Center hole of doctor's head mirror
    ctx.setFillColor(CGColor(red: 0.16, green: 0.22, blue: 0.30, alpha: 1))
    ctx.addPath(circle(mx, my, mr * 0.20))
    ctx.fillPath()

    // 7. Dark-glass visor
    let visor = CGRect(x: s * 0.275, y: s * 0.415, width: s * 0.45, height: s * 0.21)
    let visorPath = rounded(visor, s * 0.065)
    ctx.saveGState()
    ctx.addPath(visorPath)
    ctx.clip()
    let visorGrad = linearGradient([
        (0.11, 0.16, 0.24, 1.0),
        (0.06, 0.09, 0.15, 1.0)
    ], locations: [0.0, 1.0])
    ctx.drawLinearGradient(visorGrad,
                           start: CGPoint(x: s * 0.5, y: visor.maxY),
                           end: CGPoint(x: s * 0.5, y: visor.minY),
                           options: [])
    // Soft top glass sheen
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.08))
    ctx.fill(CGRect(x: visor.minX, y: visor.midY + s * 0.015, width: visor.width, height: visor.height * 0.5))
    ctx.restoreGState()

    // Glowing cyan/mint eyes inside visor
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.022, color: CGColor(red: 0.25, green: 0.95, blue: 0.88, alpha: 0.80))
    ctx.setFillColor(CGColor(red: 0.38, green: 0.96, blue: 0.88, alpha: 1))
    ctx.addPath(circle(s * 0.39, s * 0.535, s * 0.036))
    ctx.fillPath()
    ctx.addPath(circle(s * 0.61, s * 0.535, s * 0.036))
    ctx.fillPath()

    // Friendly glowing smile inside visor
    ctx.setStrokeColor(CGColor(red: 0.38, green: 0.96, blue: 0.88, alpha: 1))
    ctx.setLineWidth(s * 0.020)
    ctx.setLineCap(.round)
    ctx.addArc(center: CGPoint(x: s * 0.50, y: s * 0.495), radius: s * 0.062,
               startAngle: .pi * 1.18, endAngle: .pi * 1.82, clockwise: false)
    ctx.strokePath()
    ctx.restoreGState()

    // 8. Small medical cross badge on left lapel of lab coat (clear of stethoscope)
    let bx = s * 0.265, by = s * 0.185, br = s * 0.052
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.004), blur: s * 0.012,
                  color: CGColor(gray: 0, alpha: 0.20))
    ctx.setFillColor(CGColor(red: 0.92, green: 0.22, blue: 0.25, alpha: 1))
    ctx.addPath(circle(bx, by, br))
    ctx.fillPath()
    ctx.restoreGState()
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    let arm = br * 0.32, long = br * 0.62
    ctx.fill(CGRect(x: bx - arm / 2, y: by - long, width: arm, height: long * 2))
    ctx.fill(CGRect(x: bx - long, y: by - arm / 2, width: long * 2, height: arm))

    // Hairline inner bevel around squircle
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
    ctx.setLineWidth(max(1.0, s * 0.005))
    ctx.addPath(tilePath)
    ctx.strokePath()

    ctx.restoreGState() // end squircle clip
    return ctx.makeImage()!
}

func write(_ image: CGImage, _ name: String) {
    let url = URL(fileURLWithPath: outDir + "/" + name)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fatalError("could not write \(url.path)")
    }
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

write(draw(16), "icon_16x16.png")
write(draw(32), "icon_16x16@2x.png")
write(draw(32), "icon_32x32.png")
write(draw(64), "icon_32x32@2x.png")
write(draw(128), "icon_128x128.png")
write(draw(256), "icon_128x128@2x.png")
write(draw(256), "icon_256x256.png")
write(draw(512), "icon_256x256@2x.png")
write(draw(512), "icon_512x512.png")
write(draw(1024), "icon_512x512@2x.png")
print("icon set written to \(outDir)")
