//
// make-icon.swift
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//
// Draws the app icon at every size macOS needs, and the one size iOS needs, and writes the
// asset catalog entries.
// Usage: swift scripts/make-icon.swift

import AppKit

let folder = URL(fileURLWithPath: "App/HerdrPlus/Assets.xcassets/AppIcon.appiconset")

/// Draws the icon on a square canvas of the given pixel size. All measures are fractions of
/// a 1024 grid so every size is the same picture. iOS cuts the corners itself and wants no
/// clear pixels, so with `fullBleed` the plate fills the whole square.
func drawIcon(pixels: Int, fullBleed: Bool = false) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let s = CGFloat(pixels) / 1024
    ctx.scaleBy(x: s, y: s)

    if fullBleed {
        let colors = [NSColor(srgbRed: 0.17, green: 0.19, blue: 0.27, alpha: 1).cgColor, NSColor(srgbRed: 0.06, green: 0.07, blue: 0.10, alpha: 1).cgColor]
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 1024), end: CGPoint(x: 512, y: 0), options: [])
        // The marks grow with the plate, about the middle of the canvas.
        ctx.translateBy(x: 512, y: 512)
        ctx.scaleBy(x: 1.2, y: 1.2)
        ctx.translateBy(x: -512, y: -512)
    }

    // The plate follows the macOS icon grid: 824 points wide, centered, with a soft shadow.
    let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: plate, cornerWidth: 186, cornerHeight: 186, transform: nil)
    if !fullBleed {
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
    }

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
    if fullBleed {
        // An iOS icon with an alpha channel is refused, so the picture is copied to one without.
        let opaque = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        opaque.draw(rep.cgImage!, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        let data = NSMutableData()
        let out = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(out, opaque.makeImage()!, nil)
        CGImageDestinationFinalize(out)
        return data as Data
    }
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

let mobile = URL(fileURLWithPath: "App/HerdrPlusMobile/Assets.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at: mobile, withIntermediateDirectories: true)
try drawIcon(pixels: 1024, fullBleed: true).write(to: mobile.appendingPathComponent("icon_1024.png"))
let mobileContents: [String: Any] = [
    "images": [["idiom": "universal", "platform": "ios", "size": "1024x1024", "filename": "icon_1024.png"]],
    "info": ["author": "xcode", "version": 1],
]
try JSONSerialization.data(withJSONObject: mobileContents, options: [.prettyPrinted, .sortedKeys]).write(to: mobile.appendingPathComponent("Contents.json"))
try JSONSerialization.data(withJSONObject: ["info": ["author": "xcode", "version": 1]], options: [.prettyPrinted, .sortedKeys])
    .write(to: mobile.deletingLastPathComponent().appendingPathComponent("Contents.json"))
print("wrote the iOS icon")
