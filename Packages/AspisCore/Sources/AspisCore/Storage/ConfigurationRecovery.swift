// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisModel
import Foundation

/// Record of a damaged `config.json` that was repaired. It stays in the configuration until the
/// user has seen it, because the repair can happen in a background task or in the Safari extension.
public struct ConfigurationRecovery: Codable, Equatable, Sendable {
    /// User data that could not be read. Raw strings, so an unknown value never breaks decoding.
    public enum LostItem: String, CaseIterable, Sendable {
        case everything
        case filterLists
        case subscriptions
        case customRules
        case allowlist
        case settings
    }

    /// Copy of the damaged file, next to `config.json`.
    public let quarantinedFileName: String
    public let recoveredAt: Date
    private let lostItemNames: [String]

    public var lostItems: [LostItem] {
        LostItem.allCases.filter { lostItemNames.contains($0.rawValue) }
    }

    init(quarantinedFileName: String, recoveredAt: Date, lostItems: Set<LostItem>) {
        self.quarantinedFileName = quarantinedFileName
        self.recoveredAt = recoveredAt
        self.lostItemNames = lostItems.map(\.rawValue).sorted()
    }
}

/// Reads whatever is still readable in a `config.json` that failed normal decoding.
///
/// Starts from the default configuration and takes over each stored value that still decodes. Where
/// one does not, its fields or entries are tried one by one, so one bad value costs only itself.
struct SalvagedConfiguration {
    private(set) var configuration = AspisConfiguration()
    private(set) var lostItems: Set<ConfigurationRecovery.LostItem> = []

    private var json: [String: Any]
    private let decoder: JSONDecoder

    init(from data: Data, decoder: JSONDecoder, encoder: JSONEncoder) {
        self.decoder = decoder
        let defaults = (try? encoder.encode(configuration)).flatMap(Self.object)
        guard let stored = Self.object(data), let defaults else {
            json = [:]
            lostItems = [.everything]
            return
        }

        json = defaults
        for key in AspisConfiguration.CodingKeys.allCases {
            guard let value = stored[key.rawValue] else { continue }
            if !takeOver(value, at: [key.rawValue]), let item = key.lostItem {
                lostItems.insert(item)
            }
        }
        // Items from a repair the user has not seen yet belong in the new notice too.
        lostItems.formUnion(configuration.pendingRecovery?.lostItems ?? [])
    }

    /// Returns whether the whole value was taken over.
    private mutating func takeOver(_ value: Any, at path: [String]) -> Bool {
        if store(value, at: path) { return true }
        if let fields = value as? [String: Any] {
            for (name, field) in fields { _ = takeOver(field, at: path + [name]) }
        } else if let entries = value as? [Any] {
            let readable = entries.filter { store([$0], at: path) }
            if !readable.isEmpty { _ = store(readable, at: path) }
        }
        return false
    }

    /// Keeps the value only if the configuration still decodes with it.
    private mutating func store(_ value: Any, at path: [String]) -> Bool {
        let candidate = Self.setting(value, at: path[...], in: json)
        guard let data = try? JSONSerialization.data(withJSONObject: candidate),
              let decoded = try? decoder.decode(AspisConfiguration.self, from: data)
        else { return false }
        json = candidate
        configuration = decoded
        return true
    }

    private static func setting(_ value: Any, at path: ArraySlice<String>, in object: [String: Any]) -> [String: Any] {
        guard let key = path.first else { return object }
        var object = object
        object[key] = path.count == 1
            ? value
            : setting(value, at: path.dropFirst(), in: object[key] as? [String: Any] ?? [:])
        return object
    }

    private static func object(_ data: Data) -> [String: Any]? {
        try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }
}

private extension AspisConfiguration.CodingKeys {
    var lostItem: ConfigurationRecovery.LostItem? {
        switch self {
        case .enabledListIDs: .filterLists
        case .customSubscriptions: .subscriptions
        case .customRulesText: .customRules
        case .allowlistedDomains, .pauseEnds, .websiteExceptions: .allowlist
        case .updatePolicy, .webExtensionSettings, .dnsShieldSettings, .aiSettings, .interfaceSettings, .addOns, .redirects: .settings
        case .schemaVersion, .isBlockingOn, .usesOwnRules, .pendingRecovery, .knownLanguages, .hiddenPartNotes: nil
        }
    }
}
