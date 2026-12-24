// swift-tools-version: 6.0
// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import PackageDescription

let package = Package(
    name: "AspisCore",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v18),
        .macOS(.v15),
        .visionOS(.v2)
    ],
    products: [
        .library(name: "AspisCore", targets: ["AspisCore"]),
        .library(name: "AspisModel", targets: ["AspisModel"]),
        .library(name: "AspisExtensionKit", targets: ["AspisExtensionKit"]),
        .library(name: "AspisDNS", targets: ["AspisDNS"]),
        .library(name: "AspisTunnelRuntime", targets: ["AspisTunnelRuntime"])
    ],
    targets: [
        .target(
            name: "AspisModel"
        ),
        .target(
            name: "AspisExtensionKit",
            dependencies: ["AspisModel"],
            // Safari's content blockers on macOS get no request without AppKit; see ContentBlockerExtensionHandler.
            linkerSettings: [.linkedFramework("AppKit", .when(platforms: [.macOS]))]
        ),
        .target(
            name: "AspisResolverShim",
            linkerSettings: [.linkedLibrary("resolv")]
        ),
        .target(
            name: "AspisDNS",
            dependencies: ["AspisModel", "AspisResolverShim"]
        ),
        .target(
            name: "AspisTunnelRuntime",
            dependencies: ["AspisModel", "AspisDNS"]
        ),
        // The app, Aspis: Extra's Swift side and the snapshot tool. The content blockers and DNS extensions stay
        // small and use only the modules above.
        .target(
            name: "AspisCore",
            dependencies: ["AspisModel", "AspisDNS"],
            resources: [
                .process("Storage/Resources"),
                .process("Localizable.xcstrings")
            ]
        ),
        .executableTarget(
            name: "aspis-scriptlet-snapshot",
            dependencies: ["AspisCore"]
        ),
        .testTarget(
            name: "AspisEngineTests",
            dependencies: ["AspisModel", "AspisCore"]
        ),
        .testTarget(
            name: "AspisDNSTests",
            dependencies: ["AspisModel", "AspisDNS", "AspisCore", "AspisTunnelRuntime"]
        ),
        .testTarget(
            name: "AspisAITests",
            dependencies: ["AspisModel", "AspisCore", "AspisDNS"]
        ),
        .testTarget(
            name: "AspisAddOnTests",
            dependencies: ["AspisModel", "AspisCore"]
        ),
        .testTarget(
            name: "AspisUpdaterTests",
            dependencies: ["AspisModel", "AspisCore", "AspisDNS", "AspisExtensionKit"]
        ),
        .testTarget(
            name: "WebKitCompilationTests",
            dependencies: ["AspisModel", "AspisCore"]
        )
    ]
)
