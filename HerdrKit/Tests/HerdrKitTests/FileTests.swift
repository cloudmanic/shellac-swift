//
// FileTests.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import XCTest
@testable import HerdrFiles

/// Tests for listing folders, finding files and naming a file's language.
final class FileTests: XCTestCase {
    /// Runs shell lines the way Core does and returns what they printed.
    private func run(_ script: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    /// Makes a folder of test files and returns it.
    private func makeTree() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("hp-files-\(UUID().uuidString)")
        for path in ["src/app/Main.swift", "src/it's here/notes.md", "README.md", ".gitignore", ".git/config", "zeta.txt", "Alpha.txt"] {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "x".write(to: url, atomically: true, encoding: .utf8)
        }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("empty"), withIntermediateDirectories: true)
        return root
    }

    /// The listing script against real folders: order, hidden names, odd names, missing folders.
    func testListScriptAgainstFiles() throws {
        let root = try makeTree()
        defer { try? FileManager.default.removeItem(at: root) }
        let odd = root.path + "/src/it's here"
        let found = FileBrowser.parseListing(try run(FileBrowser.listScript(folders: [root.path, odd, root.path + "/empty", root.path + "/nope"])))

        XCTAssertEqual(found[root.path]??.map(\.name), ["empty", "src", ".gitignore", "Alpha.txt", "README.md", "zeta.txt"])
        XCTAssertEqual(found[root.path]??.first?.isDirectory, true)
        XCTAssertEqual(found[odd]??.map(\.name), ["notes.md"])
        XCTAssertEqual(found[root.path + "/empty"]??.count, 0)
        XCTAssertEqual(found[root.path + "/nope"], .some(nil))
    }

    /// The search list script outside git: every file, from the folder, without git's own files.
    func testIndexScriptAgainstFiles() throws {
        let root = try makeTree()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = Set(try run(FileBrowser.indexScript(folder: root.path)).split(separator: "\n").map(String.init))
        XCTAssertTrue(paths.contains("src/app/Main.swift"))
        XCTAssertTrue(paths.contains("src/it's here/notes.md"))
        XCTAssertFalse(paths.contains(".git/config"))
    }

    /// A path that starts at the home folder is still one safe shell word.
    func testShellWord() {
        XCTAssertEqual(FileBrowser.shellWord("~"), "\"$HOME\"")
        XCTAssertEqual(FileBrowser.shellWord("~/a b"), "\"$HOME\"'/a b'")
        XCTAssertEqual(FileBrowser.shellWord("/a'b"), "'/a'\\''b'")
    }

    /// Search puts a match in the file name before a match in the folders.
    func testSearchOrder() {
        let paths = ["docs/model/readme.md", "App/Model/AppModel.swift", "App/Views/Model.swift", "model.txt", "App/Main.swift"]
        XCTAssertEqual(FileBrowser.search("model", in: paths), ["model.txt", "App/Views/Model.swift", "App/Model/AppModel.swift", "docs/model/readme.md"])
        XCTAssertEqual(FileBrowser.search("apmo", in: paths).first, "App/Model/AppModel.swift")
        XCTAssertEqual(FileBrowser.search("zzz", in: paths), [])
        XCTAssertEqual(FileBrowser.search("  ", in: paths), [])
    }

    /// The language comes from the file's name.
    func testLanguage() {
        XCTAssertEqual(FileBrowser.language(forFile: "AppModel.swift"), "swift")
        XCTAssertEqual(FileBrowser.language(forFile: "Dockerfile.prod"), "dockerfile")
        XCTAssertEqual(FileBrowser.language(forFile: "Makefile"), "makefile")
        XCTAssertEqual(FileBrowser.language(forFile: "index.TSX"), "typescript")
        XCTAssertEqual(FileBrowser.language(forFile: ".env.local"), "bash")
        XCTAssertNil(FileBrowser.language(forFile: "LICENSE"))
        XCTAssertTrue(FileBrowser.isPicture("logo.PNG"))
        XCTAssertFalse(FileBrowser.isPicture("logo.svg"))
    }
}
