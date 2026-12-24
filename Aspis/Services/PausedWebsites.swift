// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation

/// The websites Aspis is paused on. Used by the page and by Siri and Shortcuts.
@MainActor
struct PausedWebsites {
    let settings: LiveSettings
    let rules: RuleService

    /// Returns what went wrong, or nothing.
    @discardableResult
    func pause(_ domain: String) async -> String? {
        await rules.change { settings in
            settings.allowlistedDomains = Set(settings.allowlistedDomains + [domain]).sorted()
        }
    }

    /// Also resumes a parent domain, because pausing example.com pauses news.example.com too.
    @discardableResult
    func resume(_ domain: String) async -> String? {
        await rules.change { settings in
            settings.allowlistedDomains.removeAll { domain == $0 || domain.hasSuffix(".\($0)") }
        }
    }
}
