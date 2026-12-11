//
// HerdrKit.swift
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

// One import for an app: `import HerdrKit` brings in every module of the core.
@_exported import HerdrConfig
@_exported import HerdrLayout
@_exported import HerdrChat
@_exported import HerdrFiles
@_exported import HerdrProtocol
@_exported import HerdrSession
@_exported import HerdrTheme
@_exported import HerdrTransport
@_exported import HerdrWorktrees

/// A layout tab. The short name `Tab` collides with SwiftUI's.
public typealias LayoutTab = HerdrLayout.Tab
/// A terminal record from Core. The short name `Terminal` collides with the terminal view library's.
public typealias CoreTerminal = HerdrProtocol.Terminal
