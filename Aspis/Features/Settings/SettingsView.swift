// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// Which Aspis this is and whose: at the end of the settings on iPhone, below the sidebar on the Mac.
struct VersionText: View {
    let model: SettingsViewModel

    var body: some View {
        VStack(spacing: Space.xs) {
            Text(verbatim: "Aspis \(model.version)").monospacedDigit()
            if let copyright = model.copyright { Text(verbatim: copyright) }
        }
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
    }
}

#if os(iOS)
/// The settings on iPhone and iPad. On the Mac, `SettingsWindow` shows the same pages.
struct SettingsView: View {
    let services: AppServices
    let navigation: AppNavigation
    @State private var model: SettingsViewModel
    @State private var pane: SettingsPane?

    init(services: AppServices, navigation: AppNavigation) {
        self.services = services
        self.navigation = navigation
        _model = State(initialValue: SettingsViewModel(services))
    }

    var body: some View {
        TwoColumns(title: .tabSettings, page: $pane, firstPage: .general) {
            List(selection: $pane) {
                ForEach(SettingsPane.main(hasAddOns: model.hasAddOns)) { page in
                    NavigationLink(value: page) { page.label }
                }
                HelpSection()
                Section {} footer: {
                    VersionText(model: model).frame(maxWidth: .infinity)
                }
            }
        } detail: { pane in
            SettingsPage(pane: pane, model: model, services: services)
        }
        .onAppear {
            if navigation.pointsAtAdvancedMode { pane = .advanced }
            navigation.pointsAtAdvancedMode = false
        }
    }
}
#endif
