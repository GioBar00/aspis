// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisEngine
import AspisModel
import Foundation

/// Everything Aspis can rebuild from the user's settings and the filter lists.
///
/// Stored in `CompiledRules/derived-state.json`, next to the files it describes and, like them,
/// excluded from device backups. Keeping it out of `config.json` means that:
/// - a restored device never claims rules that are not there, and
/// - a damaged or unknown value here costs a recompile, never the user's settings.
public struct DerivedState: Codable, Equatable, Sendable {
    public var listStates: [String: ListSyncState] = [:]
    public var compiledSlotHashes: [ContentBlockerSlot: String] = [:]
    public var reloadedSlotHashes: [ContentBlockerSlot: String] = [:]
    public var webExtensionBundleHash: String?
    public var dnsBlocklistHash: String?
    public var lastCompilationReport: CompilationReport?
    /// `CompiledRulesRevision.current` of the app that produced the compiled files.
    public var compilerRevision: Int?
    public var compiledChoices: String?
    public var lastSyncAttemptAt: Date?
    public var lastSuccessfulSyncAt: Date?
    public var extraRunsOnEveryWebsite = false
    public var safariSwitchesSeenOn: Set<SafariSwitch> = []
}

public extension DerivedState {
    /// Decodes each field on its own: an unreadable one is dropped and rebuilt later.
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func optional<T: Decodable>(_ key: CodingKeys) -> T? {
            try? c.decodeIfPresent(T.self, forKey: key)
        }
        listStates = optional(.listStates) ?? [:]
        compiledSlotHashes = optional(.compiledSlotHashes) ?? [:]
        reloadedSlotHashes = optional(.reloadedSlotHashes) ?? [:]
        webExtensionBundleHash = optional(.webExtensionBundleHash)
        dnsBlocklistHash = optional(.dnsBlocklistHash)
        lastCompilationReport = optional(.lastCompilationReport)
        compilerRevision = optional(.compilerRevision)
        compiledChoices = optional(.compiledChoices)
        lastSyncAttemptAt = optional(.lastSyncAttemptAt)
        lastSuccessfulSyncAt = optional(.lastSuccessfulSyncAt)
        extraRunsOnEveryWebsite = optional(.extraRunsOnEveryWebsite) ?? false
        safariSwitchesSeenOn = optional(.safariSwitchesSeenOn) ?? []
    }
}

extension AspisConfiguration {
    /// The rebuildable part of this configuration, as the store writes it to its own file.
    public var derivedState: DerivedState {
        get {
            DerivedState(
                listStates: listStates,
                compiledSlotHashes: compiledSlotHashes,
                reloadedSlotHashes: reloadedSlotHashes,
                webExtensionBundleHash: webExtensionBundleHash,
                dnsBlocklistHash: dnsBlocklistHash,
                lastCompilationReport: lastCompilationReport,
                compilerRevision: compilerRevision,
                compiledChoices: compiledChoices,
                lastSyncAttemptAt: updatePolicy.lastSyncAttemptAt,
                lastSuccessfulSyncAt: updatePolicy.lastSuccessfulSyncAt,
                extraRunsOnEveryWebsite: extraRunsOnEveryWebsite,
                safariSwitchesSeenOn: safariSwitchesSeenOn
            )
        }
        set {
            listStates = newValue.listStates
            compiledSlotHashes = newValue.compiledSlotHashes
            reloadedSlotHashes = newValue.reloadedSlotHashes
            webExtensionBundleHash = newValue.webExtensionBundleHash
            dnsBlocklistHash = newValue.dnsBlocklistHash
            lastCompilationReport = newValue.lastCompilationReport
            compilerRevision = newValue.compilerRevision
            compiledChoices = newValue.compiledChoices
            updatePolicy.lastSyncAttemptAt = newValue.lastSyncAttemptAt
            updatePolicy.lastSuccessfulSyncAt = newValue.lastSuccessfulSyncAt
            extraRunsOnEveryWebsite = newValue.extraRunsOnEveryWebsite
            safariSwitchesSeenOn = newValue.safariSwitchesSeenOn
        }
    }
}
