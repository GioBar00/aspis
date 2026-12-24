// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisModel
import Foundation

// `AspisModel` has no translations, so that the content blockers stay small. What people read is here.

extension ContentBlockerSlot {
    /// `displayName` is the name in Safari's settings, which is the same in every language.
    public var title: String {
        switch self {
        case .ads: String(localized: "slot.ads", defaultValue: "Ads", bundle: .module)
        case .privacy: String(localized: "slot.privacy", defaultValue: "Privacy", bundle: .module)
        case .security: String(localized: "slot.security", defaultValue: "Security", bundle: .module)
        case .annoyances: String(localized: "slot.annoyances", defaultValue: "Annoyances", bundle: .module)
        case .custom: String(localized: "slot.custom", defaultValue: "Website Fixes and Own Rules", bundle: .module)
        }
    }
}

extension AIInferenceEngineKind {
    public var title: String {
        switch self {
        case .foundationModels: "Apple Intelligence"
        case .localHeuristic: String(localized: "helper.engine.patterns", defaultValue: "Built-in Patterns", bundle: .module)
        }
    }
}
