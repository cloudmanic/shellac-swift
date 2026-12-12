//
// MachineCloudStore.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation
import HerdrKit

/// Where the machine list that the person's devices share is kept: their iCloud account.
/// A machine added on one device then shows on the others.
final class MachineCloudStore {
    /// Called on the main thread when another device changed the list.
    var onChange: (() -> Void)?

    private static let key = "machines"
    private let file: URL?
    private var observer: NSObjectProtocol?
    private var timer: Timer?
    private var lastSeen: Date?
    private var lastData: Data?

    /// Opens the shared list. Nil when this run does not share: a run with its own settings
    /// folder must not change the person's real list.
    init?() {
        let environment = ProcessInfo.processInfo.environment
        var file: URL?
        #if DEBUG
        // A plain file stands in for iCloud, so two test runs can share a list.
        if let path = environment["HERDR_PLUS_CLOUD_FILE"], !path.isEmpty { file = URL(fileURLWithPath: path) }
        #endif
        if file == nil, let home = environment["HERDR_PLUS_HOME"], !home.isEmpty { return nil }
        self.file = file
        if file != nil {
            lastSeen = modified
            timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.checkFile() }
        } else {
            observer = NotificationCenter.default.addObserver(
                forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: NSUbiquitousKeyValueStore.default, queue: .main
            ) { [weak self] _ in self?.onChange?() }
            // Asks iCloud for the newest list now; the answer comes as a change notice.
            NSUbiquitousKeyValueStore.default.synchronize()
            // iCloud does not promise a notice for each change, so the list is also looked at
            // from time to time.
            lastData = NSUbiquitousKeyValueStore.default.data(forKey: Self.key)
            timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.checkStore() }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        timer?.invalidate()
    }

    /// The shared list as it is now.
    func read() -> MachineCloud {
        let data = file.map { try? Data(contentsOf: $0) } ?? NSUbiquitousKeyValueStore.default.data(forKey: Self.key)
        return data.flatMap { try? JSONDecoder().decode(MachineCloud.self, from: $0) } ?? MachineCloud()
    }

    /// Replaces the shared list.
    func write(_ cloud: MachineCloud) {
        guard let data = try? JSONEncoder().encode(cloud) else { return }
        if let file {
            try? data.write(to: file, options: .atomic)
            lastSeen = modified
        } else {
            NSUbiquitousKeyValueStore.default.set(data, forKey: Self.key)
            lastData = data
        }
    }

    /// Reports a change of the iCloud list that came without a notice.
    private func checkStore() {
        NSUbiquitousKeyValueStore.default.synchronize()
        let now = NSUbiquitousKeyValueStore.default.data(forKey: Self.key)
        guard now != lastData else { return }
        lastData = now
        onChange?()
    }

    /// When the stand-in file last changed.
    private var modified: Date? {
        file.flatMap { try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date }
    }

    /// Reports a change of the stand-in file that another run made.
    private func checkFile() {
        let now = modified
        guard now != lastSeen else { return }
        lastSeen = now
        onChange?()
    }
}
