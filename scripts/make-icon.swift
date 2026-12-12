//
// make-icon.swift
// Shellac
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//
// Makes the app icon at every size macOS needs, and the one size iOS needs, from the icon
// art in design/icon.png, and writes the asset catalog entries.
// Usage: swift scripts/make-icon.swift

import AppKit

let folder = URL(fileURLWithPath: "App/Shellac/Assets.xcassets/AppIcon.appiconset")
let source = URL(fileURLWithPath: "design/icon.png")
guard let art = NSImage(contentsOf: source)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fatalError("cannot read \(source.path)")
}

/// Draws the icon on a square canvas of the given pixel size. All measures are fractions of
/// a 1024 grid so every size is the same picture. iOS cuts the corners itself and wants no
/// clear pixels, so with `fullBleed` the art fills the whole square.
func drawIcon(pixels: Int, fullBleed: Bool = false) -> Data {
    if fullBleed {
        // An iOS icon with an alpha channel is refused, so the art is drawn on a canvas without one.
        let opaque = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        opaque.interpolationQuality = .high
        opaque.draw(art, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        let data = NSMutableData()
        let out = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(out, opaque.makeImage()!, nil)
        CGImageDestinationFinalize(out)
        return data as Data
    }

    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.interpolationQuality = .high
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
    ctx.draw(art, in: plate)
    // A faint light edge gives the plate the look of a coated panel.
    ctx.addPath(CGPath(roundedRect: plate.insetBy(dx: 3, dy: 3), cornerWidth: 183, cornerHeight: 183, transform: nil))
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.18).cgColor)
    ctx.setLineWidth(6)
    ctx.strokePath()
    ctx.restoreGState()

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

let mobile = URL(fileURLWithPath: "App/ShellacMobile/Assets.xcassets/AppIcon.appiconset")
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

// The download page shows the Mac icon.
try drawIcon(pixels: 512).write(to: URL(fileURLWithPath: "site/icon.png"))
print("wrote the site icon")
