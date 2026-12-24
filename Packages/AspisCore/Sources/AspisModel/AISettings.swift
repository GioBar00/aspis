// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Opt-in configuration for Layer 4 on-device Rule Helper & Local AI features
/// (100% local, zero cloud calls).
///
/// By default, the lightweight deterministic rule helper is available when invoked,
/// while Apple Intelligence (`FoundationModels`) and Safari popup DOM Smart Scan are
/// explicitly opt-in (`false`).
public struct AISettings: Codable, Equatable, Sendable {
    public var isEnabled: Bool
    public var preferFoundationModels: Bool
    public var allowWebExtensionPageScan: Bool
    public var allowHeuristicFallback: Bool

    public init(
        isEnabled: Bool = true,
        preferFoundationModels: Bool = false,
        allowWebExtensionPageScan: Bool = false,
        allowHeuristicFallback: Bool = true
    ) {
        self.isEnabled = isEnabled
        self.preferFoundationModels = preferFoundationModels
        self.allowWebExtensionPageScan = allowWebExtensionPageScan
        self.allowHeuristicFallback = allowHeuristicFallback
    }
}

extension AISettings {
    /// What the file does not have yet, because an older version wrote it, keeps its default.
    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? isEnabled
        preferFoundationModels = try c.decodeIfPresent(Bool.self, forKey: .preferFoundationModels) ?? preferFoundationModels
        allowWebExtensionPageScan = try c.decodeIfPresent(Bool.self, forKey: .allowWebExtensionPageScan) ?? allowWebExtensionPageScan
        allowHeuristicFallback = try c.decodeIfPresent(Bool.self, forKey: .allowHeuristicFallback) ?? allowHeuristicFallback
    }
}

/// Identifies which strictly on-device engine produced a Rule Helper / AI result.
public enum AIInferenceEngineKind: String, Codable, Equatable, Sendable {
    case foundationModels
    case localHeuristic
}
