// swift-tools-version: 6.0
// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import PackageDescription

// Products of the filter engine, https://github.com/GioBar00/aspis-engine
let engine = Target.Dependency.product(name: "AspisEngine", package: "aspis-engine")
let pageScriptlets = Target.Dependency.product(name: "AspisPageScriptlets", package: "aspis-engine")
let webKitTesting = Target.Dependency.product(name: "AspisWebKitTesting", package: "aspis-engine")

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
        .library(name: "AspisModel", targets: ["AspisModel"]),
        .library(name: "AspisExtensionKit", targets: ["AspisExtensionKit"]),
        .library(name: "AspisDNS", targets: ["AspisDNS"]),
        .library(name: "AspisShieldRuntime", targets: ["AspisShieldRuntime"]),
        .library(name: "AspisPacketTunnel", targets: ["AspisPacketTunnel"])
    ],
    // The filter engine has versions of its own. After raising this one, run scripts/refresh-scriptlet-snapshot.sh --render-only.
    dependencies: [
        .package(url: "https://github.com/GioBar00/aspis-engine", revision: "2d7b3c967fd2f1816cb6c816eafc7121d89326a1")
    ],
    targets: [
        .target(
            name: "AspisModel",
            dependencies: [.product(name: "AspisRuleSlots", package: "aspis-engine")]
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
            dependencies: ["AspisModel", engine, "AspisDNS"],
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
            dependencies: ["AspisCore", engine, pageScriptlets]
        ),
        .testTarget(
            name: "AspisCoreTests",
            dependencies: ["AspisCore", engine, pageScriptlets]
        ),
        .testTarget(
            name: "AspisDNSTests",
            dependencies: ["AspisModel", "AspisDNS", "AspisCore", engine, "AspisPacketTunnel", "AspisShieldControl", "AspisShieldRuntime"]
        ),
        .testTarget(
            name: "AspisAITests",
            dependencies: ["AspisModel", "AspisCore", engine, "AspisDNS"]
        ),
        .testTarget(
            name: "AspisAddOnTests",
            dependencies: ["AspisModel", "AspisCore", engine]
        ),
        .testTarget(
            name: "AspisUpdaterTests",
            dependencies: ["AspisModel", "AspisCore", engine, "AspisDNS", "AspisExtensionKit"]
        ),
        .testTarget(
            name: "WebKitCompilationTests",
            dependencies: ["AspisModel", "AspisCore", engine, webKitTesting, "AspisShieldControl"]
        )
    ]
)
