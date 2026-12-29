// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// What lies in iCloud, each part in a record of its own. The names are for ever: records of released versions have them.
public enum SyncedPart: String, CaseIterable, Codable, Sendable {
    /// Lists, own rules, add-ons and so on.
    case choices
    /// They say something about what someone visits, so they have a switch of their own.
    case websites
    /// Many like to tell their devices apart by the colour, so it has a switch of its own too.
    case theme

    private static let websitesKeys = ["allowlistedDomains", "websiteExceptions", "redirects"]
    private static let rulesKey = "customRulesText"

    /// A backup, without what belongs to one device: whether the DNS Shield is on (the system asks on each device), the domains
    /// of its network, its mode, and when it updated last.
    func value(of configuration: AspisConfiguration) -> SyncedValue {
        ownFields(of: Self.backup(of: configuration))
    }

    /// Without what belongs to another part or to one device, also when an earlier version put it into the record.
    private func ownFields(of whole: SyncedValue) -> SyncedValue {
        var value = whole
        switch self {
        case .websites:
            return .object(Dictionary(uniqueKeysWithValues: Self.websitesKeys.map { ($0, value[$0] ?? .array([])) }))
        case .theme:
            return .object(["interfaceSettings": .object((value["interfaceSettings"]?["theme"]).map { ["theme": $0] } ?? [:])])
        case .choices:
            for key in ["schemaVersion", "exportedAt"] + Self.websitesKeys { value[key] = nil }
            for (group, keys) in [
                "updatePolicy": ["lastSyncAttemptAt", "lastSuccessfulSyncAt"],
                "dnsShieldSettings": ["isEnabled", "networkDNSDomains"],
                "interfaceSettings": ["isAdvanced", "theme"],
            ] {
                for key in keys { value[group]?[key] = nil }
            }
            return value
        }
    }

    /// See `SyncedValue.rebased(from:onto:)`.
    func rebase(_ own: SyncedValue, from seen: SyncedValue, onto cloud: SyncedValue) -> SyncedValue {
        var result = own.rebased(from: seen, onto: cloud)
        if case .string(let ownRules)? = own[Self.rulesKey], case .string(let oldRules)? = seen[Self.rulesKey],
           case .string(let cloudRules)? = cloud[Self.rulesKey] {
            result[Self.rulesKey] = .string(SyncedValue.rebaseLines(ownRules, from: oldRules, onto: cloudRules))
        }
        return result
    }

    private static func backup(of configuration: AspisConfiguration) -> SyncedValue {
        // Only our own types, which always encode.
        (try? decoder.decode(SyncedValue.self, from: encoder.encode(AspisBackup(from: configuration)))) ?? .object([:])
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// The settings with these parts in place of their own, checked like a backup that someone restores.
    static func adopt(_ parts: [SyncedPart: SyncedValue], in configuration: AspisConfiguration) throws -> AspisConfiguration {
        let whole = parts.reduce(backup(of: configuration)) { $0.overlaid(by: $1.key.ownFields(of: $1.value)) }
        let backup = try decoder.decode(AspisBackup.self, from: encoder.encode(whole))
        var result = configuration
        try AspisStore.changes(of: backup)(&result)
        return result
    }

    // MARK: - In the record

    static func pack(_ value: SyncedValue) throws -> Data {
        try (encoder.encode(value) as NSData).compressed(using: .zlib) as Data
    }

    static func unpack(_ data: Data) throws -> SyncedValue {
        try decoder.decode(SyncedValue.self, from: (data as NSData).decompressed(using: .zlib) as Data)
    }
}
