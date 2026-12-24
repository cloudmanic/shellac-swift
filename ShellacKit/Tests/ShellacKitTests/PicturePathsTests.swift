//
// PicturePathsTests.swift
// Shellac
//
// Created on 2026-12-24.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import XCTest
@testable import ShellacFiles

/// Tests for finding the picture files that terminal text names.
final class PicturePathsTests: XCTestCase {
    /// The path nearest the picture comes first.
    func testNearestFirst() {
        let rows = ["● Read(/tmp/sheets/p05.png)", "  ⎿  Read image (3.9MB)", "", "● Read(/tmp/sheets/p06.png)", "  ⎿  Read image (2.9MB)"]
        XCTAssertEqual(PicturePaths.find(in: rows), ["/tmp/sheets/p06.png", "/tmp/sheets/p05.png"])
    }

    /// A path with spaces is found whole, in a tool call and in quotes.
    func testSpaces() {
        XCTAssertEqual(PicturePaths.find(in: ["● Read(phone/Activity more.png)"]).first, "phone/Activity more.png")
        XCTAssertEqual(PicturePaths.find(in: ["open '/tmp/a b.jpg'"]).first, "/tmp/a b.jpg")
    }

    /// A path wrapped over rows is joined, whether the wrap split a word or replaced a space.
    func testWrapped() {
        XCTAssertTrue(PicturePaths.find(in: ["● Read(/private/tmp/long/fol", "      der/shot.png)"]).contains("/private/tmp/long/folder/shot.png"))
        XCTAssertTrue(PicturePaths.find(in: ["● Read(/tmp/Activity", "      more.png)"]).contains("/tmp/Activity more.png"))
    }

    /// Text that names no picture gives nothing, and the limit holds.
    func testNothingAndLimit() {
        XCTAssertEqual(PicturePaths.find(in: ["Done. See main.swift and (nothing", "", "● Bash(ls -la)"]), [])
        XCTAssertEqual(PicturePaths.find(in: (0..<20).map { "/tmp/\($0).png" }, limit: 3), ["/tmp/19.png", "/tmp/18.png", "/tmp/17.png"])
    }

    /// Short paths start at the agent's folder, and full ones stay as they are.
    func testAbsolute() {
        XCTAssertEqual(PicturePaths.absolute("a/b.png", folder: "/work"), "/work/a/b.png")
        XCTAssertEqual(PicturePaths.absolute("~/b.png", folder: "/work"), "~/b.png")
        XCTAssertNil(PicturePaths.absolute("b.png", folder: nil))
    }
}
