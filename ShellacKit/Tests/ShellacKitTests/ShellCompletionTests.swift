//
// ShellCompletionTests.swift
// Shellac
//
// Created on 2026-12-29.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import XCTest
@testable import ShellacFiles
import ShellacProtocol

/// Tests for Tab in a command line that is typed in the message box.
final class ShellCompletionTests: XCTestCase {
    /// Runs shell lines the way Core does, with a home folder and search path of the test.
    private func run(_ script: String, home: String = "/tmp", extra: [String: String] = [:]) throws -> String {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.environment = ["HOME": home, "PATH": "/usr/bin:/bin"].merging(extra) { $1 }
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    /// The word at the end of a line, or at a `‸` mark in it.
    private func word(_ marked: String) -> ShellWord? {
        let parts = marked.components(separatedBy: "‸")
        return ShellCompletion.word(in: parts.joined(), caret: parts[0].utf16.count)
    }

    /// Makes a folder with files, folders and programs.
    private func makeTree() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("shellac-tab-\(UUID().uuidString)")
        for path in ["src/main.swift", "scripts/build.sh", "README.md", "readings.txt", "Release notes.md", "it's $5.txt", ".gitignore", ".git/config", "bin/shellac-one", "bin/shellac-two", "bin/notes"] {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "x".write(to: url, atomically: true, encoding: .utf8)
        }
        for path in ["bin/shellac-one", "bin/shellac-two", "scripts/build.sh"] {
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.appendingPathComponent(path).path)
        }
        return root
    }

    /// The kind of a word follows from the words before it.
    func testKindOfWord() {
        for line in ["gi", "sudo ap", "sudo -E ap", "FOO=1 ma", "ls | gr", "cd x && ma", "cd x; ma", "echo $(ca", "which no", "if tes"] {
            XCTAssertEqual(word(line)?.kind, .command, line)
        }
        for line in ["cat re", "git add sr", "ls 2>&1 re", "ls > ou", "make --file=Ma", "FOO=ba", "sudo cat re", "~/bi", "cat "] {
            XCTAssertEqual(word(line)?.kind, .file, line)
        }
        for line in ["cd sr", "ls && cd sr", "pushd "] { XCTAssertEqual(word(line)?.kind, .folder, line) }
    }

    /// Quotes and backslashes come off the word, and what is around it is kept.
    func testTextOfWord() {
        XCTAssertEqual(word(#"cat my\ fi"#)?.text, "my fi")
        XCTAssertEqual(word(#"cat "my fi"#)?.text, "my fi")
        XCTAssertEqual(word(#"cat "my fi"#)?.quote, "\"")
        XCTAssertEqual(word("cat 'a b'/c")?.text, "a b/c")
        XCTAssertEqual(word("make --file=Ma")?.head, "make --file=")
        XCTAssertEqual(word("make --file=Ma")?.text, "Ma")
        XCTAssertEqual(word("cat re‸ other")?.tail, " other")
        XCTAssertEqual(word("cat ")?.text, "")
        // The app does not know what these stand for.
        XCTAssertNil(word("cat $DIR/fi"))
        XCTAssertNil(word("cat \"$DIR/fi"))
        XCTAssertNotNil(word("cat '$DIR/fi"))
        XCTAssertNil(ShellCompletion.word(in: "ls", caret: 9))
    }

    /// The line after a name is put in it.
    func testFilledLine() throws {
        /// The line for one name, with a mark at the caret.
        func fill(_ line: String, _ name: String, folder: Bool = false) throws -> String {
            let made = try XCTUnwrap(word(line)).filled(with: FileEntry(name: name, isDirectory: folder))
            let units = made.text.utf16
            let at = units.index(units.startIndex, offsetBy: made.caret)
            return String(made.text[..<at]) + "‸" + String(made.text[at...])
        }
        XCTAssertEqual(try fill("cat re", "README.md"), "cat README.md ‸")
        XCTAssertEqual(try fill("cd s", "src", folder: true), "cd src/‸")
        XCTAssertEqual(try fill("cat src/ma", "main.swift"), "cat src/main.swift ‸")
        XCTAssertEqual(try fill("cat ~/no", "notes.md"), "cat ~/notes.md ‸")
        XCTAssertEqual(try fill("cat Re", "Release notes.md"), #"cat Release\ notes.md ‸"#)
        XCTAssertEqual(try fill("cat \"Re", "Release notes.md"), "cat \"Release notes.md\" ‸")
        XCTAssertEqual(try fill("cat \"Re‸\" b", "Release notes.md"), "cat \"Release notes.md‸\" b")
        XCTAssertEqual(try fill("cat it", "it's $5.txt"), #"cat it\'s\ \$5.txt ‸"#)
        XCTAssertEqual(try fill("cat \"it", "it's $5.txt"), #"cat "it's \$5.txt" ‸"#)
        XCTAssertEqual(try fill("cat 'it", "it's $5.txt"), #"cat 'it'\''s $5.txt' ‸"#)
        XCTAssertEqual(try fill("cat re‸ 😀", "README.md"), "cat README.md‸ 😀")
        XCTAssertEqual(try fill("cat 😀 re", "README.md"), "cat 😀 README.md ‸")
    }

    /// With more than one name, the line gets the start they share, and never loses a letter.
    func testSharedStart() throws {
        /// The line after the shared start of the names is put in it.
        func fill(_ line: String, _ names: [String]) throws -> String {
            try XCTUnwrap(word(line)).filled(withStartOf: names.map { FileEntry(name: $0, isDirectory: false) }).text
        }
        XCTAssertEqual(try fill("she", ["shellac-one", "shellac-two"]), "shellac-")
        XCTAssertEqual(try fill("cat re", ["README.md", "Release.md"]), "cat re")
        XCTAssertEqual(try fill("cd ~", ["Desktop", "Music"]), "cd ~/")
    }

    /// Capitals count only when a name has the same ones.
    func testCapitals() {
        let names = ["README.md", "readings.txt", "src"].map { FileEntry(name: $0, isDirectory: false) }
        XCTAssertEqual(ShellCompletion.fitting("rea", in: names).map(\.name), ["readings.txt"])
        XCTAssertEqual(ShellCompletion.fitting("Rea", in: names).map(\.name), ["readings.txt", "README.md"])
        XCTAssertEqual(ShellCompletion.fitting("x", in: names), [])
    }

    /// The lookup script against real files.
    func testScriptAgainstFiles() throws {
        let root = try makeTree()
        defer { try? FileManager.default.removeItem(at: root) }
        /// The names that fit the word of a line, with a slash after a folder.
        func names(_ line: String, path: [String] = []) throws -> [String] {
            let word = try XCTUnwrap(word(line))
            let output = try run(ShellCompletion.script(for: word, folder: root.path, path: path), home: root.path)
            return ShellCompletion.fitting(word.name, in: ShellCompletion.parse(output)).map { $0.name + ($0.isDirectory ? "/" : "") }
        }
        XCTAssertEqual(try names("cat rel"), ["Release notes.md"])
        XCTAssertEqual(try names("cat S"), ["scripts/", "src/"])
        XCTAssertEqual(try names("cat src/"), ["main.swift"])
        XCTAssertEqual(try names("cat ~/src/m"), ["main.swift"])
        XCTAssertEqual(try names("cat \(root.path)/src/m"), ["main.swift"])
        XCTAssertEqual(try names("cat it\\'"), ["it's $5.txt"])
        XCTAssertEqual(try names("cat .g"), [".git/", ".gitignore"])
        XCTAssertEqual(try names("cat ."), [".git/", ".gitignore"])
        XCTAssertEqual(try names("cd r"), [])
        XCTAssertEqual(try names("cd "), ["bin/", "scripts/", "src/"])
        XCTAssertEqual(try names("./s"), ["scripts/", "src/"])
        XCTAssertEqual(try names("bin/"), ["shellac-one", "shellac-two"])
        XCTAssertEqual(try names("cat nope/"), [])
        XCTAssertEqual(try names("cat zzz"), [])
        XCTAssertEqual(try names("shel", path: ["/nope", root.path + "/bin"]), ["shellac-one", "shellac-two"])
        XCTAssertEqual(try names("no", path: [root.path + "/bin"]), [])
        XCTAssertEqual(try names("shel", path: ["relative", ""]), [])
    }

    /// A typed line is never run, whatever it holds.
    func testNothingTypedIsRun() throws {
        let root = try makeTree()
        defer { try? FileManager.default.removeItem(at: root) }
        for line in ["cat '$(touch hit)", "cat '`touch hit`", "cat \\;touch\\ hit\\;", "cat \"x'; touch hit; '", "cat *\\;touch\\ hit"] {
            guard let word = word(line) else { continue }
            _ = try run(ShellCompletion.script(for: word, folder: root.path, path: []), home: root.path)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path + "/hit"))
    }

    /// The person's own start files give the search path, the aliases and the functions.
    func testSetupReadsStartFiles() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("shellac-home-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let setup = "echo Welcome\nexport PATH=/my/bin:$PATH\nalias gst='git status --token=secret'\nmkcd() { :; }\n_hidden() { :; }\n"
        try setup.write(to: home.appendingPathComponent(".zshrc"), atomically: true, encoding: .utf8)
        try setup.write(to: home.appendingPathComponent(".bash_profile"), atomically: true, encoding: .utf8)
        for shell in ["/bin/zsh", "/bin/bash"] {
            let output = try run(ShellCompletion.setupScript(shell: shell), home: home.path)
            let read = ShellCompletion.parseSetup(output)
            XCTAssertTrue(read.path.contains("/my/bin"), "\(shell): \(output)")
            XCTAssertTrue(read.names.contains("gst"), shell)
            XCTAssertTrue(read.names.contains("mkcd"), shell)
            XCTAssertFalse(read.names.contains("_hidden"), shell)
            XCTAssertFalse(output.contains("secret"), shell)
        }
    }

    /// Without the person's shell, the search path of Core is used.
    func testSetupFallsBack() throws {
        XCTAssertEqual(ShellCompletion.parseSetup("HPCORE\t/usr/bin:/bin:/usr/bin\n"), ShellSetup(path: ["/usr/bin", "/bin"], names: []))
        let output = try run(ShellCompletion.setupScript(shell: "no-such-shell"), extra: ["SHELL": "/bin/sh"])
        XCTAssertTrue(ShellCompletion.parseSetup(output).path.contains("/usr/bin"))
    }

    /// Only a shell that waits for a command counts as a shell.
    func testShellInFront() {
        /// The shell that a program line stands for.
        func shell(_ argv: String...) -> String? { Foreground(pid: 1, name: "", argv: argv, cwd: "/").shell }
        XCTAssertEqual(shell("/bin/zsh", "-l"), "/bin/zsh")
        XCTAssertEqual(shell("-bash"), "bash")
        XCTAssertNil(shell("bash", "deploy.sh"))
        XCTAssertNil(shell("vim"))
        XCTAssertNil(shell("claude", "--chrome"))
        XCTAssertNil(shell())
    }
}
