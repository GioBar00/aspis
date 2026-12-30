// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@_exported import AspisRuleSlots
import Foundation

/// What Aspis adds to the slots: its extensions, their names, and where they share files.
public extension ContentBlockerSlot {
    static let appBundleIdentifier = "dev.barbiero.aspis"
    static let webExtensionBundleIdentifier = "dev.barbiero.aspis.web-extension"
    static let dnsProxyBundleIdentifier = "dev.barbiero.aspis.dns-proxy"
    /// Default iOS/iPadOS App Group identifier; macOS resolves the team-prefixed ID via `Info.plist`.
    static let appGroupIdentifier = "group.dev.barbiero.aspis"

    /// Resolves the active App Group identifier from `Info.plist` (`AspisAppGroupIdentifier`),
    /// falling back to the default `group.dev.barbiero.aspis` for SwiftPM unit tests.
    static func resolvedAppGroupIdentifier(bundle: Bundle = .main) -> String {
        buildSetting(bundle.object(forInfoDictionaryKey: "AspisAppGroupIdentifier")) ?? appGroupIdentifier
    }

    /// The name under which the app reaches the DNS extension of one build on the Mac: `NEMachServiceName` in the extension's `Info.plist`.
    /// Each build has its own, because macOS starts a new extension while the one it replaces may still hold its name, and then
    /// nobody could reach the new one. It begins with the App Group, or the sandbox would not let the app connect.
    /// - Parameter build: Nil for builds until 32, which all had the same name.
    static func dnsProxyMachServiceName(build: String?, bundle: Bundle = .main) -> String {
        let name = "\(resolvedAppGroupIdentifier(bundle: bundle)).dns-proxy"
        return build.map { "\(name).\($0)" } ?? name
    }

    #if os(macOS)
    /// The name the DNS extension itself listens to.
    static func ownDNSProxyMachServiceName(bundle: Bundle = .main) -> String? {
        let extensionInfo = bundle.object(forInfoDictionaryKey: "NetworkExtension") as? [String: Any]
        return buildSetting(extensionInfo?["NEMachServiceName"])
    }
    #endif

    /// A value Xcode wrote to `Info.plist`, or nil if it is missing, empty or a variable that was not filled in.
    private static func buildSetting(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty, !text.contains("$(")
        else { return nil }
        return text
    }

    var extensionBundleIdentifier: String {
        "\(Self.appBundleIdentifier).blocker-\(rawValue)"
    }

    var displayName: String {
        switch self {
        case .ads: "Aspis: Ads"
        case .privacy: "Aspis: Privacy"
        case .security: "Aspis: Security"
        case .annoyances: "Aspis: Annoyances"
        case .custom: "Aspis: Custom & Unbreak"
        }
    }

    var systemImage: String {
        switch self {
        case .ads: "rectangle.slash"
        case .privacy: "eye.slash"
        case .security: "exclamationmark.shield"
        case .annoyances: "hand.raised"
        case .custom: "slider.horizontal.3"
        }
    }

    var compiledFileName: String {
        "slot-\(rawValue).json"
    }
}
