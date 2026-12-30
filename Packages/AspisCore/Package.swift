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
        .library(name: "AspisShieldControl", targets: ["AspisShieldControl"]),
        .library(name: "AspisEngine", targets: ["AspisEngine", "AspisRuleSlots"]),
        .library(name: "AspisModel", targets: ["AspisModel"]),
        .library(name: "AspisExtensionKit", targets: ["AspisExtensionKit"]),
        .library(name: "AspisDNS", targets: ["AspisDNS"]),
        .library(name: "AspisShieldRuntime", targets: ["AspisShieldRuntime"]),
        .library(name: "AspisPacketTunnel", targets: ["AspisPacketTunnel"])
    ],
    targets: [
        // The five groups of rules, each in a blocker of its own. Apart from the engine, because the blockers know them and have to stay small.
        .target(
            name: "AspisRuleSlots"
        ),
        // Filter lists go in as text, rules for Safari and for the web extension come out. It loads, stores and shows nothing, and
        // knows nothing else of Aspis, so that it can have a repository of its own.
        .target(
            name: "AspisEngine",
            dependencies: ["AspisRuleSlots"]
        ),
        .target(
            name: "AspisModel",
            dependencies: ["AspisRuleSlots"]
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
            name: "AspisShieldRuntime",
            dependencies: ["AspisModel", "AspisDNS"]
        ),
        // The iPhone's VPN. Only its extension may link this: Apple's review may take its code for a VPN in any other app, also on the Mac.
        .target(
            name: "AspisPacketTunnel",
            dependencies: ["AspisModel", "AspisDNS", "AspisShieldRuntime"]
        ),
        // The app, Aspis: Extra's Swift side and the snapshot tool. The content blockers and DNS extensions stay
        // small and use only the modules above.
        .target(
            name: "AspisCore",
            dependencies: ["AspisModel", "AspisEngine", "AspisDNS"],
            resources: [
                .process("Storage/Resources"),
                .process("Localizable.xcstrings")
            ]
        ),
        // Starts and stops the DNS Shield. Only for apps that have it: the App Store version for iPhone must not even contain this code.
        .target(
            name: "AspisShieldControl",
            dependencies: ["AspisModel", "AspisDNS", "AspisCore"]
        ),
        .executableTarget(
            name: "aspis-scriptlet-snapshot",
            dependencies: ["AspisCore", "AspisEngine"]
        ),
        .testTarget(
            name: "AspisEngineTests",
            dependencies: ["AspisEngine"]
        ),
        .testTarget(
            name: "AspisCoreTests",
            dependencies: ["AspisCore", "AspisEngine"]
        ),
        .testTarget(
            name: "AspisDNSTests",
            dependencies: ["AspisModel", "AspisDNS", "AspisCore", "AspisEngine", "AspisPacketTunnel", "AspisShieldControl", "AspisShieldRuntime"]
        ),
        .testTarget(
            name: "AspisAITests",
            dependencies: ["AspisModel", "AspisCore", "AspisEngine", "AspisDNS"]
        ),
        .testTarget(
            name: "AspisAddOnTests",
            dependencies: ["AspisModel", "AspisCore", "AspisEngine"]
        ),
        .testTarget(
            name: "AspisUpdaterTests",
            dependencies: ["AspisModel", "AspisCore", "AspisEngine", "AspisDNS", "AspisExtensionKit"]
        ),
        .testTarget(
            name: "WebKitCompilationTests",
            dependencies: ["AspisModel", "AspisCore", "AspisEngine", "AspisShieldControl"]
        )
    ]
)
