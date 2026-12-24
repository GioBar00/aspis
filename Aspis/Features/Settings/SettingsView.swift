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
/// On the Mac, `SettingsWindow` shows the same sections.
struct SettingsView: View {
    let services: AppServices
    let navigation: AppNavigation
    @State private var model: SettingsViewModel

    init(services: AppServices, navigation: AppNavigation) {
        self.services = services
        self.navigation = navigation
        _model = State(initialValue: SettingsViewModel(services))
    }

    var body: some View {
        ScrollViewReader { proxy in
            Form {
                ThemeSection(model: model)
                Section {
                    if model.hasAddOns {
                        NavigationLink { AddOnsView(services: services) } label: {
                            LabeledContent { Text(verbatim: model.addOnsSummary) } label: { Label(.addOnsTitle, systemImage: "puzzlepiece") }
                        }
                    }
                    NavigationLink { page(.updateTitle) { UpdatesSection(services: services) } } label: {
                        LabeledContent {
                            Text(model.updatesAutomatically ? .settingsAutomatic : .commonOff)
                        } label: { Label(.updateTitle, systemImage: "arrow.triangle.2.circlepath") }
                    }
                    NavigationLink {
                        page(model.backupTitle) {
                            if model.hasSync { SyncSections(services: services) }
                            BackupSection(services: services)
                        }
                    } label: {
                        LabeledContent {
                            if model.hasSync { Text(model.syncsSettings ? .commonOn : .commonOff) }
                        } label: { Label(model.backupTitle, systemImage: model.hasSync ? "icloud" : "externaldrive") }
                    }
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
                        NavigationLink { page(.commonExtra) { WebExtensionSection(services: services) } } label: {
                            Label { Text(.commonExtra) } icon: { Image.aspis }
                        }
                        NavigationLink { page(.helperTitle) { RuleHelperSettingsSections(services: services) } } label: {
                            Label(.helperTitle, systemImage: "wand.and.stars")
                        }
                        NavigationLink { page(.aboutTitle) { DiagnosticsSections(services: services) } } label: {
                            Label(.aboutTitle, systemImage: "info.circle")
                        }
                    } header: {
                        Text(.advancedTitle)
                    }
                }
                HelpSection(features: services.features)
                Section {} footer: {
                    VersionText(model: model).frame(maxWidth: .infinity)
                }
            }
            .animation(.default, value: model.isAdvanced)
            .task {
                if navigation.pointsAtAdvancedMode { proxy.scrollTo(AdvancedModeSection.id, anchor: .center) }
            }
        }
        .pageTitle(.tabSettings)
        .toolbar {
            ToolbarItem(placement: .primaryAction) { GitHubLink().labelStyle(.iconOnly) }
        }
    }

    private func page(_ title: LocalizedStringResource, @ViewBuilder content: () -> some View) -> some View {
        Form(content: content)
            .pageTitle(title, isInline: true)
    }
}
#endif
