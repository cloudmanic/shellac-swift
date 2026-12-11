//
// TabOrder.swift
// Herdr Plus
//
// Created on 2026-12-11.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Foundation

/// The arithmetic of moving a tab by dragging. A "slot" is a gap between tabs: slot 0 is
/// before the first tab and slot `count` is after the last.
public enum TabOrder {
    /// The slot under a pointer, given where each tab starts and ends. A tab's middle is
    /// the line between the slot before it and the slot after it.
    public static func slot(at x: Double, spans: [ClosedRange<Double>]) -> Int {
        spans.filter { ($0.lowerBound + $0.upperBound) / 2 < x }.count
    }

    /// True when dropping the item into the slot changes the order. The two slots next to
    /// an item leave it where it is.
    public static func changes(from index: Int, toSlot slot: Int) -> Bool {
        slot != index && slot != index + 1
    }

    /// Returns the items with one of them moved into a slot.
    public static func moved<T>(_ items: [T], from index: Int, toSlot slot: Int) -> [T] {
        guard items.indices.contains(index), changes(from: index, toSlot: slot) else { return items }
        var next = items
        let item = next.remove(at: index)
        next.insert(item, at: min(max(slot > index ? slot - 1 : slot, 0), next.count))
        return next
    }

    /// Where to draw the drop line for a slot: in the middle of the gap, or just outside
    /// the first or last tab.
    public static func lineX(slot: Int, spans: [ClosedRange<Double>], edge: Double) -> Double? {
        guard !spans.isEmpty, (0...spans.count).contains(slot) else { return nil }
        if slot == 0 { return spans[0].lowerBound - edge }
        if slot == spans.count { return spans[slot - 1].upperBound + edge }
        return (spans[slot - 1].upperBound + spans[slot].lowerBound) / 2
    }
}
