//
// AgentUsageView.swift
// Shellac
//
// Created on 2026-12-20.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Charts
import ShellacKit
import SwiftUI

/// The Agent Usage page. It fills the right side of the window in place of a space, the way
/// Settings does: one card for each Claude account on the person's machines, with how much
/// of each plan limit is used next to how much of its time has gone by.
struct AgentUsageView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var usage: AgentUsageStore
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(SwiftUI.Color(theme.interface.divider)).frame(height: 1)
            ScrollView {
                // The pace marks and reset times move with the clock.
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    content(now: context.date)
                        .frame(maxWidth: 920)
                        .padding(24)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .background(SwiftUI.Color(theme.interface.content))
        .task {
            usage.showSaved()
            while !Task.isCancelled {
                await usage.refresh()
                try? await Task.sleep(for: AgentUsageStore.shownInterval)
            }
        }
    }

    /// The title, when the numbers were read, and the buttons.
    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Agent Usage")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                Group {
                    if usage.checking {
                        Text("Checking your machines…")
                    } else if let last = usage.lastCheck {
                        Text("Updated ") + Text(last, style: .relative) + Text(" ago")
                    } else {
                        Text("Your Claude accounts, from every machine")
                    }
                }
                .font(.caption)
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
            }
            Spacer()
            if usage.checking { ProgressView().controlSize(.small) }
            Button { Task { await usage.refresh() } } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .disabled(usage.checking)
            .help("Ask every machine again")
            Button("Done") { model.closeUsage() }
                .keyboardShortcut(.cancelAction)
                .help("Back to the space  ⎋")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    /// The cards, the machines that have no account, and how to read the page.
    private func content(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            if usage.accounts.isEmpty { empty }
            ForEach(usage.accounts) { account in
                UsageAccountCard(account: account, points: usage.history[account.id] ?? [], now: now)
            }
            if !usage.gaps.isEmpty { gaps }
            Text("Each machine asks Anthropic for its own numbers, and its Claude sign-in stays on it. The small line on a bar shows how much of the time has gone by: use that stays left of it lasts until the reset.")
                .font(.caption)
                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// What shows before the first account is found.
    @ViewBuilder private var empty: some View {
        VStack(spacing: 10) {
            if usage.lastCheck == nil {
                ProgressView()
                Text("Checking your machines…")
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
            } else {
                Image(systemName: "person.crop.circle.badge.questionmark")
                    .font(.system(size: 34))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                Text("No Claude accounts found")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                Text("Sign in to Claude Code on one of your machines, and its account shows here.")
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    /// The machines that are not counted, and why.
    private var gaps: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Not counted")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
            ForEach(usage.gaps) { gap in
                HStack(spacing: 6) {
                    Image(systemName: "minus.circle")
                    Text(gap.machine).foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                    Text(gap.reason)
                }
                .font(.callout)
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
            }
        }
    }
}

/// The colors of the limits. Each limit keeps its own color in the bars and the chart, and
/// a bar turns orange, then red, as it nears its end.
private struct UsagePalette {
    let theme: Theme

    /// The color of one limit.
    func tint(_ kind: UsageLimit.Kind) -> SwiftUI.Color {
        switch kind {
        case .session: return ansi(6, or: theme.status.done)
        case .weekly: return SwiftUI.Color(theme.interface.accent)
        case .weeklyModel: return ansi(5, or: theme.status.working)
        }
    }

    /// The color of a bar: the limit's own color, or a warning color near the end.
    func fill(_ limit: UsageLimit, report: UsageReport) -> SwiftUI.Color {
        if limit.percent >= report.critical { return SwiftUI.Color(theme.status.error) }
        if limit.percent >= report.warning { return SwiftUI.Color(theme.status.blocked) }
        return tint(limit.kind)
    }

    /// One of the terminal's colors, which the themes already balance for light and dark.
    private func ansi(_ index: Int, or fallback: HexColor) -> SwiftUI.Color {
        SwiftUI.Color(theme.terminal.ansi.indices.contains(index) ? theme.terminal.ansi[index] : fallback)
    }
}

/// One Claude account: who it is, the machines that use it, a bar for each limit and the
/// week drawn as a line.
private struct UsageAccountCard: View {
    let account: AgentUsageStore.Account
    let points: [AgentUsageStore.Point]
    let now: Date
    @Environment(\.theme) private var theme

    var body: some View {
        let palette = UsagePalette(theme: theme)
        VStack(alignment: .leading, spacing: 20) {
            heading
            if let report = account.report {
                HStack(alignment: .top, spacing: 28) {
                    UsageMeter(title: "5-hour limit", limit: report.limit(.session), kind: .session, report: report, now: now)
                    ForEach(report.limits.filter { $0.kind != .session }) { limit in
                        UsageMeter(title: limit.title, limit: limit, kind: limit.kind, report: report, now: now)
                    }
                }
                if let weekly = report.limit(.weekly), weekly.resetsAt != nil {
                    Rectangle().fill(SwiftUI.Color(theme.interface.divider)).frame(height: 1)
                    UsageWeekChart(points: points, weekly: weekly, model: report.limit(.weeklyModel), now: now, palette: palette)
                }
            } else {
                Text("No numbers yet.")
                    .font(.callout)
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
            }
            if let note = account.note {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "exclamationmark.circle")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(note)
                        if let checked = account.checkedAt {
                            Text("These numbers are from ") + Text(checked, style: .relative) + Text(" ago.")
                        }
                    }
                }
                .font(.callout)
                .foregroundStyle(SwiftUI.Color(theme.status.blocked))
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
        .background(SwiftUI.Color(theme.interface.elevated), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(SwiftUI.Color(theme.interface.border).opacity(0.7)))
        .shadow(color: .black.opacity(theme.isDark ? 0 : 0.05), radius: 8, y: 2)
    }

    /// The account's picture, name, machines and plan.
    private var heading: some View {
        HStack(spacing: 12) {
            Text(initial)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(
                    LinearGradient(colors: [SwiftUI.Color(theme.interface.accent), UsagePalette(theme: theme).tint(.weeklyModel)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: Circle()
                )
            VStack(alignment: .leading, spacing: 3) {
                Text(account.info.email ?? account.info.name ?? "Claude account")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textPrimary))
                    .textSelection(.enabled)
                Label(AgentUsageStore.list(account.machines), systemImage: "desktopcomputer")
                    .font(.caption)
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
            }
            Spacer()
            if let plan = account.info.plan {
                Text(plan)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(SwiftUI.Color(theme.interface.accent))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(SwiftUI.Color(theme.interface.accent).opacity(0.14), in: Capsule())
            }
        }
    }

    /// The first letter of the account's name, for its picture.
    private var initial: String {
        let name = account.info.name ?? account.info.email ?? "C"
        return name.prefix(1).uppercased()
    }
}

/// One limit: the percent used, a bar with a mark for the time gone by, and when it resets.
private struct UsageMeter: View {
    let title: String
    /// Nil when the account has no window open for the limit.
    let limit: UsageLimit?
    let kind: UsageLimit.Kind
    let report: UsageReport
    let now: Date
    @Environment(\.theme) private var theme

    var body: some View {
        let palette = UsagePalette(theme: theme)
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Circle().fill(palette.tint(kind)).frame(width: 7, height: 7)
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                    .lineLimit(1)
            }
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(limit.map { "\(Int($0.percent.rounded()))" } ?? "0")
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(SwiftUI.Color(limit == nil ? theme.interface.textTertiary : theme.interface.textPrimary))
                Text("%")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                Spacer(minLength: 6)
                pace
            }
            bar(palette)
            Text(resets)
                .font(.caption)
                .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(help)
    }

    /// How much of the window has gone by, from 0 to 100.
    private var elapsed: Double? { limit?.elapsedPercent(at: now) }

    /// The bar: the part used, and a mark at the time gone by.
    private func bar(_ palette: UsagePalette) -> some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(SwiftUI.Color(theme.interface.textTertiary).opacity(0.18))
                    .frame(height: 8)
                if let limit, limit.percent > 0 {
                    Capsule()
                        .fill(palette.fill(limit, report: report).gradient)
                        .frame(width: max(8, width * min(limit.percent, 100) / 100), height: 8)
                }
                if let elapsed {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(SwiftUI.Color(theme.interface.textPrimary).opacity(0.75))
                        .frame(width: 2, height: 16)
                        .offset(x: min(max(0, width * elapsed / 100 - 1), width - 2))
                }
            }
            .frame(height: 16)
        }
        .frame(height: 16)
    }

    /// A word on how the use compares with the time gone by.
    @ViewBuilder private var pace: some View {
        if let limit, let elapsed {
            let ahead = limit.percent - elapsed
            let (word, color): (String, HexColor) = ahead > 5 ? ("Over pace", theme.status.blocked)
                : ahead < -5 ? ("Under pace", theme.status.done) : ("On pace", theme.interface.textSecondary)
            Text(word)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(SwiftUI.Color(color))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(SwiftUI.Color(color).opacity(0.13), in: Capsule())
                .fixedSize()
        }
    }

    /// When the limit starts over, in words.
    private var resets: String {
        guard let limit else { return "Not in use right now" }
        guard let date = limit.resetsAt else { return " " }
        let left = date.timeIntervalSince(now)
        if left <= 0 { return "Resets now" }
        if left < 86400 {
            let hours = Int(left) / 3600, minutes = (Int(left) % 3600) / 60
            return hours > 0 ? "Resets in \(hours)h \(minutes)m" : "Resets in \(max(1, minutes))m"
        }
        return "Resets " + date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    /// The numbers in full, for the pointer.
    private var help: String {
        guard let limit else { return "\(title): no window is open." }
        var text = "\(title): \(String(format: "%.1f", limit.percent))% used"
        if let elapsed { text += ", \(Int(elapsed.rounded()))% of the time gone" }
        return text
    }
}

/// The week of the all-models limit, and of the model limit when there is one, against a
/// dashed line for even use: a line that stays under it lasts the week.
private struct UsageWeekChart: View {
    let points: [AgentUsageStore.Point]
    let weekly: UsageLimit
    let model: UsageLimit?
    let now: Date
    let palette: UsagePalette
    @Environment(\.theme) private var theme

    var body: some View {
        let end = weekly.resetsAt ?? now
        let start = end.addingTimeInterval(-weekly.window)
        let shown = points.filter { $0.date >= start && $0.date <= end }
        let modelName = model?.model ?? "Model"
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Text("This week")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
                Spacer()
                key("All models", color: palette.tint(.weekly))
                if model != nil { key(modelName, color: palette.tint(.weeklyModel)) }
                key("Even pace", color: SwiftUI.Color(theme.interface.textTertiary), dashed: true)
            }
            Chart {
                LineMark(x: .value("Time", start), y: .value("Used", 0), series: .value("Line", "pace"))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                LineMark(x: .value("Time", end), y: .value("Used", 100), series: .value("Line", "pace"))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                ForEach(shown) { point in
                    if let value = point.weekly {
                        AreaMark(x: .value("Time", point.date), y: .value("Used", value))
                            .foregroundStyle(LinearGradient(colors: [palette.tint(.weekly).opacity(0.28), palette.tint(.weekly).opacity(0.02)],
                                                            startPoint: .top, endPoint: .bottom))
                            .interpolationMethod(.monotone)
                        LineMark(x: .value("Time", point.date), y: .value("Used", value), series: .value("Line", "all"))
                            .foregroundStyle(palette.tint(.weekly))
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.monotone)
                    }
                    if model != nil, let value = point.model {
                        LineMark(x: .value("Time", point.date), y: .value("Used", value), series: .value("Line", "model"))
                            .foregroundStyle(palette.tint(.weeklyModel))
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.monotone)
                    }
                }
                RuleMark(x: .value("Now", min(max(now, start), end)))
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary).opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                PointMark(x: .value("Time", min(max(now, start), end)), y: .value("Used", weekly.percent))
                    .foregroundStyle(palette.tint(.weekly))
                    .symbolSize(44)
            }
            .chartXScale(domain: start...end)
            .chartYScale(domain: 0...100)
            .chartYAxis {
                AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(SwiftUI.Color(theme.interface.divider))
                    AxisValueLabel {
                        if let number = value.as(Int.self) { Text("\(number)%") }
                    }
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                        .foregroundStyle(SwiftUI.Color(theme.interface.divider))
                    AxisValueLabel(format: .dateTime.weekday(.abbreviated))
                        .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
                }
            }
            .frame(height: 160)
            if shown.count < 2 {
                Text("The line fills in as Shellac reads the numbers, every 10 minutes while it runs.")
                    .font(.caption)
                    .foregroundStyle(SwiftUI.Color(theme.interface.textTertiary))
            }
        }
    }

    /// One entry of the chart's key.
    private func key(_ name: String, color: SwiftUI.Color, dashed: Bool = false) -> some View {
        HStack(spacing: 5) {
            if dashed {
                HStack(spacing: 2) { ForEach(0..<3) { _ in Rectangle().fill(color).frame(width: 3, height: 1.5) } }
            } else {
                Capsule().fill(color).frame(width: 12, height: 3)
            }
            Text(name)
                .font(.caption)
                .foregroundStyle(SwiftUI.Color(theme.interface.textSecondary))
        }
    }
}
