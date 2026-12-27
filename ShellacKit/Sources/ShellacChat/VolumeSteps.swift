//
// VolumeSteps.swift
// Shellac
//
// Created on 2026-12-27.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

/// Tells which volume button was pressed, from the volume that iOS reports.
///
/// A press moves the volume by one sixteenth, but iOS reports it rounded to 0.05. A report is
/// therefore never compared with the volume that was set. Both are turned into whole steps
/// first, which the rounding cannot change.
public struct VolumeSteps: Equatable, Sendable {
    /// What a report of the volume means.
    public enum Change: Equatable, Sendable {
        /// Nothing new, or the app's own put-back.
        case nothing
        /// A button: `-1` for Volume Up, which is one message back, and `1` for Volume Down.
        case press(Int)
        /// Another control moved the volume, which now rests at its new place.
        case moved
    }

    /// The number of presses from silent to full.
    private static let count = 16
    /// The resting places that leave room for a press both ways.
    private static let room = 2...14
    /// The most steps between two reports that can still be a button. A longer jump is another
    /// control, such as the slider in Control Center.
    private static let longestPress = 2

    /// The step the volume is put back to after a press.
    public private(set) var rest: Int
    /// The step of the last report.
    private var last: Int

    /// Starts at the volume iOS reports now.
    public init(volume: Float) {
        last = Self.step(volume)
        rest = Self.resting(last)
    }

    /// True when the volume is at its resting place.
    public var isAtRest: Bool { last == rest }

    /// The volume to set to bring it back to its resting place.
    public var restVolume: Float { Float(rest) / Float(Self.count) }

    /// The volume as last reported, without the rounding.
    public var volume: Float { Float(last) / Float(Self.count) }

    /// Takes a report of the volume. `settling` is true just after the start, when iOS can
    /// still correct a volume it had wrong, so that no move is a press.
    public mutating func report(_ volume: Float, settling: Bool = false) -> Change {
        let from = last
        last = Self.step(volume)
        guard last != from, last != rest else { return .nothing }
        guard !settling, abs(last - from) <= Self.longestPress else {
            rest = Self.resting(last)
            return .moved
        }
        return .press(last > from ? -1 : 1)
    }

    /// Makes the volume rest where it is, for when the app has no way to put it back.
    public mutating func stay() { rest = last }

    /// The step a reported volume stands for.
    private static func step(_ volume: Float) -> Int {
        Int((volume * Float(count)).rounded())
    }

    /// The resting place nearest to a step.
    private static func resting(_ step: Int) -> Int {
        min(max(step, room.lowerBound), room.upperBound)
    }
}
