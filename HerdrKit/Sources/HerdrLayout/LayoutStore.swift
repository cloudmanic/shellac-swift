//
// LayoutStore.swift
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Combine
import Foundation
import HerdrProtocol
import HerdrSession

/// One machine's layout, kept in step with the copy stored in that machine's Core. Every
/// client of the same Core reads and writes the same document, which is what keeps two
/// devices showing the same spaces.
@MainActor
public final class LayoutStore: ObservableObject {
    @Published public private(set) var document = LayoutDocument()
    /// False until the first read from Core finishes, so the UI can show loading instead of "empty".
    @Published public private(set) var loaded = false
    @Published public private(set) var lastError: String?

    public let session: MachineSession
    private var version = 0
    private var cancellable: AnyCancellable?
    /// Changes are saved one at a time, in order, so each save sees the version the one before produced.
    private var saveChain: Task<Void, Never>?

    /// Binds a store to a machine and starts following its connection and document events.
    public init(session: MachineSession) {
        self.session = session
        cancellable = session.notices.sink { [weak self] notice in
            Task { @MainActor in self?.handle(notice) }
        }
    }

    /// Reads the layout again whenever it may have changed without us seeing the change.
    private func handle(_ notice: SessionNotice) {
        switch notice {
        case .connected:
            Task { await self.load() }
        case .documentChanged(let name) where name == layoutDocumentName:
            Task { await self.load() }
        default:
            break
        }
    }

    /// Reads the document from Core. A copy that is not newer than ours is ignored, because
    /// Core also sends a change event for our own writes.
    public func load() async {
        do {
            let result = try await session.getDocument(layoutDocumentName)
            if loaded, result.version <= version { return }
            version = result.version
            if let value = result.value, !value.isNull {
                document = try value.decode(LayoutDocument.self)
            } else {
                document = LayoutDocument()
            }
            loaded = true
            lastError = nil
        } catch {
            lastError = "\(error)"
        }
    }

    /// Applies a change now and saves it to Core. If another client saved first, the newest
    /// copy is read and the same change is applied to it, so neither client's edit is lost.
    public func mutate(_ change: @escaping (inout LayoutDocument) -> Void) {
        change(&document)
        let previous = saveChain
        saveChain = Task { [weak self] in
            await previous?.value
            await self?.save(applying: change)
        }
    }

    /// Waits until every queued save has finished. Used before closing and in tests.
    public func flush() async {
        await saveChain?.value
    }

    /// Writes the document, retrying on a version conflict.
    private func save(applying change: (inout LayoutDocument) -> Void) async {
        for _ in 0..<6 {
            do {
                let value = try JSONValue.from(document)
                version = try await session.setDocument(layoutDocumentName, value: value, version: version)
                lastError = nil
                return
            } catch let error as RPCError where error.kind == "conflict" {
                do {
                    let latest = try await session.getDocument(layoutDocumentName)
                    version = latest.version
                    var merged = (try? latest.value?.decode(LayoutDocument.self)) ?? LayoutDocument()
                    change(&merged)
                    document = merged
                } catch {
                    lastError = "\(error)"
                    return
                }
            } catch {
                // Offline: the change stays in memory and the next successful save carries it.
                lastError = (error as? LocalizedError)?.errorDescription ?? "\(error)"
                return
            }
        }
    }

    // MARK: - Terminal binding

    /// The live terminal shown in a pane, found by its pane label.
    public func terminal(forPane paneID: String) -> Terminal? {
        session.terminals.values.first { $0.labels?[LayoutLabels.pane] == paneID && $0.isLive }
    }

    /// Live terminals that are in no pane of this layout: started outside the app, or left
    /// behind when their pane was removed by another client.
    public var unsortedTerminals: [Terminal] {
        let panes = document.allPaneIDs
        return session.terminals.values
            .filter { $0.isLive }
            .filter { t in
                guard let pane = t.labels?[LayoutLabels.pane] else { return true }
                return !panes.contains(pane)
            }
            .sorted { ($0.createdMs ?? 0) < ($1.createdMs ?? 0) }
    }

    /// The labels that place a terminal in a pane.
    public static func labels(space: String, tab: String, pane: String) -> [String: String] {
        [LayoutLabels.space: space, LayoutLabels.tab: tab, LayoutLabels.pane: pane]
    }
}
