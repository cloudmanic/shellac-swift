//
// make-icon.swift
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//
// Draws the app icon at every size macOS needs and writes the asset catalog entry.
// Usage: swift scripts/make-icon.swift

import AppKit

let folder = URL(fileURLWithPath: "App/HerdrPlus/Assets.xcassets/AppIcon.appiconset")

/// Draws the icon on a square canvas of the given pixel size. All measures are fractions of
/// a 1024 grid so every size is the same picture.
func drawIcon(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let s = CGFloat(pixels) / 1024
    ctx.scaleBy(x: s, y: s)

    // The plate follows the macOS icon grid: 824 points wide, centered, with a soft shadow.
    let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: plate, cornerWidth: 186, cornerHeight: 186, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    ctx.addPath(shape)
    ctx.setFillColor(NSColor.black.cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    let colors = [NSColor(srgbRed: 0.17, green: 0.19, blue: 0.27, alpha: 1).cgColor, NSColor(srgbRed: 0.06, green: 0.07, blue: 0.10, alpha: 1).cgColor]
    let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // A faint top edge gives the plate a lit look.
    ctx.addPath(CGPath(roundedRect: plate.insetBy(dx: 3, dy: 3), cornerWidth: 183, cornerHeight: 183, transform: nil))
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.10).cgColor)
    ctx.setLineWidth(6)
    ctx.strokePath()
    ctx.restoreGState()

    // The prompt arrow.
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(74)
    ctx.setStrokeColor(NSColor.white.cgColor)
    ctx.move(to: CGPoint(x: 262, y: 660))
    ctx.addLine(to: CGPoint(x: 428, y: 512))
    ctx.addLine(to: CGPoint(x: 262, y: 364))
    ctx.strokePath()

    // The plus, in the accent color, where the cursor would be.
    ctx.setStrokeColor(NSColor(srgbRed: 0.33, green: 0.58, blue: 1.0, alpha: 1).cgColor)
    ctx.move(to: CGPoint(x: 590, y: 512)); ctx.addLine(to: CGPoint(x: 770, y: 512))
    ctx.move(to: CGPoint(x: 680, y: 602)); ctx.addLine(to: CGPoint(x: 680, y: 422))
    ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

var images: [[String: String]] = []
for (points, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    try drawIcon(pixels: points * scale).write(to: folder.appendingPathComponent(name))
    images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("Contents.json"))
print("wrote \(images.count) icons")
