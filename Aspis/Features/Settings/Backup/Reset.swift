// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation

extension AppServices {
    /// What to know before a reset, with a sentence more if other devices sync with this one.
    func resetText(_ text: LocalizedStringResource, whileSyncing more: LocalizedStringResource) -> String {
        ([text] + (sync.status.isOn ? [more] : [])).map { String(localized: $0) }.joined(separator: " ")
    }

    func resetAndTell(_ kind: SettingsReset) {
        Task {
            do {
                try await reset(kind)
                settings.messages[.status] = String(localized: .resetDone)
            } catch {
                settings.messages[.error] = error.localizedDescription
            }
        }
    }
}
