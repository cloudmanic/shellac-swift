//
// SSHTransport.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation
import HerdrTransport
import Network
import NIOCore
import NIOSSH
import NIOTransportServices

/// A carrier that signs in to a machine over SSH and runs one command there, with the
/// command's input and output as the pipe. It does in the app what the Mac's `ssh` program
/// does, for a device that cannot run programs.
///
/// When the pipe ends, the reason is worded the way `ssh` words it, so the rest of the app
/// reads a failure the same way from both carriers.
public final class SSHTransport: ByteTransport, @unchecked Sendable {
    public var onReceive: (@Sendable (Data) -> Void)?
    public var onClose: (@Sendable (TransportClose) -> Void)?

    /// One thread carries every connection; the work on it is small.
    private static let group = NIOTSEventLoopGroup(loopCount: 1)

    private let login: SSHLogin
    private let command: String
    private let hostKeys: SSHHostKeyChecking
    private let lock = NSLock()
    private var parent: Channel?
    private var child: Channel?
    /// Bytes queued before the command was running.
    private var waiting: [Data] = []
    private var wantsClose = false
    private var finished = false
    private var exitCode: Int32?
    private var errorText = Data()
    /// Why the connection failed, in the words of `ssh`.
    private var failure: String?

    /// Describes the connection. Nothing starts until `start()`.
    public init(login: SSHLogin, command: String, hostKeys: SSHHostKeyChecking) {
        self.login = login
        self.command = command
        self.hostKeys = hostKeys
    }

    /// Connects, signs in and starts the command. A failure is reported through `onClose`.
    public func start() throws {
        let login = self.login
        let auth = LoginDelegate(login: login) { [weak self] in
            self?.note("\(login.user)@\(login.host): Permission denied (publickey,password).")
            // The library keeps the line open after the last offer, so it is ended here.
            self?.commandEnded()
        }
        let hostCheck = HostKeyDelegate { [weak self, hostKeys] key in
            if hostKeys.accepts(host: login.host, port: login.port, key: key) { return true }
            self?.note("Host key verification failed. The key of \(login.host) is not the one this device remembers.")
            return false
        }
        let bootstrap = NIOTSConnectionBootstrap(group: Self.group)
            .connectTimeout(.seconds(10))
            // Without this a machine that cannot be reached is waited for and never fails.
            .channelOption(NIOTSChannelOptions.waitForActivity, value: false)
            .channelOption(ChannelOptions.socket(SocketOptionLevel(IPPROTO_TCP), TCP_NODELAY), value: 1)
            .channelOption(ChannelOptions.socket(SocketOptionLevel(SOL_SOCKET), SO_KEEPALIVE), value: 1)
            .channelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    let ssh = NIOSSHHandler(
                        role: .client(.init(userAuthDelegate: auth, serverAuthDelegate: hostCheck)),
                        allocator: channel.allocator,
                        inboundChildChannelInitializer: nil
                    )
                    try channel.pipeline.syncOperations.addHandler(ssh)
                    try channel.pipeline.syncOperations.addHandler(ErrorCatcher { [weak self] error in self?.note(Self.words(for: error, login: login)) })
                }
            }
        bootstrap.connect(host: login.host, port: login.port).whenComplete { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.note("ssh: connect to host \(login.host) port \(login.port): \(Self.words(for: error, login: login))")
                self.finish()
            case .success(let channel):
                self.connected(channel)
            }
        }
    }

    /// Opens the session channel on a fresh connection. The library holds the request until
    /// the sign-in is done, and fails it when the sign-in fails.
    private func connected(_ channel: Channel) {
        lock.lock()
        parent = channel
        let closing = wantsClose
        lock.unlock()
        channel.closeFuture.whenComplete { [weak self] _ in self?.finish() }
        if closing {
            channel.close(promise: nil)
            return
        }
        let command = self.command
        channel.pipeline.handler(type: NIOSSHHandler.self).whenComplete { [weak self] result in
            guard let self, case .success(let ssh) = result else {
                channel.close(promise: nil)
                return
            }
            let made = channel.eventLoop.makePromise(of: Channel.self)
            ssh.createChannel(made, channelType: .session) { child, _ in
                child.eventLoop.makeCompletedFuture {
                    try child.pipeline.syncOperations.addHandler(CommandHandler(command: command, owner: self))
                }
            }
            made.futureResult.whenFailure { _ in channel.close(promise: nil) }
        }
    }

    /// Queues bytes for the command's input; order is kept.
    public func send(_ data: Data) {
        lock.lock()
        guard let child else {
            waiting.append(data)
            lock.unlock()
            return
        }
        lock.unlock()
        write(data, to: child)
    }

    /// Writes one chunk to the command's input.
    private func write(_ data: Data, to channel: Channel) {
        var buffer = channel.allocator.buffer(capacity: data.count)
        buffer.writeBytes(data)
        channel.writeAndFlush(SSHChannelData(type: .channel, data: .byteBuffer(buffer)), promise: nil)
    }

    /// Ends the connection. `onClose` still fires.
    public func close() {
        lock.lock()
        wantsClose = true
        let channel = parent
        lock.unlock()
        channel?.close(promise: nil)
    }

    // MARK: - Called by the channel handlers

    /// The command is running: what was queued for it is sent.
    fileprivate func commandStarted(on channel: Channel) {
        lock.lock()
        child = channel
        let queued = waiting
        waiting = []
        lock.unlock()
        for data in queued { write(data, to: channel) }
    }

    /// Output of the command.
    fileprivate func received(_ data: Data) {
        onReceive?(data)
    }

    /// Error output of the command, kept (capped) because it explains a failed start.
    fileprivate func receivedError(_ data: Data) {
        lock.lock()
        if errorText.count < 16_384 { errorText.append(data) }
        lock.unlock()
    }

    /// The command ended with this code.
    fileprivate func exited(_ code: Int32) {
        lock.lock()
        exitCode = code
        lock.unlock()
    }

    /// Ends the connection from inside: the command's channel is gone, or the sign-in failed.
    fileprivate func commandEnded() {
        lock.lock()
        let channel = parent
        lock.unlock()
        channel?.close(promise: nil)
    }

    /// Keeps the first reason for a failure; later ones are its consequences.
    fileprivate func note(_ text: String) {
        lock.lock()
        if failure == nil { failure = text }
        lock.unlock()
    }

    /// Reports the close exactly once.
    private func finish() {
        lock.lock()
        if finished {
            lock.unlock()
            return
        }
        finished = true
        var text = String(decoding: errorText, as: UTF8.self)
        // A connection that ended before the command gave a code failed in SSH itself, which
        // `ssh` reports as 255.
        let code = exitCode ?? 255
        if exitCode == nil {
            let reason = failure ?? (wantsClose ? "" : "Connection closed by \(login.host).")
            text = [text.trimmingCharacters(in: .newlines), reason].filter { !$0.isEmpty }.joined(separator: "\n")
        }
        parent = nil
        child = nil
        lock.unlock()
        onClose?(TransportClose(exitCode: code, diagnostics: text))
    }

    /// Words a connection error the way `ssh` does.
    private static func words(for error: Error, login: SSHLogin) -> String {
        if let error = error as? NWError {
            switch error {
            case .posix(let code): return String(cString: strerror(code.rawValue))
            case .dns: return "Could not resolve hostname \(login.host)"
            default: return "\(error)"
            }
        }
        if let error = error as? ChannelError, case .connectTimeout = error { return "Operation timed out" }
        if let error = error as? NIOSSHError { return "SSH error: \(error.type)" }
        return "\(error)"
    }
}

/// Offers the device's key, then the password, then gives up.
private final class LoginDelegate: NIOSSHClientUserAuthenticationDelegate, @unchecked Sendable {
    private let login: SSHLogin
    private let refused: () -> Void
    private var keysTried = 0
    private var triedPassword = false

    /// Keeps the login and what to call when every offer was refused.
    init(login: SSHLogin, refused: @escaping () -> Void) {
        self.login = login
        self.refused = refused
    }

    /// Called by the library for each sign-in attempt, on the connection's own thread.
    func nextAuthenticationType(availableMethods: NIOSSHAvailableUserAuthenticationMethods, nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>) {
        if keysTried < login.identities.count, availableMethods.contains(.publicKey) {
            let key = NIOSSHPrivateKey(ed25519Key: login.identities[keysTried].key)
            keysTried += 1
            nextChallengePromise.succeed(.init(username: login.user, serviceName: "", offer: .privateKey(.init(privateKey: key))))
        } else if let password = login.password, !triedPassword, availableMethods.contains(.password) {
            triedPassword = true
            nextChallengePromise.succeed(.init(username: login.user, serviceName: "", offer: .password(.init(password: password))))
        } else {
            refused()
            nextChallengePromise.succeed(nil)
        }
    }
}

/// Asks the host key list about the key a machine shows.
private final class HostKeyDelegate: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    private let accepts: (String) -> Bool

    /// Keeps the check to run.
    init(accepts: @escaping (String) -> Bool) { self.accepts = accepts }

    /// Called by the library with the machine's key, before the sign-in.
    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        if accepts(String(openSSHPublicKey: hostKey)) {
            validationCompletePromise.succeed(())
        } else {
            validationCompletePromise.fail(HostKeyRefused())
        }
    }
}

/// The machine showed a key that is not the one remembered.
private struct HostKeyRefused: Error {}

/// Notes an error on the connection and ends it.
private final class ErrorCatcher: ChannelInboundHandler {
    typealias InboundIn = Any
    private let report: (Error) -> Void

    /// Keeps where to report.
    init(report: @escaping (Error) -> Void) { self.report = report }

    /// Any error on the connection ends it; the first one is the reason given.
    func errorCaught(context: ChannelHandlerContext, error: Error) {
        report(error)
        context.close(promise: nil)
    }
}

/// Runs the command on the session channel and passes its bytes to the transport.
private final class CommandHandler: ChannelDuplexHandler {
    typealias InboundIn = SSHChannelData
    typealias OutboundIn = SSHChannelData
    typealias OutboundOut = SSHChannelData

    private let command: String
    private weak var owner: SSHTransport?

    /// Keeps the command to run and the transport to report to.
    init(command: String, owner: SSHTransport) {
        self.command = command
        self.owner = owner
    }

    /// The command can end its output while its input is still open, and the exit code comes after.
    func handlerAdded(context: ChannelHandlerContext) {
        _ = context.channel.setOption(ChannelOptions.allowRemoteHalfClosure, value: true)
    }

    /// The channel is open: the command is asked for, then input may flow.
    func channelActive(context: ChannelHandlerContext) {
        let request = SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true)
        let channel = context.channel
        let owner = self.owner
        context.triggerUserOutboundEvent(request).whenComplete { result in
            switch result {
            case .success: owner?.commandStarted(on: channel)
            case .failure: channel.close(promise: nil)
            }
        }
        context.fireChannelActive()
    }

    /// Output and error output of the command.
    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let message = unwrapInboundIn(data)
        guard case .byteBuffer(let buffer) = message.data else { return }
        let bytes = Data(buffer.readableBytesView)
        switch message.type {
        case .channel: owner?.received(bytes)
        case .stdErr: owner?.receivedError(bytes)
        default: break
        }
    }

    /// The exit code, and the end of the output.
    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        switch event {
        case let status as SSHChannelRequestEvent.ExitStatus:
            owner?.exited(Int32(status.exitStatus))
        case is SSHChannelRequestEvent.ExitSignal:
            // A command killed by a signal has no code; shells report it as above 128.
            owner?.exited(129)
        case ChannelEvent.inputClosed:
            context.close(promise: nil)
        default:
            context.fireUserInboundEventTriggered(event)
        }
    }

    /// The command's channel closed.
    func channelInactive(context: ChannelHandlerContext) {
        owner?.commandEnded()
        context.fireChannelInactive()
    }

    /// An error on the command's channel ends it.
    func errorCaught(context: ChannelHandlerContext, error: Error) {
        context.close(promise: nil)
    }
}
