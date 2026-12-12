//
// SSHTests.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import XCTest
@testable import ShellacSSH
@testable import ShellacTransport

/// Checks the in-app SSH carrier against a real `sshd` that the test starts for itself, on
/// this machine only, with its own host key and its own list of allowed keys.
final class SSHTests: XCTestCase {
    private var folder: URL!
    private var server: Process?
    private var port = 0
    private let identity = SSHIdentity()

    /// Starts the test's own `sshd`. The test is skipped where there is none to start.
    override func setUpWithError() throws {
        let sshd = "/usr/sbin/sshd"
        guard FileManager.default.isExecutableFile(atPath: sshd) else { throw XCTSkip("No sshd on this machine.") }
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("shellac-ssh-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let keygen = Process()
        keygen.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
        keygen.arguments = ["-q", "-t", "ed25519", "-N", "", "-f", folder.appendingPathComponent("host_key").path]
        try keygen.run()
        keygen.waitUntilExit()
        try (identity.publicKeyLine(comment: "test device") + "\n").write(to: folder.appendingPathComponent("authorized_keys"), atomically: true, encoding: .utf8)

        port = Int.random(in: 20_000...40_000)
        let config = """
        Port \(port)
        ListenAddress 127.0.0.1
        HostKey \(folder.path)/host_key
        AuthorizedKeysFile \(folder.path)/authorized_keys
        PidFile none
        UsePAM no
        PasswordAuthentication no
        KbdInteractiveAuthentication no
        StrictModes no
        LogLevel ERROR
        """
        try config.write(to: folder.appendingPathComponent("sshd_config"), atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: sshd)
        process.arguments = ["-D", "-e", "-f", folder.appendingPathComponent("sshd_config").path]
        process.standardError = FileHandle.nullDevice
        try process.run()
        server = process
        // The server needs a moment before it takes connections.
        for _ in 0..<50 {
            if Self.portIsOpen(port) { return }
            Thread.sleep(forTimeInterval: 0.1)
        }
        throw XCTSkip("The test sshd did not start.")
    }

    /// Stops the server and removes its files.
    override func tearDown() {
        server?.terminate()
        server?.waitUntilExit()
        if let folder { try? FileManager.default.removeItem(at: folder) }
    }

    /// True when something listens on a local port.
    private static func portIsOpen(_ port: Int) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = in_port_t(port).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
        }
    }

    /// A login to the test server with the allowed key.
    private var login: SSHLogin { SSHLogin(host: "127.0.0.1", port: port, user: NSUserName(), identities: [identity]) }

    /// A command runs, and its output, error output and exit code all come back.
    func testCommandRuns() async {
        let result = await SSHCommand.run("echo hello; echo problem >&2; exit 3", login: login, hostKeys: KnownHosts())
        XCTAssertEqual(result.output, "hello\n")
        XCTAssertEqual(result.diagnostics, "problem")
        XCTAssertEqual(result.exitCode, 3)
    }

    /// Bytes sent to the command reach it in order, also those sent before it has started.
    func testInputReachesTheCommand() async {
        let transport = SSHTransport(login: login, command: "head -n 3", hostKeys: KnownHosts())
        let done = expectation(description: "closed")
        let box = Box()
        transport.onReceive = { box.append($0) }
        transport.onClose = { box.close = $0; done.fulfill() }
        try? transport.start()
        transport.send(Data("one\n".utf8))
        transport.send(Data("two\n".utf8))
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        transport.send(Data("three\n".utf8))
        await fulfillment(of: [done], timeout: 15)
        XCTAssertEqual(box.text, "one\ntwo\nthree\n")
        XCTAssertEqual(box.close?.exitCode, 0)
    }

    /// A key the machine does not allow is reported as a login problem.
    func testRefusedKey() async {
        var other = login
        other.identities = [SSHIdentity()]
        let result = await SSHCommand.run("true", login: other, hostKeys: KnownHosts())
        XCTAssertEqual(result.exitCode, 255)
        guard case .needsLogin = result.failure else { return XCTFail("Got \(result.failure) from: \(result.diagnostics)") }
    }

    /// When the first key is refused, the next one is offered.
    func testSecondKeyIsOffered() async {
        var both = login
        both.identities = [SSHIdentity(), identity]
        let result = await SSHCommand.run("echo in", login: both, hostKeys: KnownHosts())
        XCTAssertEqual(result.exitCode, 0, result.diagnostics)
        XCTAssertEqual(result.output, "in\n")
    }

    /// A machine that shows a different key than the first time is refused.
    func testChangedHostKey() async {
        let known = KnownHosts(url: folder.appendingPathComponent("known.json"))
        XCTAssertTrue(known.accepts(host: "127.0.0.1", port: port, key: "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOtherKeyThatIsNotTheServers"))
        let result = await SSHCommand.run("true", login: login, hostKeys: known)
        XCTAssertTrue(result.diagnostics.contains("Host key verification failed"), result.diagnostics)
        guard case .needsLogin = result.failure else { return XCTFail("Got \(result.failure)") }
        // Once the person says the machine was set up again, the new key is taken and kept.
        known.forget(host: "127.0.0.1", port: port)
        let again = await SSHCommand.run("true", login: login, hostKeys: KnownHosts(url: folder.appendingPathComponent("known.json")))
        XCTAssertTrue(again.succeeded, again.diagnostics)
    }

    /// Nothing listens: the failure reads as a machine that cannot be reached.
    func testNothingListens() async {
        var nowhere = login
        nowhere.port = port + 1
        let result = await SSHCommand.run("true", login: nowhere, hostKeys: KnownHosts())
        guard case .unreachable = result.failure else { return XCTFail("Got \(result.failure) from: \(result.diagnostics)") }
    }

    /// A command the machine does not have is reported as a missing program, which is how a
    /// machine without Herdr Core is told apart.
    func testMissingProgram() async {
        let result = await SSHCommand.run("exec no-such-program-here connect", login: login, hostKeys: KnownHosts())
        guard case .coreMissing = result.failure else { return XCTFail("Got \(result.failure) from: \(result.diagnostics)") }
    }

    /// The line for a machine's list of allowed keys has the form `sshd` reads.
    func testPublicKeyLine() throws {
        let line = identity.publicKeyLine(comment: "Spicer's iPhone")
        XCTAssertTrue(line.hasPrefix("ssh-ed25519 AAAAC3NzaC1lZDI1NTE5"))
        XCTAssertTrue(line.hasSuffix(" Spicer's-iPhone"))
        XCTAssertEqual(try SSHIdentity(rawRepresentation: identity.rawRepresentation), identity)
    }
}

/// Gathers what a transport delivers on its own thread.
private final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    var close: TransportClose?

    /// Adds a chunk.
    func append(_ chunk: Data) {
        lock.lock()
        data.append(chunk)
        lock.unlock()
    }

    /// Everything gathered, as text.
    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return String(decoding: data, as: UTF8.self)
    }
}
