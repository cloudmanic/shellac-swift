//
// CloudStore.swift
// Shellac
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation
import ShellacKit

/// What the person's devices share through their iCloud account: the machine list and the
/// project lists. A change made on one device then shows on the others.
final class CloudStore {
    /// One shared value, by the name it is kept under.
    enum Key: String, CaseIterable {
        case machines
        case projects
    }

    /// Called on the main thread when another device changed a shared value.
    var onChange: (() -> Void)?

    private let file: URL?
    private var observer: NSObjectProtocol?
    private var timer: Timer?
    private var lastSeen: Date?
    private var lastData: [Key: Data] = [:]

    /// Opens the shared values. Nil when this run does not share: a run with its own settings
    /// folder must not change the person's real ones.
    init?() {
        let environment = ProcessInfo.processInfo.environment
        var file: URL?
        #if DEBUG
        // A plain file stands in for iCloud, so two test runs can share.
        if let path = environment["SHELLAC_CLOUD_FILE"], !path.isEmpty { file = URL(fileURLWithPath: path) }
        #endif
        if file == nil, let home = environment["SHELLAC_HOME"], !home.isEmpty { return nil }
        self.file = file
        if file != nil {
            lastSeen = modified
            timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.checkFile() }
        } else {
            observer = NotificationCenter.default.addObserver(
                forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: NSUbiquitousKeyValueStore.default, queue: .main
            ) { [weak self] _ in self?.onChange?() }
            // Asks iCloud for the newest values now; the answer comes as a change notice.
            NSUbiquitousKeyValueStore.default.synchronize()
            // iCloud does not promise a notice for each change, so the values are also looked
            // at from time to time.
            lastData = storeData()
            timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.checkStore() }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        timer?.invalidate()
    }

    /// The shared machine list as it is now.
    func readMachines() -> MachineCloud { read(MachineCloud.self, .machines) ?? MachineCloud() }

    /// Replaces the shared machine list.
    func write(_ machines: MachineCloud) { write(machines, .machines) }

    /// Brings a device's project lists and the shared ones in line, and returns the lists
    /// the device should now have. `ledger` is the file where the device keeps the shared
    /// lists as it last left them.
    func syncProjects(order: [String], empty: [String], ledger: URL) -> SharedProjects {
        let mine = (try? Data(contentsOf: ledger)).flatMap { try? JSONDecoder().decode(SharedProjects.self, from: $0) }
        let theirs = read(SharedProjects.self, .projects)
        let result = ProjectSync.merge(order: order, empty: empty, ledger: mine, cloud: theirs, now: Date().timeIntervalSince1970)
        if result != mine, let data = try? JSONEncoder().encode(result) { try? data.write(to: ledger, options: .atomic) }
        if result != theirs { write(result, .projects) }
        return result
    }

    /// One shared value, or nil when there is none or it cannot be read.
    private func read<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        if file != nil { return try? fileValues()[key.rawValue]?.decode(T.self) }
        return NSUbiquitousKeyValueStore.default.data(forKey: key.rawValue).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    /// Replaces one shared value.
    private func write<T: Encodable>(_ value: T, _ key: Key) {
        if let file {
            var values = fileValues()
            values[key.rawValue] = try? JSONValue.from(value)
            guard let data = try? JSONEncoder().encode(values) else { return }
            try? data.write(to: file, options: .atomic)
            lastSeen = modified
        } else {
            guard let data = try? JSONEncoder().encode(value) else { return }
            NSUbiquitousKeyValueStore.default.set(data, forKey: key.rawValue)
            lastData[key] = data
        }
    }

    /// Every value in iCloud now, by key.
    private func storeData() -> [Key: Data] {
        Dictionary(uniqueKeysWithValues: Key.allCases.compactMap { key in
            NSUbiquitousKeyValueStore.default.data(forKey: key.rawValue).map { (key, $0) }
        })
    }

    /// Reports a change in iCloud that came without a notice.
    private func checkStore() {
        NSUbiquitousKeyValueStore.default.synchronize()
        let now = storeData()
        guard now != lastData else { return }
        lastData = now
        onChange?()
    }

    /// Every value in the stand-in file, by key.
    private func fileValues() -> [String: JSONValue] {
        guard let file, let data = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONDecoder().decode([String: JSONValue].self, from: data)) ?? [:]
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
