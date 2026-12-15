//
// Notifier.swift
// Shellac
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import AppKit
import ShellacKit
import UserNotifications

/// Posts Mac notifications when an agent needs the person or finishes, and opens the right
/// terminal when a notification is clicked.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    /// Called with the machine and terminal of a clicked notification.
    var onOpen: ((String, String) -> Void)?
    private var center: UNUserNotificationCenter { UNUserNotificationCenter.current() }

    /// Asks once for permission to show notifications.
    func requestPermission() {
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// Decides whether a status change deserves a notification, and posts it. Nothing is
    /// posted for a terminal the person is already looking at.
    func statusChanged(model: AppModel, machineID: String, terminal: CoreTerminal, state: AgentState?) {
        updateBadge(model: model)
        guard let state else { return }
        let wanted = (state == .blocked && model.settings.notifyWhenBlocked)
            || (state == .done && model.settings.notifyWhenDone)
            || (state == .error && model.settings.notifyWhenBlocked)
        guard wanted, !model.isVisible(machineID: machineID, terminal: terminal) else { return }

        let content = UNMutableNotificationContent()
        let agent = terminal.status?.app.map(Self.agentName) ?? terminal.displayName
        switch state {
        case .blocked: content.title = "\(agent) needs you"
        case .error: content.title = "\(agent) hit an error"
        default: content.title = "\(agent) finished"
        }
        var where_ = model.machine(machineID)?.name ?? ""
        if let pane = terminal.labels?[LayoutLabels.pane], let found = model.store(machineID)?.document.location(ofPane: pane) {
            where_ = found.space.project.isEmpty ? found.space.name : "\(found.space.project) › \(found.space.name)"
        }
        content.subtitle = where_
        if let message = terminal.status?.msg, !message.isEmpty {
            content.body = message
        } else if let title = terminal.status?.title, !title.isEmpty {
            content.body = title
        }
        if model.settings.notificationSound { content.sound = .default }
        content.userInfo = ["machine": machineID, "terminal": terminal.address]
        // One notification per terminal: a newer state replaces the older one.
        let request = UNNotificationRequest(identifier: "\(machineID)/\(terminal.address)", content: content, trigger: nil)
        center.add(request)
    }

    /// Shows how many agents are waiting on the Dock icon. The count belongs to the Agents
    /// list, so with that list turned off there is no badge and nothing is counted.
    func updateBadge(model: AppModel) {
        let count = model.settings.showAgentsInbox ? model.needsYouCount : 0
        NSApp.dockTile.badgeLabel = count > 0 ? "\(count)" : nil
    }

    /// Turns an agent's own id into a name fit for a notification title.
    static func agentName(_ app: String) -> String {
        switch app {
        case "claude-code", "claude": return "Claude Code"
        case "codex": return "Codex"
        case "gemini", "gemini-cli": return "Gemini"
        case "pi": return "Pi"
        case "opencode": return "OpenCode"
        default: return app.prefix(1).uppercased() + app.dropFirst()
        }
    }

    /// Shows notifications even while the app is in front; the caller has already skipped
    /// terminals that are on screen.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    /// Opens the terminal a clicked notification is about.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let machine = info["machine"] as? String, let terminal = info["terminal"] as? String else { return }
        await MainActor.run { self.onOpen?(machine, terminal) }
    }
}
