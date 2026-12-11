//
// Frame.swift
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// The kinds of frame Core's framed mode carries. The raw values are fixed by the protocol.
public enum FrameKind: UInt8, Sendable {
    case data = 0
    case credit = 1
    case close = 2
    case resize = 3
    case focus = 4
    case facts = 5
    case automaticInput = 6
    case sizeControl = 7
}

/// One framed-mode message: `[channel u32 LE][kind u8][len u32 LE][payload]`.
public struct Frame: Equatable, Sendable {
    public var channel: UInt32
    /// Kept raw so an unknown kind from a newer Core is skipped instead of breaking the stream.
    public var kindRaw: UInt8
    public var payload: Data

    /// The largest payload Core accepts or sends.
    public static let maxPayload = 16 * 1024 * 1024
    /// Bytes before the payload.
    public static let headerSize = 9

    /// Builds a frame of a known kind.
    public init(channel: UInt32, kind: FrameKind, payload: Data = Data()) {
        self.channel = channel
        self.kindRaw = kind.rawValue
        self.payload = payload
    }

    /// Builds a frame from wire values, including kinds this client does not know.
    public init(channel: UInt32, kindRaw: UInt8, payload: Data) {
        self.channel = channel
        self.kindRaw = kindRaw
        self.payload = payload
    }

    /// The kind, or nil when a newer Core sent one we do not know.
    public var kind: FrameKind? { FrameKind(rawValue: kindRaw) }

    /// Serializes the frame for the wire.
    public func encoded() -> Data {
        var out = Data(capacity: Frame.headerSize + payload.count)
        out.appendLE(channel)
        out.append(kindRaw)
        out.appendLE(UInt32(payload.count))
        out.append(payload)
        return out
    }

    /// A CREDIT frame telling Core we consumed `bytes` of a stream.
    public static func credit(channel: UInt32, bytes: UInt32) -> Frame {
        var p = Data()
        p.appendLE(bytes)
        return Frame(channel: channel, kind: .credit, payload: p)
    }

    /// A RESIZE frame asking Core to set the terminal grid.
    public static func resize(channel: UInt32, cols: UInt16, rows: UInt16) -> Frame {
        var p = Data()
        p.appendLE(cols)
        p.appendLE(rows)
        return Frame(channel: channel, kind: .resize, payload: p)
    }

    /// A FOCUS frame: whether this viewer has keyboard focus.
    public static func focus(channel: UInt32, focused: Bool) -> Frame {
        Frame(channel: channel, kind: .focus, payload: Data([focused ? 1 : 0]))
    }

    /// Reads a cols/rows pair out of a RESIZE or SIZE_CONTROL payload.
    public func gridSize() -> (cols: Int, rows: Int)? {
        guard payload.count >= 4 else { return nil }
        let b = [UInt8](payload.prefix(4))
        return (Int(UInt16(b[0]) | UInt16(b[1]) << 8), Int(UInt16(b[2]) | UInt16(b[3]) << 8))
    }
}

/// Raised when the byte stream cannot be a valid frame stream; the connection must be dropped.
public enum FrameError: Error, Equatable {
    case payloadTooLarge(Int)
}

/// Turns an arbitrary chunked byte stream back into whole frames.
public struct FrameParser {
    private var buffer = Data()

    /// Creates an empty parser.
    public init() {}

    /// Adds received bytes and returns every frame that is now complete. Leftover bytes wait
    /// for the next call, because the transport splits frames at arbitrary points.
    public mutating func feed(_ data: Data) throws -> [Frame] {
        buffer.append(data)
        var frames: [Frame] = []
        var offset = buffer.startIndex
        while buffer.endIndex - offset >= Frame.headerSize {
            let channel = buffer.readLE32(at: offset)
            let kind = buffer[offset + 4]
            let length = Int(buffer.readLE32(at: offset + 5))
            guard length <= Frame.maxPayload else { throw FrameError.payloadTooLarge(length) }
            let bodyStart = offset + Frame.headerSize
            guard buffer.endIndex - bodyStart >= length else { break }
            let payload = Data(buffer[bodyStart..<(bodyStart + length)])
            frames.append(Frame(channel: channel, kindRaw: kind, payload: payload))
            offset = bodyStart + length
        }
        // Re-base so indices start at zero again and consumed bytes are released.
        buffer = Data(buffer[offset...])
        return frames
    }
}

extension Data {
    /// Appends a UInt32 in little-endian order.
    mutating func appendLE(_ v: UInt32) {
        append(contentsOf: [UInt8(v & 0xff), UInt8((v >> 8) & 0xff), UInt8((v >> 16) & 0xff), UInt8(v >> 24)])
    }

    /// Appends a UInt16 in little-endian order.
    mutating func appendLE(_ v: UInt16) {
        append(contentsOf: [UInt8(v & 0xff), UInt8(v >> 8)])
    }

    /// Reads a little-endian UInt32 at an absolute index of this Data.
    func readLE32(at i: Index) -> UInt32 {
        UInt32(self[i]) | UInt32(self[i + 1]) << 8 | UInt32(self[i + 2]) << 16 | UInt32(self[i + 3]) << 24
    }
}
