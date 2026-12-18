//
// TerminalPictures.swift
// Shellac
//
// Created on 2026-12-18.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import CoreGraphics
import Foundation
import ImageIO

/// One picture a program sent with the Kitty graphics protocol.
public struct TerminalPicture: Sendable, Equatable {
    /// The picture's id, which the program also puts in the color of its placeholder cells.
    public let id: UInt32
    /// The protocol's `f`: 100 is a PNG file, 32 is RGBA pixels and 24 is RGB pixels.
    public let format: Int
    /// The width in pixels (`s`). Only pixel formats need it.
    public let width: Int
    /// The height in pixels (`v`). Only pixel formats need it.
    public let height: Int
    /// True when the bytes are zlib-compressed (`o=z`).
    public let compressed: Bool
    /// The picture's bytes, as the program sent them once the base64 is undone.
    public let data: Data

    /// Makes the picture into an image, or nil when its bytes do not make one.
    public func makeImage() -> CGImage? {
        guard let bytes = compressed ? Self.inflate(data) : data else { return nil }
        switch format {
        case 100:
            guard let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        case 32, 24:
            return Self.pixelImage(bytes, width: width, height: height, channels: format / 8)
        default:
            return nil
        }
    }

    /// Builds an image from raw RGBA or RGB pixels, row by row from the top.
    private static func pixelImage(_ bytes: Data, width: Int, height: Int, channels: Int) -> CGImage? {
        guard width > 0, height > 0, bytes.count >= width * height * channels,
              let provider = CGDataProvider(data: bytes as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        // Kitty's RGBA is straight alpha, which is what "last" means here.
        let alpha: CGImageAlphaInfo = channels == 4 ? .last : .none
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: channels * 8,
            bytesPerRow: width * channels, space: space, bitmapInfo: CGBitmapInfo(rawValue: alpha.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Undoes zlib compression. Apple's zlib reader takes the bare deflate stream, so the
    /// two-byte zlib header is skipped.
    private static func inflate(_ data: Data) -> Data? {
        guard data.count > 2 else { return nil }
        return try? (data.dropFirst(2) as NSData).decompressed(using: .zlib) as Data
    }
}

/// Keeps the pictures a program draws in a terminal with the Kitty graphics protocol, read
/// from the bytes Core streams to the app.
///
/// Core passes a picture to the viewers once, as the program sends it, and its repaint after
/// an attach leaves pictures out. So the app keeps them here: to draw them again after a
/// reattach, and to show one large when it is clicked. Use one from a single thread.
public final class TerminalPictures {
    /// The character a program writes in each cell a picture covers.
    public static let placeholderScalar: UInt32 = 0x10EEEE

    /// A kept picture, the placements that show it, and when it came.
    private struct Entry {
        var picture: TerminalPicture
        /// The control keys of each virtual placement, without the action and id.
        var placements: [[(String, String)]]
        var order: Int
    }

    /// A picture that is still arriving in chunks.
    private struct Pending {
        var id: UInt32
        var keys: [String: String]
        var base64: [UInt8]
        var placement: [(String, String)]?
    }

    /// Where the reader is in the escape sequences of the stream.
    private enum ScanState {
        case ground, escape, apc, command, commandEscape
    }

    /// The most picture bytes kept for one terminal. The oldest pictures go first.
    private let limitBytes: Int
    /// The largest single command kept. Programs send pictures in chunks far smaller than this.
    private let commandLimit = 16 * 1024 * 1024
    private var entries: [UInt32: Entry] = [:]
    private var pending: Pending?
    private var nextOrder = 0
    private var state = ScanState.ground
    private var command: [UInt8] = []
    /// True while the command being read is too large to keep.
    private var dropping = false

    /// Makes an empty store that keeps at most `limitBytes` of pictures.
    public init(limitBytes: Int = 48 * 1024 * 1024) {
        self.limitBytes = limitBytes
    }

    /// True when no picture is kept.
    public var isEmpty: Bool { entries.isEmpty }

    /// Forgets every picture, for when the pane shows another terminal.
    public func removeAll() {
        entries.removeAll()
        pending = nil
    }

    /// The picture a placeholder cell names. A placeholder's color holds the low three bytes
    /// of the id, and the top byte is often left out, so a match on those three is accepted.
    public func picture(placeholderID id: UInt32) -> TerminalPicture? {
        if let entry = entries[id] { return entry.picture }
        let low = id & 0xFF_FFFF
        return entries.values.filter { $0.picture.id & 0xFF_FFFF == low }.max { $0.order < $1.order }?.picture
    }

    // MARK: - Reading the stream

    /// Reads the next bytes of the terminal's output. A command may be split across calls.
    public func feed(_ data: Data) {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            scan(UnsafeBufferPointer(start: base, count: raw.count))
        }
    }

    /// Walks the bytes, jumping straight to the next escape outside a command, since a
    /// picture command is rare next to the text around it.
    private func scan(_ bytes: UnsafeBufferPointer<UInt8>) {
        var i = 0
        let count = bytes.count
        while i < count {
            switch state {
            case .ground:
                guard let found = Self.nextEscape(bytes, from: i) else { return }
                state = .escape
                i = found + 1
            case .escape:
                let byte = bytes[i]
                state = byte == 0x5F ? .apc : (byte == 0x1B ? .escape : .ground)
                i += 1
            case .apc:
                // Only an APC that starts with "G" is a graphics command.
                if bytes[i] == 0x47 {
                    state = .command
                    command.removeAll(keepingCapacity: true)
                    dropping = false
                    i += 1
                } else {
                    state = .ground
                }
            case .command:
                let end = Self.nextEscape(bytes, from: i) ?? count
                if !dropping {
                    if command.count + (end - i) > commandLimit {
                        dropping = true
                        command.removeAll()
                    } else {
                        command.append(contentsOf: UnsafeBufferPointer(rebasing: bytes[i..<end]))
                    }
                }
                if end < count { state = .commandEscape }
                i = end + 1
            case .commandEscape:
                // ESC \ ends the command; anything else after ESC cuts it short.
                if bytes[i] == 0x5C {
                    if !dropping { handle(command) }
                    state = .ground
                    i += 1
                } else {
                    state = .escape
                }
                command.removeAll(keepingCapacity: command.count < 64 * 1024)
            }
        }
    }

    /// The index of the next ESC byte at or after `from`, or nil when there is none.
    private static func nextEscape(_ bytes: UnsafeBufferPointer<UInt8>, from: Int) -> Int? {
        guard from < bytes.count, let base = bytes.baseAddress else { return nil }
        guard let hit = memchr(base + from, 0x1B, bytes.count - from) else { return nil }
        return base.distance(to: hit.assumingMemoryBound(to: UInt8.self))
    }

    // MARK: - Commands

    /// Acts on one complete graphics command: keeps a picture, notes where it is shown, or
    /// forgets pictures the program deleted.
    private func handle(_ body: [UInt8]) {
        let split = body.firstIndex(of: 0x3B)
        let keys = Self.parseKeys(split.map { body[..<$0] } ?? body[...])
        let payload = split.map { body[($0 + 1)...] } ?? []

        // Later chunks of a picture carry only "m" and maybe "q".
        if var waiting = pending, keys.keys.allSatisfy({ $0 == "m" || $0 == "q" }) {
            waiting.base64.append(contentsOf: payload)
            if keys["m"] == "1" { pending = waiting } else { pending = nil; finish(waiting) }
            return
        }
        pending = nil

        switch keys["a"] ?? "t" {
        case "t", "T":
            // A picture sent by file or shared memory is only readable on its own machine.
            guard (keys["t"] ?? "d") == "d", let id = keys["i"].flatMap(UInt32.init), id != 0 else { return }
            let virtual = keys["a"] == "T" && keys["U"] == "1"
            let start = Pending(id: id, keys: keys, base64: Array(payload), placement: virtual ? Self.placementKeys(keys) : nil)
            if keys["m"] == "1" { pending = start } else { finish(start) }
        case "p":
            guard keys["U"] == "1", let id = keys["i"].flatMap(UInt32.init), var entry = entries[id] else { return }
            let placement = Self.placementKeys(keys)
            let number = keys["p"] ?? "0"
            entry.placements.removeAll { Self.value("p", in: $0) ?? "0" == number }
            entry.placements.append(placement)
            entries[id] = entry
        case "d":
            // A lowercase delete removes only placements and keeps the picture, so the
            // program can show it again by id; uppercase removes the picture too.
            let id = keys["i"].flatMap(UInt32.init)
            switch keys["d"] ?? "a" {
            case "a":
                for key in entries.keys { entries[key]?.placements.removeAll() }
            case "A":
                entries.removeAll()
            case "i":
                guard let id else { return }
                if let number = keys["p"] {
                    entries[id]?.placements.removeAll { Self.value("p", in: $0) ?? "0" == number }
                } else {
                    entries[id]?.placements.removeAll()
                }
            case "I":
                if let id { entries.removeValue(forKey: id) }
            default:
                break
            }
        default:
            break
        }
    }

    /// Keeps a picture whose last chunk has arrived, then drops the oldest pictures past
    /// the limit. A picture sent again under the same id replaces the old one.
    private func finish(_ done: Pending) {
        guard let data = Data(base64Encoded: Data(done.base64), options: .ignoreUnknownCharacters), !data.isEmpty else { return }
        let picture = TerminalPicture(
            id: done.id,
            format: done.keys["f"].flatMap(Int.init) ?? 32,
            width: done.keys["s"].flatMap(Int.init) ?? 0,
            height: done.keys["v"].flatMap(Int.init) ?? 0,
            compressed: done.keys["o"] == "z",
            data: data)
        entries[done.id] = Entry(picture: picture, placements: done.placement.map { [$0] } ?? [], order: nextOrder)
        nextOrder += 1
        var total = entries.values.reduce(0) { $0 + $1.picture.data.count }
        while total > limitBytes, entries.count > 1,
              let oldest = entries.values.min(by: { $0.order < $1.order }) {
            total -= oldest.picture.data.count
            entries.removeValue(forKey: oldest.picture.id)
        }
    }

    /// Reads "k=v,k=v" control keys.
    private static func parseKeys(_ bytes: ArraySlice<UInt8>) -> [String: String] {
        var keys: [String: String] = [:]
        for pair in bytes.split(separator: 0x2C) {
            guard let equals = pair.firstIndex(of: 0x3D) else { continue }
            let key = String(decoding: pair[..<equals], as: UTF8.self)
            keys[key] = String(decoding: pair[(equals + 1)...], as: UTF8.self)
        }
        return keys
    }

    /// The keys of a virtual placement worth sending again: its number, its size in cells
    /// and the part of the picture it shows.
    private static func placementKeys(_ keys: [String: String]) -> [(String, String)] {
        ["p", "c", "r", "x", "y", "w", "h", "z", "C"].compactMap { key in keys[key].map { (key, $0) } }
    }

    /// The value of one key in a list of placement keys.
    private static func value(_ key: String, in pairs: [(String, String)]) -> String? {
        pairs.first { $0.0 == key }?.1
    }

    // MARK: - Drawing again

    /// The commands that make the terminal view hold every kept picture and placement again,
    /// for after the view was cleared for Core's repaint. Each asks for no answer, so nothing
    /// reaches the program.
    public func replay() -> Data {
        var out = Data()
        for entry in entries.values.sorted(by: { $0.order < $1.order }) {
            let picture = entry.picture
            var head = "a=t,t=d,f=\(picture.format),i=\(picture.id),q=2"
            if picture.width > 0 { head += ",s=\(picture.width)" }
            if picture.height > 0 { head += ",v=\(picture.height)" }
            if picture.compressed { head += ",o=z" }
            // The protocol sends a picture in chunks of at most 4096 base64 bytes.
            let base64 = Array(picture.data.base64EncodedString().utf8)
            var start = 0
            repeat {
                let end = min(start + 4096, base64.count)
                let more = end < base64.count ? 1 : 0
                let keys = start == 0 ? "\(head),m=\(more)" : "m=\(more),q=2"
                out.append(contentsOf: Array("\u{1B}_G\(keys);".utf8) + base64[start..<end] + [0x1B, 0x5C])
                start = end
            } while start < base64.count
            for placement in entry.placements {
                let keys = (["a=p", "U=1", "i=\(picture.id)", "q=2"] + placement.map { "\($0.0)=\($0.1)" }).joined(separator: ",")
                out.append(contentsOf: Array("\u{1B}_G\(keys)\u{1B}\\".utf8))
            }
        }
        return out
    }
}
