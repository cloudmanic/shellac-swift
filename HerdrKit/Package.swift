// swift-tools-version: 6.0
//
// Package.swift
// Herdr Plus
//
// Created on 2026-12-10.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import PackageDescription

// The platform-neutral core of Herdr Plus. Every target here builds for macOS and iOS,
// so the iPhone app can reuse all of it.
let package = Package(
    name: "HerdrKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "HerdrKit", targets: ["HerdrKit"])
    ],
    targets: [
        .target(name: "HerdrProtocol"),
        .target(name: "HerdrTransport"),
        .target(name: "HerdrSession", dependencies: ["HerdrProtocol", "HerdrTransport"]),
        .target(name: "HerdrLayout", dependencies: ["HerdrProtocol", "HerdrSession"]),
        .target(name: "HerdrWorktrees", dependencies: ["HerdrProtocol", "HerdrSession"]),
        .target(name: "HerdrChat", dependencies: ["HerdrProtocol", "HerdrSession"]),
        .target(name: "HerdrFiles", dependencies: ["HerdrProtocol", "HerdrSession"]),
        .target(name: "HerdrTheme"),
        .target(name: "HerdrConfig"),
        .target(
            name: "HerdrKit",
            dependencies: [
                "HerdrProtocol", "HerdrTransport", "HerdrSession", "HerdrLayout",
                "HerdrWorktrees", "HerdrTheme", "HerdrConfig", "HerdrChat", "HerdrFiles",
            ]
        ),
        .testTarget(
            name: "HerdrKitTests",
            dependencies: [
                "HerdrProtocol", "HerdrTransport", "HerdrSession", "HerdrLayout",
                "HerdrWorktrees", "HerdrTheme", "HerdrConfig", "HerdrChat", "HerdrFiles",
            ]
        ),
    ],
    swiftLanguageModes: [.v5]
)
