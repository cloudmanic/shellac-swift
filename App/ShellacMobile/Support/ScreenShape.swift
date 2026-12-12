//
// ScreenShape.swift
// Shellac
//
// Created on 2026-12-12.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import SwiftUI

/// Where the top of a space screen puts its name, its tabs and its buttons. It follows where
/// the system keeps its status items, so that no band at the top is spent on them alone.
enum SpaceChrome: Equatable {
    /// A narrow screen: the system's bar holds the name and the buttons.
    case bar
    /// A wide screen: there is no system bar, and one row holds the name, the tabs and the buttons.
    case row
    /// The status items run down one side, as on an iPhone Duo held wide. The system puts the
    /// bar's buttons under them, and the row holds the name and the tabs.
    case strip
}

/// What the app needs to know of the screen it is on, to lay out its top and its spaces list.
struct ScreenShape: Equatable {
    var size: CGSize = .zero
    /// True when the status items take a strip down one side of the screen and not the other.
    var sideStrip = false

    /// True when the screen is taller than it is wide.
    var upright: Bool { size.height > size.width }

    /// Reads the shape from the area the whole app is laid out in.
    init(_ area: GeometryProxy) {
        size = area.size
        sideStrip = abs(area.safeAreaInsets.trailing - area.safeAreaInsets.leading) > 40
    }

    /// A shape for before the screen is measured.
    init() {}

    /// The layout of a space screen's top for this screen and width.
    func chrome(width: UserInterfaceSizeClass?) -> SpaceChrome {
        if sideStrip { return .strip }
        return width == .compact ? .bar : .row
    }
}

extension EnvironmentValues {
    /// The layout of a space screen's top. The root view sets it for the screen the app is on.
    @Entry var spaceChrome: SpaceChrome = .bar
    /// True when the screen shows the spaces list beside a space. A view inside the list
    /// cannot tell from its own width, which is narrow on every screen.
    @Entry var listBesideSpace = false
}
