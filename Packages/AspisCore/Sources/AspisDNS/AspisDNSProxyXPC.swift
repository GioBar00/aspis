// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

#if os(macOS)
import Security

/// XPC interface exported by the macOS `AspisDNSProxy` System Extension (`NEMachServiceName`)
/// and consumed by the sandboxed `Aspis` host app.
@objc public protocol AspisDNSProxyXPCProtocol {
    /// Returns JSON-encoded `DNSShieldSnapshot` from the live DNS proxy pipeline.
    func getSnapshot(reply: @escaping @Sendable (Data?) -> Void)

    /// Pushes the compiled `dns-blocklist.bin` (`ADNS` v1) and `config.json`. Replies whether the
    /// extension now filters with them.
    func updateRules(blocklistBinary: Data?, configJSON: Data?, reply: @escaping @Sendable (Bool) -> Void)

    /// Clears the ephemeral in-memory DNS query log.
    func clearLog(reply: @escaping @Sendable (Bool) -> Void)
}

/// Shared keys stored in `NEDNSProxyProviderProtocol.providerConfiguration` so the System Extension
/// has immediate initial settings on boot even before an XPC client connects.
public enum AspisDNSProxyConfigKey {
    public static let settingsJSON = "aspis.dnsSettingsJSON"
    public static let allowlistDomains = "aspis.allowlistDomains"
}

/// Code signing requirements for the two ends of the XPC connection. The system checks them against the
/// running process on every message, which a check by process ID cannot do safely.
public enum XPCPeerRequirement {
    /// Signed through Apple by the same team as this process, with exactly this identifier. `nil` if this
    /// process has no team, in which case no peer can be trusted.
    public static func sameTeam(identifier: String) -> String? {
        teamIdentifier().map { requirement(identifier: identifier, team: $0) }
    }

    /// The App Store replaces our certificate with one of Apple's, which does not name the team. What names it there is the app ID in
    /// the entitlements: macOS starts nothing with an app ID that Apple has not given to whoever signed it.
    static func requirement(identifier: String, team: String) -> String {
        """
        anchor apple generic and identifier "\(identifier)" and (certificate leaf[subject.OU] = "\(team)" \
        or entitlement["com.apple.application-identifier"] = "\(team).\(identifier)")
        """
    }

    private static func teamIdentifier() -> String? {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
              SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
                == errSecSuccess,
              let team = (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String,
              !team.isEmpty
        else { return nil }
        return team
    }
}
#endif

/// IPC command sent from the Aspis app to the running DNS NetworkExtension.
public enum DNSShieldIPCRequest: String, Codable, Sendable {
    case getSnapshot
    case reloadRules
    case clearLog
}
