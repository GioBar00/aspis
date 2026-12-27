// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import SwiftUI

/// The switch for the one notification, and what it tells.
struct NoticeSection: View {
    @Bindable var model: SettingsViewModel

    var body: some View {
        Section {
            Toggle(.noticeToggle, isOn: $model.tellsWhenProtectionStops)
        } footer: {
            #if os(macOS)
            Text(.noticeHelpMac)
            #else
            Text(.noticeHelpIos)
            #endif
        }
    }
}
