//
// CrashReporter.swift
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import AppKit
import HerdrKit

/// Offers to send the crash report macOS wrote when the app last quit unexpectedly. Nothing
/// leaves the Mac unless the person chooses to send it, and then it goes through their own
/// mail program so they see exactly what is sent.
@MainActor
final class CrashReporter: ObservableObject {
    static let shared = CrashReporter()
    static let supportEmail = "support@cloudmanic.com"

    /// The report waiting for the person's answer, if there is one.
    @Published var pending: URL?

    /// Looks for a report newer than the last look. The first run only records the time, so
    /// reports from before the app was installed are never offered.
    func start(model: AppModel) {
        let now = Date().timeIntervalSince1970
        let since = model.state.lastCrashCheck
        model.state.lastCrashCheck = now
        guard model.settings.offerCrashReports, let since else { return }
        pending = Self.newestReport(after: Date(timeIntervalSince1970: since))
    }

    /// The newest crash report of this app written after the given time.
    static func newestReport(after date: Date) -> URL? {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files
            .filter { $0.lastPathComponent.hasPrefix("Herdr Plus") && ["ips", "crash"].contains($0.pathExtension) }
            .compactMap { url -> (URL, Date)? in
                guard let changed = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, changed > date else { return nil }
                return (url, changed)
            }
            .max { $0.1 < $1.1 }?.0
    }

    /// Opens a new mail message with the report attached. If no mail program is set up, the
    /// report is shown in Finder instead so it can be sent another way.
    func send() {
        guard let report = pending else { return }
        pending = nil
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        if let service = NSSharingService(named: .composeEmail), service.canPerform(withItems: [report]) {
            service.recipients = [Self.supportEmail]
            service.subject = "Herdr Plus \(version) crash report"
            service.perform(withItems: ["The crash report is attached. What were you doing when it happened?\n\n", report])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([report])
        }
    }

    /// Shows the report in Finder so the person can read it before they decide.
    func reveal() {
        guard let report = pending else { return }
        NSWorkspace.shared.activateFileViewerSelecting([report])
    }

    /// Drops the offer. The report stays where macOS put it.
    func dismiss() {
        pending = nil
    }
}
