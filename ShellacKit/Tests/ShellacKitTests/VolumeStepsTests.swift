//
// VolumeStepsTests.swift
// Shellac
//
// Created on 2026-12-27.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import XCTest
@testable import ShellacChat

/// Tests for reading the volume buttons from the rounded volume that iOS reports.
final class VolumeStepsTests: XCTestCase {
    /// A volume as iOS reports it.
    private func reported(_ step: Int) -> Float { reported(Float(step) / 16) }

    /// A volume as iOS reports it.
    private func reported(_ volume: Float) -> Float { (volume * 20).rounded() / 20 }

    /// Moving the volume to its resting place at the start is not a press, at any volume.
    func testTheFirstPutBackIsNotAPress() {
        for step in 0...16 {
            var steps = VolumeSteps(volume: reported(step))
            XCTAssertEqual(steps.isAtRest, (2...14).contains(step), "step \(step)")
            XCTAssertEqual(steps.report(reported(steps.restVolume)), .nothing, "step \(step)")
            XCTAssertTrue(steps.isAtRest, "step \(step)")
        }
    }

    /// Each press is seen once, at any volume, and its put-back does not undo it.
    func testEachPressCountsOnce() {
        for step in 0...16 {
            var steps = VolumeSteps(volume: reported(step))
            _ = steps.report(reported(steps.restVolume))
            for (move, expected) in [(1, -1), (1, -1), (-1, 1), (-1, 1), (1, -1)] {
                XCTAssertEqual(steps.report(reported(steps.rest + move)), .press(expected), "step \(step)")
                XCTAssertEqual(steps.report(reported(steps.restVolume)), .nothing, "step \(step)")
            }
        }
    }

    /// A half step can be rounded either way, and stands for the same step both times.
    func testBothRoundingsOfAHalfStepAreTheSame() {
        XCTAssertEqual(VolumeSteps(volume: 0.1), VolumeSteps(volume: 0.15))
        XCTAssertEqual(VolumeSteps(volume: 0.85), VolumeSteps(volume: 0.9))
    }

    /// A button that is held moves on before the volume is put back, and each move counts.
    func testAHeldButtonCountsEachMove() {
        var steps = VolumeSteps(volume: 0.5)
        XCTAssertEqual(steps.report(reported(9)), .press(-1))
        XCTAssertEqual(steps.report(reported(10)), .press(-1))
        XCTAssertEqual(steps.report(reported(steps.restVolume)), .nothing)
    }

    /// A long jump is another control. The volume then rests at its new place.
    func testALongJumpIsNotAPress() {
        var steps = VolumeSteps(volume: 0.25)
        XCTAssertEqual(steps.report(0.75), .moved)
        XCTAssertEqual(steps.rest, 12)
        XCTAssertEqual(steps.report(0), .moved)
        XCTAssertEqual(steps.rest, 2)
        XCTAssertFalse(steps.isAtRest)
        XCTAssertEqual(steps.volume, 0)
    }

    /// A volume that iOS corrects just after the start is not a press, however small the move.
    func testACorrectionAtTheStartIsNotAPress() {
        var steps = VolumeSteps(volume: 0.5)
        XCTAssertEqual(steps.report(reported(9), settling: true), .moved)
        XCTAssertEqual(steps.rest, 9)
        XCTAssertEqual(steps.report(reported(10)), .press(-1))

        var silent = VolumeSteps(volume: reported(2))
        XCTAssertEqual(silent.report(0, settling: true), .moved)
        XCTAssertEqual(silent.volume, 0)
        XCTAssertEqual(silent.report(reported(silent.restVolume), settling: true), .nothing)
    }

    /// With no way to put the volume back, the next press starts from where the last one ended.
    func testPressesWithoutAPutBack() {
        var steps = VolumeSteps(volume: 0.5)
        XCTAssertEqual(steps.report(reported(9)), .press(-1))
        steps.stay()
        XCTAssertEqual(steps.report(reported(8)), .press(1))
        steps.stay()
        XCTAssertEqual(steps.report(reported(7)), .press(1))
    }
}
