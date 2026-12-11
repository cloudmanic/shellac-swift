//
// MachineLinks.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// Another machine, as one machine's Herdr Core is to know it.
public struct LinkPeer: Equatable, Sendable {
    /// The name the machine gets in every Core's list, so agents use one name everywhere.
    public var name: String
    /// What `ssh` is given to reach it.
    public var address: String
    /// The Core session to use there; nil for its default.
    public var session: String?

    /// Describes a machine to link to.
    public init(name: String, address: String, session: String? = nil) {
        self.name = name
        self.address = address
        self.session = session
    }
}

/// What one machine answered about itself and about the machines it was asked to reach.
public struct LinkProbe: Equatable, Sendable {
    /// One `ssh` try: its exit code and its last line of output.
    public struct Try: Equatable, Sendable {
        public var code: Int
        public var text: String

        /// Describes one try.
        public init(code: Int, text: String) {
            self.code = code
            self.text = text
        }
    }

    /// The machine's own host name, to tell that a link ends at the right machine.
    public var host = ""
    /// The names in Core's list that Herdr Plus put there.
    public var owned: [String] = []
    /// Core's list: each machine's name and what `ssh` is given to reach it.
    public var known: [String: String] = [:]
    /// The names in Core's list that Core is connected to right now.
    public var live: Set<String> = []
    /// The tries, by peer name.
    public var tries: [String: Try] = [:]
}

/// Keeps each machine's Herdr Core aware of the other machines. Herdr Plus only tests
/// `ssh` between machines and edits Core's list; it never sets up keys.
public enum MachineLinks {
    /// How many seconds one `ssh` try may take.
    public static let tryLimit = 12
    /// The exit code of a try that was stopped at the time limit.
    public static let stoppedCode = 143

    /// The peers that still need an `ssh` try. A peer that Core is connected to at the
    /// same address is known to work, and a try could make a key agent ask the person.
    public static func untested(probe: LinkProbe, peers: [LinkPeer]) -> [LinkPeer] {
        peers.filter { !(probe.live.contains($0.name) && probe.known[$0.name] == $0.address) }
    }

    /// A name that is safe in a terminal address such as `stowe/t7`.
    public static func name(for display: String) -> String {
        let mapped = display.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let name = String(mapped).split(separator: "-", omittingEmptySubsequences: true).joined(separator: "-")
        return name.isEmpty ? "machine" : name
    }

    /// The first shell lines of both scripts: where `hc` is, and which session it serves.
    private static func preamble(session: String?) -> [String] {
        var lines = ["PATH=\"$HOME/.local/bin:$PATH\"; export PATH"]
        if let session, !session.isEmpty { lines.append("HC_SESSION=\(FileBrowser.quoted(session)); export HC_SESSION") }
        // The names Herdr Plus added are kept beside Core's list, one file per session, so
        // a machine the person added by hand is never removed.
        lines.append("d=\"$HOME/.herdr-plus/links\"; f=\"$d/\(session.flatMap { $0.isEmpty ? nil : name(for: $0) } ?? "default")\"")
        return lines
    }

    /// The shell lines that ask a machine for its host name, the names Herdr Plus added,
    /// Core's list, and one `ssh` try per peer. The tries run side by side, and none can
    /// ask a question.
    public static func probeScript(peers: [LinkPeer], session: String?) -> String {
        var lines = preamble(session: session)
        lines += [
            "printf 'HPSELF\\t%s\\n' \"$(hostname)\"",
            "printf 'HPOWN\\t%s\\n' \"$(cat \"$f\" 2>/dev/null | tr '\\n' ' ')\"",
            "printf 'HPLIST\\t%s\\n' \"$(hc machine ls --json 2>/dev/null | tr -d '\\n')\"",
            // Each try writes its own file, so answers that end at the same moment cannot mix.
            "w=$(mktemp -d) || exit 0",
            // `ssh` can wait without end when a key agent wants the person's approval, so
            // each try has a time limit of its own.
            "t() { ssh -o BatchMode=yes -o ConnectTimeout=6 \"$2\" hostname > \"$w/$3.o\" 2>&1 </dev/null & p=$!; ( sleep \(tryLimit); kill $p 2>/dev/null ) >/dev/null 2>&1 & k=$!; wait $p; c=$?; kill $k 2>/dev/null; printf 'HPTRY\\t%s\\t%s\\t%s\\n' \"$1\" \"$c\" \"$(tail -1 \"$w/$3.o\" | tr '\\t\\r' '  ')\" > \"$w/$3\"; rm -f \"$w/$3.o\"; }",
        ]
        for (index, peer) in peers.enumerated() { lines.append("t \(FileBrowser.quoted(peer.name)) \(FileBrowser.quoted(peer.address)) \(index) &") }
        lines += ["wait", "cat \"$w\"/* 2>/dev/null", "rm -rf \"$w\"", "exit 0"]
        return lines.joined(separator: "\n")
    }

    /// Reads what the probe script printed.
    public static func parseProbe(_ output: String) -> LinkProbe {
        var probe = LinkProbe()
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            switch parts.first {
            case "HPSELF" where parts.count == 2: probe.host = parts[1]
            case "HPOWN" where parts.count == 2: probe.owned = parts[1].split(separator: " ").map(String.init)
            case "HPLIST" where parts.count == 2:
                struct List: Decodable { struct Machine: Decodable { var name: String; var target: String?; var state: String? }; var machines: [Machine] }
                for machine in (try? JSONDecoder().decode(List.self, from: Data(parts[1].utf8)))?.machines ?? [] {
                    probe.known[machine.name] = machine.target ?? ""
                    if machine.state == "connected" { probe.live.insert(machine.name) }
                }
            case "HPTRY" where parts.count == 4:
                probe.tries[parts[1]] = .init(code: Int(parts[2]) ?? 1, text: parts[3].trimmingCharacters(in: .whitespaces))
            default: break
            }
        }
        return probe
    }

    /// What to change in one machine's list: the names to remove and the peers to add.
    /// A peer is added only when `ssh` reached it. A name is removed only when Herdr Plus
    /// added it and it is no longer wanted, or its address changed. A link that stops
    /// working stays, and Core shows it as not connected.
    public static func plan(probe: LinkProbe, peers: [LinkPeer], reachable: Set<String>) -> (remove: [String], add: [LinkPeer]) {
        let wanted = Dictionary(peers.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        var remove: [String] = []
        for name in probe.owned where probe.known[name] != nil {
            if let peer = wanted[name], probe.known[name] == peer.address { continue }
            remove.append(name)
        }
        let add = peers.filter { peer in
            guard reachable.contains(peer.name) else { return false }
            if remove.contains(peer.name) { return true }
            return probe.known[peer.name] == nil && !probe.known.values.contains(peer.address)
        }
        return (remove, add)
    }

    /// The shell lines that change a machine's list, and print one `HPADD` line per add.
    public static func applyScript(remove: [String], add: [LinkPeer], session: String?) -> String {
        var lines = preamble(session: session)
        lines += [
            "mkdir -p \"$d\"; touch \"$f\"",
            "r() { hc machine rm \"$1\" >/dev/null 2>&1 </dev/null; grep -v -x -F -e \"$1\" \"$f\" > \"$f.tmp\"; mv \"$f.tmp\" \"$f\"; }",
            "a() { n=$1; shift; o=$(hc machine add \"$@\" --name \"$n\" 2>&1 </dev/null); c=$?; [ $c -eq 0 ] && echo \"$n\" >> \"$f\"; printf 'HPADD\\t%s\\t%s\\t%s\\n' \"$n\" \"$c\" \"$(printf '%s' \"$o\" | tail -1 | tr '\\t\\r' '  ')\"; }",
        ]
        for name in remove { lines.append("r \(FileBrowser.quoted(name))") }
        for peer in add {
            let session = peer.session.flatMap { $0.isEmpty ? nil : " --session \(FileBrowser.quoted($0))" } ?? ""
            lines.append("a \(FileBrowser.quoted(peer.name)) \(FileBrowser.quoted(peer.address))\(session)")
        }
        lines.append("exit 0")
        return lines.joined(separator: "\n")
    }

    /// The adds that failed, by peer name, with Core's last line of output.
    public static func parseApply(_ output: String) -> [String: String] {
        var failed: [String: String] = [:]
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            if parts.count == 4, parts[0] == "HPADD", parts[2] != "0" { failed[parts[1]] = parts[3] }
        }
        return failed
    }

    /// What a failed `ssh` try means and what the person does about it, in plain words.
    public static func advice(error: String, from: String, to: String, address: String) -> String {
        let text = error.lowercased()
        if text.contains("no answer in") { return "The try from \(from) did not end. A key agent on \(from) may be waiting for you to approve the key on its screen." }
        if text.contains("permission denied") { return "\(to) does not accept a key from \(from). Add \(from)'s public key on \(to)." }
        if text.contains("host key verification") { return "\(from) has not met \(to) yet. On \(from), run `ssh \(address)` one time and answer yes." }
        if text.contains("connection refused") { return "\(to) does not accept SSH at this address. Check the address, and that Remote Login is on." }
        if text.contains("could not resolve") { return "\(from) does not know the name `\(address)`. Give \(to) an address that works from \(from)." }
        if text.contains("timed out") { return "\(to) did not answer \(from) at `\(address)`." }
        return "On \(from), make `ssh \(address)` work with no password."
    }
}
