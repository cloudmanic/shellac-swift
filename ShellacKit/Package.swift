// swift-tools-version: 6.0
//
// Package.swift
// Shellac
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import PackageDescription

// The platform-neutral core of Shellac. Every target here builds for macOS and iOS,
// so the iPhone app can reuse all of it.
let package = Package(
    name: "ShellacKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "ShellacKit", targets: ["ShellacKit"]),
        // The SSH carrier is its own product, so the Mac app, which uses the system `ssh`,
        // does not carry the networking libraries.
        .library(name: "ShellacSSH", targets: ["ShellacSSH"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-nio", from: "2.65.0"),
        .package(url: "https://github.com/apple/swift-nio-ssh", from: "0.9.0"),
        .package(url: "https://github.com/apple/swift-nio-transport-services", from: "1.20.0"),
        .package(url: "https://github.com/apple/swift-crypto", from: "3.0.0"),
    ],
    targets: [
        .target(name: "ShellacProtocol"),
        .target(name: "ShellacTransport"),
        .target(name: "ShellacSession", dependencies: ["ShellacProtocol", "ShellacTransport"]),
        .target(name: "ShellacLayout", dependencies: ["ShellacProtocol", "ShellacSession"]),
        .target(name: "ShellacWorktrees", dependencies: ["ShellacProtocol", "ShellacSession"]),
        .target(name: "ShellacChat", dependencies: ["ShellacProtocol", "ShellacSession"]),
        .target(name: "ShellacFiles", dependencies: ["ShellacProtocol", "ShellacSession", "ShellacTransport"]),
        .target(name: "ShellacTheme"),
        .target(name: "ShellacConfig"),
        .target(
            name: "ShellacSSH",
            dependencies: [
                "ShellacTransport",
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOSSH", package: "swift-nio-ssh"),
                .product(name: "NIOTransportServices", package: "swift-nio-transport-services"),
                .product(name: "Crypto", package: "swift-crypto"),
            ]
        ),
        .target(
            name: "ShellacKit",
            dependencies: [
                "ShellacProtocol", "ShellacTransport", "ShellacSession", "ShellacLayout",
                "ShellacWorktrees", "ShellacTheme", "ShellacConfig", "ShellacChat", "ShellacFiles",
            ]
        ),
        .testTarget(
            name: "ShellacKitTests",
            dependencies: [
                "ShellacProtocol", "ShellacTransport", "ShellacSession", "ShellacLayout",
                "ShellacWorktrees", "ShellacTheme", "ShellacConfig", "ShellacChat", "ShellacFiles", "ShellacSSH",
            ]
        ),
    ],
    swiftLanguageModes: [.v5]
)
