//
// PastedPictures.swift
// Shellac
//
// Created on 2026-12-21.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Keeps the full-size pictures pasted into one terminal. An agent draws only a small copy
/// of a picture, so a click on that copy shows the kept original instead.
final class PastedPictures {
    /// One kept picture: its file bytes, and a tiny grey copy to compare drawn pictures with.
    private struct Entry {
        var data: Data
        var aspect: CGFloat
        var print: [UInt8]
    }

    /// The width and height of the grey copy, in pixels.
    private static let side = 32
    /// The most pictures kept. The oldest go first.
    private static let limit = 12
    /// The largest picture file kept, in bytes.
    private static let largest = 32 * 1024 * 1024
    /// The largest average difference, out of 255, at which a drawn picture still counts as
    /// a copy of a kept one. A copy differs by a step or two; near-twins, such as two versions
    /// of one icon, differ by five or more.
    private static let tolerance = 4
    /// The same limit for a file that the text beside the drawn picture names. The name already
    /// points to the right file, so a rougher copy is enough; other pictures differ by far more.
    private static let namedTolerance = 8

    private var entries: [Entry] = []

    /// Keeps a pasted picture. Bytes that do not make a picture are ignored.
    func add(_ data: Data) {
        guard data.count <= Self.largest, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let small = Self.image(source, maxSide: 512), let print = Self.print(small) else { return }
        entries.append(Entry(data: data, aspect: CGFloat(small.width) / CGFloat(small.height), print: print))
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
    }

    /// Keeps the picture in a file, when the file is a picture.
    func add(contentsOf url: URL) {
        guard let values = try? url.resourceValues(forKeys: [.contentTypeKey, .fileSizeKey]),
              values.contentType?.conforms(to: .image) == true, let size = values.fileSize, size <= Self.largest,
              let data = try? Data(contentsOf: url) else { return }
        add(data)
    }

    /// Forgets every picture, for when the pane shows another terminal.
    func removeAll() {
        entries.removeAll()
    }

    /// The kept picture that a drawn picture is a copy of, at full size, or nil when none is.
    /// The newest match wins, so a picture pasted twice shows its latest copy.
    func original(of drawn: CGImage) -> CGImage? { original(of: drawn, tolerance: Self.tolerance) }

    /// The best kept match for a drawn picture that differs by no more than `tolerance`.
    private func original(of drawn: CGImage, tolerance: Int) -> CGImage? {
        guard drawn.height > 0, let print = Self.print(drawn) else { return nil }
        let aspect = CGFloat(drawn.width) / CGFloat(drawn.height)
        // A small copy rounds its sides to whole pixels, so the shapes match only roughly.
        let best = entries.reversed()
            .filter { abs($0.aspect - aspect) / aspect < 0.04 }
            .map { ($0, Self.difference($0.print, print)) }
            .min { $0.1 < $1.1 }
        guard let (entry, difference) = best, difference <= tolerance,
              let source = CGImageSourceCreateWithData(entry.data as CFData, nil) else { return nil }
        return Self.image(source, maxSide: nil)
    }

    /// The picture in a file's bytes at full size, when `drawn` is a copy of it, or nil.
    static func fullSize(_ data: Data, ifCopiedTo drawn: CGImage) -> CGImage? {
        let one = PastedPictures()
        one.add(data)
        return one.original(of: drawn, tolerance: namedTolerance)
    }

    /// Reads the first picture in a file, turned upright, and scaled down to `maxSide` when given.
    private static func image(_ source: CGImageSource, maxSide: Int?) -> CGImage? {
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        if let maxSide {
            options[kCGImageSourceThumbnailMaxPixelSize] = maxSide
        } else if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int {
            // Without a size the reader makes a small thumbnail, so the full size is asked for.
            options[kCGImageSourceThumbnailMaxPixelSize] = max(width, height)
        }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The picture squeezed into a small square of grey levels, which a scaled copy of the same
    /// picture squeezes to almost the same values. See-through parts count as black.
    ///
    /// Each level is the true average of the area it covers. The system's own scaling skips
    /// pixels when it shrinks a lot, and fine detail then gives a copy quite other levels.
    private static func print(_ image: CGImage) -> [UInt8]? {
        let width = image.width, height = image.height
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        let columns = shares(of: width), rows = shares(of: height)
        var levels = [Float](repeating: 0, count: side * side)
        pixels.withUnsafeBufferPointer { pixels in
            for row in 0..<side {
                for (y, down) in rows[row] {
                    for column in 0..<side {
                        var sum: Float = 0
                        for (x, across) in columns[column] { sum += Float(pixels[y * width + x]) * across }
                        levels[row * side + column] += sum * down
                    }
                }
            }
        }
        return levels.map { UInt8(min(255, max(0, $0.rounded()))) }
    }

    /// For each step along one side of the grey copy, the pixels it covers and the share of the
    /// step each one fills. The shares of a step add up to one.
    private static func shares(of length: Int) -> [[(Int, Float)]] {
        let step = Double(length) / Double(side)
        return (0..<side).map { index in
            let from = Double(index) * step, to = from + step
            return (Int(from)..<min(length, Int(to.rounded(.up)))).map { pixel in
                (pixel, Float((min(to, Double(pixel + 1)) - max(from, Double(pixel))) / step))
            }
        }
    }

    /// The average difference between two grey copies, out of 255.
    private static func difference(_ a: [UInt8], _ b: [UInt8]) -> Int {
        guard a.count == b.count, !a.isEmpty else { return .max }
        let total = zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        return total / a.count
    }
}
