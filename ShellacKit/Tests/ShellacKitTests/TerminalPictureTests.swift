//
// TerminalPictureTests.swift
// Shellac
//
// Created on 2026-12-18.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import XCTest
@testable import ShellacSession

/// Tests for keeping the Kitty graphics pictures a program draws in a terminal.
final class TerminalPictureTests: XCTestCase {
    /// A 64 by 32 PNG, half orange and half blue.
    private let png = "iVBORw0KGgoAAAANSUhEUgAAAEAAAAAgCAIAAAAt/+nTAAAAOUlEQVR4nO3PMQ0AAAgDsAlDCf59gAYOviY10EzlVXp+CQgICAgICAgICAgICAgICAgICAgICAhcLeEbUJeCEHxHAAAAAElFTkSuQmCC"

    /// Wraps a graphics command the way a program sends it.
    private func command(_ keys: String, _ payload: String = "") -> String {
        "\u{1B}_G\(keys)\(payload.isEmpty ? "" : ";" + payload)\u{1B}\\"
    }

    /// The output of Claude Code for one picture: text, the picture in two chunks, a virtual
    /// placement and the placeholder cells.
    private func agentOutput(id: Int = 4242) -> String {
        let half = png.count / 8 * 4
        let first = String(png.prefix(half))
        let rest = String(png.dropFirst(half))
        return "before\r\n"
            + command("a=t,t=d,f=100,q=2,i=\(id),m=1", first)
            + command("m=0", rest)
            + command("a=p,U=1,q=2,i=\(id),c=8,r=2")
            + "\u{1B}[38;2;0;16;146m\u{10EEEE}\u{0305}\u{0305}\u{10EEEE}\u{1B}[39m\r\nafter"
    }

    /// A picture sent in chunks is kept whole however the output is split on its way in.
    func testPictureSurvivesAnySplit() throws {
        let wire = Array(agentOutput().utf8)
        for size in [1, 2, 3, 7, 64, 4095, wire.count] {
            let pictures = TerminalPictures()
            var i = 0
            while i < wire.count {
                let end = min(i + size, wire.count)
                pictures.feed(Data(wire[i..<end]))
                i = end
            }
            let picture = try XCTUnwrap(pictures.picture(placeholderID: 4242), "split \(size)")
            XCTAssertEqual(picture.format, 100)
            XCTAssertEqual(picture.data, Data(base64Encoded: png))
        }
    }

    /// The kept PNG makes an image of its own size.
    func testPictureMakesImage() throws {
        let pictures = TerminalPictures()
        pictures.feed(Data(agentOutput().utf8))
        let image = try XCTUnwrap(pictures.picture(placeholderID: 4242)?.makeImage())
        XCTAssertEqual(image.width, 64)
        XCTAssertEqual(image.height, 32)
    }

    /// Raw RGBA pixels make an image too.
    func testPixelPictureMakesImage() throws {
        let pixels = Data([255, 0, 0, 255, 0, 0, 255, 128]).base64EncodedString()
        let pictures = TerminalPictures()
        pictures.feed(Data(command("a=T,f=32,s=2,v=1,i=9", pixels).utf8))
        let image = try XCTUnwrap(pictures.picture(placeholderID: 9)?.makeImage())
        XCTAssertEqual(image.width, 2)
        XCTAssertEqual(image.height, 1)
    }

    /// A placeholder's color holds the low three bytes of the id; those find the picture.
    func testPlaceholderMatchesLowBytes() {
        let pictures = TerminalPictures()
        pictures.feed(Data(agentOutput(id: 0x0300_1092).utf8))
        XCTAssertNotNil(pictures.picture(placeholderID: 0x0300_1092))
        XCTAssertNotNil(pictures.picture(placeholderID: 0x1092))
        XCTAssertNil(pictures.picture(placeholderID: 0x1093))
    }

    /// A picture sent by file path is not kept: the path means nothing on another machine.
    func testFilePicturesAreNotKept() {
        let pictures = TerminalPictures()
        pictures.feed(Data(command("a=t,t=f,f=100,i=5", Data("/tmp/x.png".utf8).base64EncodedString()).utf8))
        XCTAssertTrue(pictures.isEmpty)
    }

    /// An uppercase delete forgets pictures; a lowercase one keeps them.
    func testDeletes() {
        let pictures = TerminalPictures()
        pictures.feed(Data((agentOutput(id: 1) + agentOutput(id: 2)).utf8))
        pictures.feed(Data(command("a=d,d=a,q=2").utf8))
        XCTAssertNotNil(pictures.picture(placeholderID: 1))
        pictures.feed(Data(command("a=d,d=I,i=1,q=2").utf8))
        XCTAssertNil(pictures.picture(placeholderID: 1))
        XCTAssertNotNil(pictures.picture(placeholderID: 2))
        pictures.feed(Data(command("a=d,d=A,q=2").utf8))
        XCTAssertTrue(pictures.isEmpty)
    }

    /// Replaying gives a fresh reader the same pictures and placements, asks for no answers,
    /// and never draws a picture at the cursor.
    func testReplayRoundTrip() throws {
        let pictures = TerminalPictures()
        pictures.feed(Data(agentOutput().utf8))
        pictures.feed(Data(command("a=T,U=1,f=100,i=77,c=4,r=1,q=2", png).utf8))
        let replay = pictures.replay()
        let text = String(decoding: replay, as: UTF8.self)
        XCTAssertFalse(text.contains("a=T"))
        XCTAssertTrue(text.contains("a=p,U=1,i=4242,q=2,c=8,r=2"))
        XCTAssertTrue(text.contains("a=p,U=1,i=77,q=2,c=4,r=1"))

        let again = TerminalPictures()
        again.feed(replay)
        XCTAssertEqual(again.picture(placeholderID: 4242), pictures.picture(placeholderID: 4242))
        XCTAssertEqual(again.picture(placeholderID: 77), pictures.picture(placeholderID: 77))
        XCTAssertEqual(again.replay(), replay)
    }

    /// A large picture is replayed in chunks the protocol allows.
    func testReplayChunksLargePicture() {
        let big = Data(repeating: 7, count: 20_000).base64EncodedString()
        let pictures = TerminalPictures()
        pictures.feed(Data(command("a=t,f=24,s=100,v=66,i=3", big).utf8))
        let replay = String(decoding: pictures.replay(), as: UTF8.self)
        let chunks = replay.components(separatedBy: "\u{1B}_G").dropFirst()
        XCTAssertGreaterThan(chunks.count, 1)
        for chunk in chunks {
            let payload = chunk.split(separator: ";").last.map { $0.dropLast(2) } ?? ""
            XCTAssertLessThanOrEqual(payload.count, 4096)
        }
        let again = TerminalPictures()
        again.feed(pictures.replay())
        XCTAssertEqual(again.picture(placeholderID: 3)?.data.count, 20_000)
    }

    /// Past the limit, the oldest pictures go first.
    func testOldestPicturesGoFirst() {
        let pictures = TerminalPictures(limitBytes: 250)
        for id in 1...3 {
            pictures.feed(Data(command("a=t,f=24,s=10,v=10,i=\(id)", Data(repeating: UInt8(id), count: 100).base64EncodedString()).utf8))
        }
        XCTAssertNil(pictures.picture(placeholderID: 1))
        XCTAssertNotNil(pictures.picture(placeholderID: 2))
        XCTAssertNotNil(pictures.picture(placeholderID: 3))
    }

    /// Other escape sequences, and an APC that is not graphics, are passed over.
    func testOtherSequencesAreIgnored() {
        let pictures = TerminalPictures()
        pictures.feed(Data("\u{1B}[31mred\u{1B}_Xnot ours\u{1B}\\\u{1B}]0;title\u{07}".utf8))
        XCTAssertTrue(pictures.isEmpty)
        pictures.feed(Data(agentOutput().utf8))
        XCTAssertNotNil(pictures.picture(placeholderID: 4242))
    }
}
