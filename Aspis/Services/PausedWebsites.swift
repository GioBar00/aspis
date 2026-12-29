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
        await rules.change { $0.setPaused(true, on: domain) }
    }

    /// Also changes the length of a pause that is there already.
    @discardableResult
    func pause(_ domain: String, for length: PauseLength) async -> String? {
        await rules.change { $0.setPauseEnd(length.end(), on: domain) }
    }

    /// Also resumes a parent domain, because pausing example.com pauses news.example.com too.
    @discardableResult
    func resume(_ domain: String) async -> String? {
        await rules.change { $0.setPaused(false, on: domain) }
    }
}
