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
        .library(name: "HerdrKit", targets: ["HerdrKit"]),
        // The SSH carrier is its own product, so the Mac app, which uses the system `ssh`,
        // does not carry the networking libraries.
        .library(name: "HerdrSSH", targets: ["HerdrSSH"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-nio", from: "2.65.0"),
        .package(url: "https://github.com/apple/swift-nio-ssh", from: "0.9.0"),
        .package(url: "https://github.com/apple/swift-nio-transport-services", from: "1.20.0"),
        .package(url: "https://github.com/apple/swift-crypto", from: "3.0.0"),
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
            name: "HerdrSSH",
            dependencies: [
                "HerdrTransport",
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOSSH", package: "swift-nio-ssh"),
                .product(name: "NIOTransportServices", package: "swift-nio-transport-services"),
                .product(name: "Crypto", package: "swift-crypto"),
            ]
        ),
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
                "HerdrWorktrees", "HerdrTheme", "HerdrConfig", "HerdrChat", "HerdrFiles", "HerdrSSH",
            ]
        ),
    ],
    swiftLanguageModes: [.v5]
)
