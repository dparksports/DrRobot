// Renders the Dr Robot app icon (CoreGraphics) → Resources/AppIcon.icns
// A friendly robot face on a teal→indigo gradient, with a medical cross badge.
// Run: swift Scripts/make_icon.swift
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

func draw(_ size: Int) -> CGImage {
    let s = CGFloat(size)
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // Squircle background with a diagonal teal → indigo gradient.
    let inset = s * 0.055
    let tile = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    ctx.saveGState()
    ctx.addPath(rounded(tile, tile.width * 0.225))
    ctx.clip()
    let colors = [CGColor(red: 0.05, green: 0.62, blue: 0.60, alpha: 1),
                  CGColor(red: 0.25, green: 0.23, blue: 0.85, alpha: 1)] as CFArray
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: colors, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: tile.minX, y: tile.maxY),
                           end: CGPoint(x: tile.maxX, y: tile.minY), options: [])

    // Antenna
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.fillEllipse(in: CGRect(x: s * 0.475, y: s * 0.795, width: s * 0.05, height: s * 0.05))
    ctx.fill(CGRect(x: s * 0.4925, y: s * 0.66, width: s * 0.015, height: s * 0.16))

    // Head
    let head = CGRect(x: s * 0.22, y: s * 0.27, width: s * 0.56, height: s * 0.39)
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03,
                  color: CGColor(gray: 0, alpha: 0.22))
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.addPath(rounded(head, s * 0.10))
    ctx.fillPath()
    ctx.setShadow(offset: .zero, blur: 0, color: nil)

    // Eyes — gradient-colored, like the visor of a friendly robot
    let teal = CGColor(red: 0.05, green: 0.62, blue: 0.60, alpha: 1)
    ctx.setFillColor(teal)
    ctx.fillEllipse(in: CGRect(x: s * 0.315, y: s * 0.455, width: s * 0.085, height: s * 0.085))
    ctx.fillEllipse(in: CGRect(x: s * 0.600, y: s * 0.455, width: s * 0.085, height: s * 0.085))
    // Smile
    ctx.setStrokeColor(teal)
    ctx.setLineWidth(s * 0.022)
    ctx.setLineCap(.round)
    ctx.addArc(center: CGPoint(x: s * 0.5, y: s * 0.415), radius: s * 0.09,
               startAngle: .pi * 1.18, endAngle: .pi * 1.82, clockwise: false)
    ctx.strokePath()
    ctx.restoreGState()

    // Medical cross badge, bottom right
    let badgeR = s * 0.135
    let bx = s * 0.735, by = s * 0.255
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.008), blur: s * 0.02,
                  color: CGColor(gray: 0, alpha: 0.25))
    ctx.setFillColor(CGColor(gray: 1, alpha: 1))
    ctx.addPath(circle(bx, by, badgeR))
    ctx.fillPath()
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    ctx.setFillColor(CGColor(red: 0.90, green: 0.20, blue: 0.24, alpha: 1))
    let arm = badgeR * 0.30, long = badgeR * 0.66
    ctx.fill(CGRect(x: bx - arm / 2, y: by - long, width: arm, height: long * 2))
    ctx.fill(CGRect(x: bx - long, y: by - arm / 2, width: long * 2, height: arm))
    ctx.restoreGState()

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
