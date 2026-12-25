//
// PictureFiles.swift
// Shellac
//
// Created on 2026-12-24.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import CoreGraphics
import Foundation
import ShellacKit
import SwiftTerm

/// Finds the file behind a small picture that an agent drew in a terminal.
@MainActor
enum PictureFiles {
    /// The full-size picture and its file's name, from the first of the paths whose file holds
    /// the same picture as `drawn`. Nil when none does, such as when the file is gone or changed.
    static func original(of drawn: CGImage, paths: [String], folder: String?, session: MachineSession) async -> (image: CGImage, name: String)? {
        for path in paths {
            guard let full = PicturePaths.absolute(path, folder: folder),
                  let data = try? await FileBrowser.readBytes(path: full, session: session) else { continue }
            // Decoding a large picture takes long enough to be felt on the main thread.
            let image = await Task.detached { PastedPictures.fullSize(data, ifCopiedTo: drawn) }.value
            if let image { return (image, (path as NSString).lastPathComponent) }
        }
        return nil
    }
}

extension TerminalView {
    /// The picture paths in the text above a shown row, the nearest first. The text may have
    /// scrolled off the top, so rows of history count too.
    func picturePaths(aboveRow row: Int) -> [String] {
        guard let top = terminalContentSnapshot(region: .viewport)?.capturedRange.lowerBound else { return [] }
        let bottom = top + row
        guard let rows = terminalContentSnapshot(region: .rows(max(0, bottom - 100)..<bottom + 1))?.rows else { return [] }
        return PicturePaths.find(in: rows.map(\.text))
    }
}
