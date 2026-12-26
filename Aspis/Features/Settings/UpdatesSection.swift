// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

struct UpdatesSection: View {
    @State private var model: UpdateSettingsViewModel
    @Environment(\.theme) private var theme

    init(services: AppServices) { _model = State(initialValue: UpdateSettingsViewModel(services)) }

    var body: some View {
        Section {
            Toggle(.updateAutomatically, isOn: $model[\.backgroundRefreshEnabled])
            Group {
                #if os(iOS)
                Toggle(.updateCellular, isOn: $model[\.usesCellularData])
                #endif
                if model.isAdvanced {
                    Picker(.updateInterval, selection: $model[\.minimumRefreshIntervalHours]) {
                        Text(.updateIntervalHours(6)).tag(6)
                        Text(.updateIntervalHours(12)).tag(12)
                        Text(.updateIntervalHours(24)).tag(24)
                        Text(.updateIntervalHours(48)).tag(48)
                    }
                    .id(theme) // The menu keeps its old colour otherwise.
                }
            }
            .disabled(!model[\.backgroundRefreshEnabled])
            if model.canCheckForNewVersions { Toggle(.versionToggle, isOn: $model.checksForNewVersions) }
            #if os(macOS)
            Toggle(.loginItemToggle, isOn: $model.opensAtLogin)
            if model.needsApprovalForLogin {
                Button(.loginItemAllow, systemImage: "gear") { model.openLoginItemsSettings() }
            }
            #endif
        } header: {
            #if os(macOS)
            Text(.updateTitle) // On iPhone, it is the title of the page.
            #endif
        } footer: {
            #if os(iOS)
            Text(.updateCellularHelp)
            #else
            Text(.updateHelp)
            #endif
        }
    }
}
