// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// The five semantic Safari Content Blocker extension slots used by Aspis.
///
/// Apple limits each Safari Content Blocker extension to 150,000 rules, and an iPhone also its memory.
/// Sharding across five semantic slots yields up to 750,000 native WebKit
/// rules and allows Aspis to reload only slots whose compiled SHA-256 changed.
public enum ContentBlockerSlot: String, CaseIterable, Codable, Sendable, Identifiable, Hashable {
    case ads
    case privacy
    case security
    case annoyances
    case custom

    public static let maxRulesPerSlot = 150_000
    /// How large the file of a blocker may be. An iPhone stops a blocker that uses more than 40 MB, and handing Safari a file takes
    /// twice its size, however it is done (measured on an iPhone 12 Pro Max with iOS 27.2: 2 MB and two copies). Neither the Mac nor
    /// the simulator has this limit. The rest is for older iPhones and for what is added to a finished file.
    public static let maxBytesPerSlot = 16_000_000
    public static let appBundleIdentifier = "dev.barbiero.aspis"
    public static let webExtensionBundleIdentifier = "dev.barbiero.aspis.web-extension"
    public static let dnsProxyBundleIdentifier = "dev.barbiero.aspis.dns-proxy"
    /// Default iOS/iPadOS App Group identifier; macOS resolves the team-prefixed ID via `Info.plist`.
    public static let appGroupIdentifier = "group.dev.barbiero.aspis"

    /// Resolves the active App Group identifier from `Info.plist` (`AspisAppGroupIdentifier`),
    /// falling back to the default `group.dev.barbiero.aspis` for SwiftPM unit tests.
    public static func resolvedAppGroupIdentifier(bundle: Bundle = .main) -> String {
        buildSetting(bundle.object(forInfoDictionaryKey: "AspisAppGroupIdentifier")) ?? appGroupIdentifier
    }

    /// The name under which the app reaches the DNS extension of one build on the Mac: `NEMachServiceName` in the extension's `Info.plist`.
    /// Each build has its own, because macOS starts a new extension while the one it replaces may still hold its name, and then
    /// nobody could reach the new one. It begins with the App Group, or the sandbox would not let the app connect.
    /// - Parameter build: Nil for builds until 32, which all had the same name.
    public static func dnsProxyMachServiceName(build: String?, bundle: Bundle = .main) -> String {
        let name = "\(resolvedAppGroupIdentifier(bundle: bundle)).dns-proxy"
        return build.map { "\(name).\($0)" } ?? name
    }

    #if os(macOS)
    /// The name the DNS extension itself listens to.
    public static func ownDNSProxyMachServiceName(bundle: Bundle = .main) -> String? {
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

    public var id: String { rawValue }

    public var extensionBundleIdentifier: String {
        "\(Self.appBundleIdentifier).blocker-\(rawValue)"
    }

    public var displayName: String {
        switch self {
        case .ads: "Aspis: Ads"
        case .privacy: "Aspis: Privacy"
        case .security: "Aspis: Security"
        case .annoyances: "Aspis: Annoyances"
        case .custom: "Aspis: Custom & Unbreak"
        }
    }

    public var systemImage: String {
        switch self {
        case .ads: "rectangle.slash"
        case .privacy: "eye.slash"
        case .security: "exclamationmark.shield"
        case .annoyances: "hand.raised"
        case .custom: "slider.horizontal.3"
        }
    }

    public var compiledFileName: String {
        "slot-\(rawValue).json"
    }
}
