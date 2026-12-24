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
    @State private var column = NavigationSplitViewColumn.sidebar
    @Environment(\.horizontalSizeClass) private var width

    init(services: AppServices, navigation: AppNavigation) {
        self.services = services
        self.navigation = navigation
        _model = State(initialValue: SettingsViewModel(services))
    }

    private var hasColumns: Bool { width == .regular }

    /// On iPad and an open iPhone Duo as in the system's settings: pages on the left, switches on the right. iPhone has one list with the
    /// most used switches in it, and the split view becomes that list by itself.
    var body: some View {
        NavigationSplitView(preferredCompactColumn: $column) {
            Group {
                if hasColumns { sidebar } else { list }
            }
            .pageTitle(.tabSettings)
        } detail: {
            NavigationStack {
                SettingsPage(pane: pane ?? .general, model: model, services: services)
            }
            .id(pane)
        }
        .ignoresSafeArea(.container, edges: .top) // In a tab, the columns would end below the status bar.
        .onChange(of: hasColumns, initial: true) {
            guard hasColumns else { return }
            pane = navigation.pointsAtAdvancedMode ? .advanced : (pane ?? .general).inSidebar
        }
    }

    private var sidebar: some View {
        List(selection: $pane) {
            ForEach(SettingsPane.main(hasAddOns: model.hasAddOns)) { page in
                NavigationLink(value: page) { page.label }
            }
            HelpSection()
            version
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            List(selection: $pane) {
                ThemeSection(model: model)
                Section {
                    if model.hasAddOns { row(.addOns, value: Text(verbatim: model.addOnsSummary)) }
                    row(.updates, value: Text(model.updatesAutomatically ? .settingsAutomatic : .commonOff))
                    row(.backup, value: model.hasSync ? Text(model.syncsSettings ? .commonOn : .commonOff) : nil)
                    Toggle(isOn: $model.tellsWhenProtectionStops) { Label(.noticeToggle, systemImage: "bell") }
                    LanguageRow(language: model.language)
                } header: {
                    Text(.settingsGeneral)
                } footer: {
                    // iOS does not always go to the page of the app that asks for it.
                    Text(.settingsLanguageWhereIos)
                }
                AdvancedModeSection(model: model, isPointedAt: Bindable(navigation).pointsAtAdvancedMode)
                if model.isAdvanced {
                    Section {
                        row(.extra)
                        row(.ruleHelper)
                        row(.diagnostics)
                    } header: {
                        Text(.advancedTitle)
                    }
                }
                HelpSection()
                version
            }
            .listStyle(.insetGrouped)
            .animation(.default, value: model.isAdvanced)
            .task {
                if navigation.pointsAtAdvancedMode { proxy.scrollTo(AdvancedModeSection.id, anchor: .center) }
            }
        }
    }

    private func row(_ page: SettingsPane, value: Text? = nil) -> some View {
        NavigationLink(value: page) {
            LabeledContent { value } label: { page.label }
        }
    }

    private var version: some View {
        Section {} footer: {
            VersionText(model: model).frame(maxWidth: .infinity)
        }
    }
}
#endif
