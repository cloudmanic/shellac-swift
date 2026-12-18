//
// TerminalPictureCells.swift
// Shellac
//
// Created on 2026-12-18.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import ShellacKit
import SwiftTerm
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// What the Mac and iPhone terminal views share for pictures: the cell size Core tells
/// programs, and which picture sits in a cell the person touched.
extension TerminalView {
    /// The size of one cell in points, from the grid the view fits now.
    var cellSizeInPoints: CGSize? {
        let grid = terminalDimensions
        guard grid.cols > 0, grid.rows > 0 else { return nil }
        let frame = getOptimalFrameSize()
        #if os(macOS)
        // The frame counts a classic scroll bar beside the grid; overlay scroll bars take no room.
        let bar = scrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        #else
        let bar: CGFloat = 0
        #endif
        let size = CGSize(width: (frame.width - bar) / CGFloat(grid.cols), height: frame.height / CGFloat(grid.rows))
        return size.width > 0 && size.height > 0 ? size : nil
    }

    /// Core's `display` value for an attach: the theme's colors, and the cell size in screen
    /// pixels. Core answers a program's color and cell-size questions with it, so agents pick
    /// readable colors and size the pictures they draw to the real cells.
    func coreDisplay(foreground: String, background: String, cursor: String, scale: CGFloat) -> JSONValue {
        var display: [String: JSONValue] = [
            "fg": .string(foreground),
            "bg": .string(background),
            "cursor": .string(cursor),
        ]
        if let cell = cellSizeInPoints {
            display["cell"] = [.number((cell.width * scale).rounded()), .number((cell.height * scale).rounded())]
        }
        return .object(display)
    }

    /// The grid cell at a point in the view, counted from the top-left of what is shown.
    /// `top` is where the shown rows start, which a scroll view moves as it scrolls.
    func cell(at point: CGPoint, top: CGFloat) -> (column: Int, row: Int)? {
        guard let size = cellSizeInPoints else { return nil }
        let column = Int(floor(point.x / size.width))
        let row = Int(floor((point.y - top) / size.height))
        let grid = terminalDimensions
        guard column >= 0, row >= 0, column < grid.cols, row < grid.rows else { return nil }
        return (column, row)
    }

    /// The id of the picture drawn in a cell of the screen, or nil when the cell holds no
    /// picture. A program marks each cell a picture covers with a placeholder character
    /// whose color is the picture's id.
    func pictureID(column: Int, row: Int) -> UInt32? {
        guard let rows = terminalContentSnapshot(region: .viewport)?.rows, row < rows.count else { return nil }
        let cells = rows[row].cells
        guard column < cells.count else { return nil }
        let cell = cells[column]
        guard cell.text.unicodeScalars.first?.value == TerminalPictures.placeholderScalar else { return nil }
        switch cell.attribute.fg {
        case .trueColor(let red, let green, let blue):
            return UInt32(red) << 16 | UInt32(green) << 8 | UInt32(blue)
        case .ansi256(let code):
            return UInt32(code)
        default:
            return nil
        }
    }
}
