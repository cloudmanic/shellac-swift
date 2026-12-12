//
// ShellacKit.swift
// Shellac
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

// One import for an app: `import ShellacKit` brings in every module of the core.
@_exported import ShellacConfig
@_exported import ShellacLayout
@_exported import ShellacChat
@_exported import ShellacFiles
@_exported import ShellacProtocol
@_exported import ShellacSession
@_exported import ShellacTheme
@_exported import ShellacTransport
@_exported import ShellacWorktrees

/// A layout tab. The short name `Tab` collides with SwiftUI's.
public typealias LayoutTab = ShellacLayout.Tab
/// A terminal record from Core. The short name `Terminal` collides with the terminal view library's.
public typealias CoreTerminal = ShellacProtocol.Terminal
