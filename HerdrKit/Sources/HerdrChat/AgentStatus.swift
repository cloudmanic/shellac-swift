//
// AgentStatus.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// What an agent's conversation says about its own setup: the model, the effort, the git
/// branch it works on and how full its context is.
public struct AgentStatus: Equatable, Sendable {
    /// The model's id from the newest answer, such as `claude-opus-5-5`.
    public var model: String?
    /// The model's name as the agent printed it after a change. It is used until the next
    /// answer, because an answer is the only record that carries the id.
    public var announcedModel: String?
    public var effort: String?
    public var branch: String?
    /// The tokens the newest answer was given to read, which is how full the context is.
    public var contextTokens: Int?

    /// The efforts a person can choose, lowest first.
    public static let efforts = ["low", "medium", "high", "xhigh", "max"]

    /// Makes an empty status.
    public init() {}

    /// The model's name for people: "Opus 5.5" for `claude-opus-5-5-20261101`.
    public var modelName: String? {
        if let announcedModel { return announcedModel }
        guard let model else { return nil }
        return Self.name(forModel: model)
    }

    /// Turns a model id into a name. The parts of the version are joined with dots, and a
    /// date at the end is left out.
    public static func name(forModel id: String) -> String {
        var parts = id.split(separator: "-").map(String.init)
        if parts.first == "claude" { parts.removeFirst() }
        let words = parts.filter { Int($0) == nil }
        let numbers = parts.filter { Int($0) != nil && $0.count < 6 }
        guard !words.isEmpty else { return id }
        let name = words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        return numbers.isEmpty ? name : name + " " + numbers.joined(separator: ".")
    }

    /// The most tokens the model can read. The conversation file does not say it, so it is
    /// worked out: models from version 5 on read a million, and so does any model that is
    /// seen to hold more than the two hundred thousand of the older ones.
    public var contextWindow: Int {
        let id = (model ?? "").lowercased()
        let version = id.split(separator: "-").compactMap { Int($0) }.first { $0 < 100 } ?? 0
        let large = version >= 5 || id.contains("[1m]") || (contextTokens ?? 0) > 200_000
        return large ? 1_000_000 : 200_000
    }

    /// How full the context is, from 0 to 100, or nil before the first answer.
    public var contextPercent: Int? {
        guard let contextTokens else { return nil }
        return min(100, contextTokens * 100 / contextWindow)
    }

    /// Takes in what the agent printed after a command: a new model or a new effort.
    mutating func read(commandOutput text: String) {
        if let range = text.range(of: "Set model to ") {
            let rest = text[range.upperBound...]
            let name = rest.hasPrefix("`") ? rest.dropFirst().prefix { $0 != "`" } : rest.prefix { $0 != "<" && $0 != "\n" }
            var clean = String(name).components(separatedBy: " and saved").first ?? String(name)
            if let cut = clean.range(of: " (") { clean = String(clean[..<cut.lowerBound]) }
            if !clean.isEmpty { announcedModel = clean.trimmingCharacters(in: .whitespaces) }
        }
        if let range = text.range(of: "Set effort level to ") {
            let word = String(text[range.upperBound...].prefix { $0.isLetter })
            if Self.efforts.contains(word) { effort = word }
        }
    }
}
