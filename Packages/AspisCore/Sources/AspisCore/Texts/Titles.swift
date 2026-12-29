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

/// The popup of Aspis: Extra has the same titles in its own texts.
extension WebsitePart {
    public var title: String {
        switch self {
        case .page: String(localized: "part.page", defaultValue: "Changes to the Page", bundle: .module)
        case .nuisances: String(localized: "part.nuisances", defaultValue: "Cookie Banners and Pop-ups", bundle: .module)
        case .trackers: String(localized: "part.trackers", defaultValue: "Trackers", bundle: .module)
        case .ads: String(localized: "part.ads", defaultValue: "Ads", bundle: .module)
        case .links: String(localized: "part.links", defaultValue: "Tracking in Links", bundle: .module)
        case .autoplay: String(localized: "part.autoplay", defaultValue: "Stop Autoplay", bundle: .module)
        case .videoControls: String(localized: "part.video_controls", defaultValue: "Apple’s Video Controls", bundle: .module)
        case .copyAndPaste: String(localized: "part.copy_and_paste", defaultValue: "Allow Copy and Paste", bundle: .module)
        case .doNotSell: String(localized: "part.do_not_sell", defaultValue: "Do Not Sell My Data", bundle: .module)
        case .ownRules: String(localized: "part.own_rules", defaultValue: "Own Rules", bundle: .module)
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
