//
// AgentUsage.swift
// Shellac
//
// Created on 2026-12-20.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// One plan limit of a Claude account: how much of it is used and when it starts over.
public struct UsageLimit: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// The limit that starts over five hours after the first message.
        case session
        /// The weekly limit for every model together.
        case weekly
        /// The weekly limit for one model, such as Fable.
        case weeklyModel
    }

    public var kind: Kind
    /// The model a weekly limit is for, such as "Fable"; nil for the others.
    public var model: String?
    /// How much is used, from 0 to 100.
    public var percent: Double
    public var resetsAt: Date?

    /// Describes one limit.
    public init(kind: Kind, model: String? = nil, percent: Double, resetsAt: Date?) {
        self.kind = kind
        self.model = model
        self.percent = percent
        self.resetsAt = resetsAt
    }

    public var id: String { kind.rawValue + (model ?? "") }

    /// The name people see.
    public var title: String {
        switch kind {
        case .session: return "5-hour limit"
        case .weekly: return "Weekly · all models"
        case .weeklyModel: return "Weekly · \(model ?? "one model")"
        }
    }

    /// How long one window of the limit lasts.
    public var window: TimeInterval { kind == .session ? 5 * 3600 : 7 * 86400 }

    /// When the current window began, worked out from when it ends.
    public var startsAt: Date? { resetsAt.map { $0.addingTimeInterval(-window) } }

    /// How much of the window has gone by, from 0 to 100, or nil without a reset time.
    /// Use at the same pace as the clock and the two numbers stay equal.
    public func elapsedPercent(at now: Date) -> Double? {
        guard let resetsAt else { return nil }
        let left = resetsAt.timeIntervalSince(now)
        return min(100, max(0, (1 - left / window) * 100))
    }
}

/// What Anthropic said about one account's limits.
public struct UsageReport: Codable, Equatable, Sendable {
    /// The session limit first, then the weekly ones.
    public var limits: [UsageLimit]
    /// The percent at which Claude starts to warn, and the one it calls critical.
    public var warning: Double
    public var critical: Double

    /// Makes a report.
    public init(limits: [UsageLimit], warning: Double = 75, critical: Double = 90) {
        self.limits = limits
        self.warning = warning
        self.critical = critical
    }

    /// The limit of one kind, when the account has it.
    public func limit(_ kind: UsageLimit.Kind) -> UsageLimit? { limits.first { $0.kind == kind } }
}

/// Who a Claude sign-in belongs to.
public struct UsageAccount: Codable, Equatable, Sendable {
    /// Anthropic's id for the account. Machines with the same id share one set of limits.
    public var id: String
    public var email: String?
    public var name: String?
    public var organization: String?
    /// The plan in words, such as "Max 20x".
    public var plan: String?

    /// Describes an account.
    public init(id: String, email: String? = nil, name: String? = nil, organization: String? = nil, plan: String? = nil) {
        self.id = id
        self.email = email
        self.name = name
        self.organization = organization
        self.plan = plan
    }
}

/// What one machine said about its Claude sign-in.
public struct UsageProbe: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        /// The sign-in was read but Anthropic was not asked.
        case found
        /// Anthropic answered with the account's limits.
        case ok(UsageReport)
        /// Claude Code is not signed in on the machine.
        case signedOut
        /// The sign-in is past its time. Claude renews it the next time it runs there.
        case expired
        /// Anthropic said no: the HTTP status and its message.
        case refused(Int, String)
        /// The machine could not reach Anthropic; the text says why.
        case unreachable(String)
    }

    public var account: UsageAccount?
    /// When the machine's sign-in stops working, when it said.
    public var expiresAt: Date?
    public var state: State
    /// The plan's name from Anthropic's profile of the account, such as "Ultra". Nil when
    /// the profile was not asked for or did not answer; `account.plan` then has the plan
    /// the stored sign-in knows, which names only its kind.
    public var profilePlan: String?

    /// Describes what a machine said.
    public init(account: UsageAccount?, expiresAt: Date?, state: State, profilePlan: String? = nil) {
        self.account = account
        self.expiresAt = expiresAt
        self.state = state
        self.profilePlan = profilePlan
    }

    /// True when the sign-in can still be used at `now`. A sign-in that gives no time is
    /// tried, because only Anthropic can say.
    public func isUsable(at now: Date) -> Bool {
        guard state == .found || state.report != nil else { return false }
        guard let expiresAt else { return true }
        return expiresAt > now
    }
}

extension UsageProbe.State {
    /// The report, when Anthropic gave one.
    public var report: UsageReport? {
        if case .ok(let report) = self { return report }
        return nil
    }
}

/// Reads a Claude Code sign-in on a machine and asks Anthropic how much of each plan limit
/// is used, the way Claude Code's `/usage` does. The sign-in never leaves the machine: the
/// machine asks Anthropic itself and sends back only the account and the numbers.
public enum AgentUsage {
    /// The shell lines a machine runs. Without `ask`, they only say whose sign-in is there
    /// and until when; with it, they also ask Anthropic for the numbers and for the account's
    /// profile, which is the only place that names the plan exactly.
    ///
    /// Claude Code keeps its sign-in in the macOS keychain, in a file, or in both, and only
    /// one of them is current, so the one that lasts longest is used. A keychain that is
    /// locked to a program started over SSH just gives nothing.
    public static func script(ask: Bool) -> String {
        """
        PATH="$HOME/.local/bin:/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:$PATH"; export PATH
        tok=""; exp=0; acct=""; tier=""; sub=""
        consider() {
          part=$(printf '%s' "$1" | tr -d '\\n' | sed -n 's/.*"claudeAiOauth"[[:space:]]*:[[:space:]]*{\\([^}]*\\)}.*/\\1/p')
          t=$(printf '%s' "$part" | sed -n 's/.*"accessToken"[[:space:]]*:[[:space:]]*"\\([^"]*\\)".*/\\1/p')
          [ -n "$t" ] || return 0
          e=$(printf '%s' "$part" | sed -n 's/.*"expiresAt"[[:space:]]*:[[:space:]]*\\([0-9]*\\).*/\\1/p')
          [ -n "$e" ] || e=0
          [ -z "$tok" ] || [ "$e" -gt "$exp" ] || return 0
          tok=$t; exp=$e
          acct=$(printf '%s' "$part" | sed -n 's/.*"accountUuid"[[:space:]]*:[[:space:]]*"\\([^"]*\\)".*/\\1/p')
          tier=$(printf '%s' "$part" | sed -n 's/.*"rateLimitTier"[[:space:]]*:[[:space:]]*"\\([^"]*\\)".*/\\1/p')
          sub=$(printf '%s' "$part" | sed -n 's/.*"subscriptionType"[[:space:]]*:[[:space:]]*"\\([^"]*\\)".*/\\1/p')
        }
        if command -v security >/dev/null 2>&1; then consider "$(security find-generic-password -s 'Claude Code-credentials' -w 2>/dev/null)"; fi
        [ -r "$HOME/.claude/.credentials.json" ] && consider "$(cat "$HOME/.claude/.credentials.json")"
        oa=""
        [ -r "$HOME/.claude.json" ] && oa=$(tr -d '\\n' < "$HOME/.claude.json" | sed -n 's/.*"oauthAccount"[[:space:]]*:[[:space:]]*{//p')
        field() { printf '%s' "$oa" | grep -o "\\"$1\\"[[:space:]]*:[[:space:]]*\\"[^\\"]*\\"" | head -n 1 | sed 's/^[^:]*:[[:space:]]*"//; s/"$//'; }
        [ -n "$acct" ] || acct=$(field accountUuid)
        echo "account $acct"
        echo "email $(field emailAddress)"
        echo "name $(field displayName)"
        echo "org $(field organizationName)"
        echo "tier $tier"
        echo "plan $sub"
        echo "expires $exp"
        [ -n "$tok" ] || { echo "state signed-out"; exit 0; }
        [ "$exp" -eq 0 ] || [ $((exp / 1000)) -gt "$(date +%s)" ] || { echo "state expired"; exit 0; }
        \(ask ? "" : "echo \"state found\"; exit 0")
        command -v curl >/dev/null 2>&1 || { echo "state no-curl"; exit 0; }
        ask() { printf 'Authorization: Bearer %s\\n' "$tok" | curl -sS --max-time 20 -H @- -H 'anthropic-beta: oauth-2025-04-20' -w '\\n@@status %{http_code}\\n' "https://api.anthropic.com/api/oauth/$1" 2>&1; }
        echo "@@usage"; ask usage
        echo "@@profile"; ask profile
        """
    }

    /// Reads what the script printed: `key value` lines, then each answer from Anthropic
    /// between its `@@name` line and its `@@status` line.
    public static func parse(_ text: String) -> UsageProbe {
        var fields: [String: String] = [:]
        var bodies: [String: [Substring]] = [:]
        var statuses: [String: Int] = [:]
        var section: String?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line == "@@usage" || line == "@@profile" {
                section = String(line.dropFirst(2))
                bodies[section!] = []
                continue
            }
            if line.hasPrefix("@@status ") {
                if let section { statuses[section] = Int(line.dropFirst(9).trimmingCharacters(in: .whitespaces)) }
                section = nil
                continue
            }
            if let section { bodies[section, default: []].append(line); continue }
            let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
            guard let key = parts.first, !key.isEmpty else { continue }
            fields[String(key)] = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""
        }
        func value(_ key: String) -> String? { fields[key].flatMap { $0.isEmpty ? nil : $0 } }
        func body(_ name: String) -> String { (bodies[name] ?? []).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) }

        let profilePlan = statuses["profile"] == 200 ? planName(profile: Data(body("profile").utf8)) : nil
        let account = value("account").map {
            UsageAccount(id: $0, email: value("email"), name: value("name"), organization: value("org"),
                         plan: profilePlan ?? planName(tier: value("tier"), subscription: value("plan")))
        }
        let expiresAt = value("expires").flatMap(Double.init).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0 / 1000) : nil }
        let said = body("usage")
        let status = statuses["usage"]

        let state: UsageProbe.State
        switch value("state") {
        case "signed-out": state = .signedOut
        case "expired": state = .expired
        case "found": state = .found
        case "no-curl": state = .unreachable("curl is not installed on the machine.")
        default:
            if status == 200, let report = parseReport(Data(said.utf8)) {
                state = .ok(report)
            } else if let status, status >= 100 {
                state = .refused(status, message(from: said))
            } else {
                state = .unreachable(said.split(separator: "\n").last.map(String.init) ?? "No answer.")
            }
        }
        return UsageProbe(account: account, expiresAt: expiresAt, state: state, profilePlan: profilePlan)
    }

    /// Reads Anthropic's answer. It names each limit in `limits`; an older answer without
    /// that list has one object for each limit instead.
    public static func parseReport(_ data: Data) -> UsageReport? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var limits: [UsageLimit] = []
        if let list = root["limits"] as? [[String: Any]] {
            for item in list {
                let percent = number(item["percent_precise"]) ?? number(item["percent"]) ?? 0
                let resets = date(item["resets_at"])
                switch item["kind"] as? String {
                case "session": limits.append(UsageLimit(kind: .session, percent: percent, resetsAt: resets))
                case "weekly_all": limits.append(UsageLimit(kind: .weekly, percent: percent, resetsAt: resets))
                case "weekly_scoped":
                    let model = ((item["scope"] as? [String: Any])?["model"] as? [String: Any])?["display_name"] as? String
                    limits.append(UsageLimit(kind: .weeklyModel, model: model, percent: percent, resetsAt: resets))
                default: break
                }
            }
        } else {
            let older: [(String, UsageLimit.Kind, String?)] = [
                ("five_hour", .session, nil), ("seven_day", .weekly, nil),
                ("seven_day_opus", .weeklyModel, "Opus"), ("seven_day_sonnet", .weeklyModel, "Sonnet"),
            ]
            for (key, kind, model) in older {
                guard let item = root[key] as? [String: Any] else { continue }
                let percent = number(item["utilization_precise"]) ?? number(item["utilization"]) ?? 0
                limits.append(UsageLimit(kind: kind, model: model, percent: percent, resetsAt: date(item["resets_at"])))
            }
        }
        guard !limits.isEmpty else { return nil }
        let order: [UsageLimit.Kind] = [.session, .weekly, .weeklyModel]
        limits.sort { order.firstIndex(of: $0.kind)! < order.firstIndex(of: $1.kind)! }
        let meter = root["meter"] as? [String: Any]
        return UsageReport(limits: limits, warning: number(meter?["warning"]) ?? 75, critical: number(meter?["critical"]) ?? 90)
    }

    /// The plan's name in Anthropic's profile of an account. The profile names some plans,
    /// such as "Ultra"; for the others its kind, such as `claude_max`, gives the name.
    public static func planName(profile: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: profile) as? [String: Any],
              let organization = root["organization"] as? [String: Any] else { return nil }
        if let name = organization["plan_display_name"] as? String, !name.isEmpty { return name }
        guard let kind = organization["organization_type"] as? String, kind.hasPrefix("claude_") else { return nil }
        return planName(tier: nil, subscription: String(kind.dropFirst(7)))
    }

    /// The plan the stored sign-in knows, such as "Max". It names only the plan's kind, and
    /// its tier can be older than the plan, so the profile's name is used when there is one.
    public static func planName(tier: String?, subscription: String?) -> String? {
        var plan = subscription ?? ""
        if plan.isEmpty, let tier, let range = tier.range(of: #"claude_[a-z]+"#, options: .regularExpression) {
            plan = String(tier[range].dropFirst(7))
        }
        guard !plan.isEmpty else { return nil }
        return plan.prefix(1).uppercased() + plan.dropFirst()
    }

    /// The message in an error answer, or its first line when it has none.
    private static func message(from body: String) -> String {
        if let root = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
           let error = root["error"] as? [String: Any], let text = error["message"] as? String {
            return text
        }
        return body.split(separator: "\n").first.map(String.init) ?? ""
    }

    /// A JSON number as a Double.
    private static func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }

    /// A JSON date such as `2026-12-23T11:00:00.123+00:00`.
    private static func date(_ value: Any?) -> Date? {
        guard let text = value as? String else { return nil }
        let plain = ISO8601DateFormatter()
        if let date = plain.date(from: text) { return date }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text)
    }
}
