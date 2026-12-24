// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// iCloud, above the backup file: the switch for all of it, what goes along, and how it is going.
struct SyncSections: View {
    @State private var model: SyncViewModel

    init(services: AppServices) { _model = State(initialValue: SyncViewModel(services)) }

    var body: some View {
        Group {
            Section {
                Toggle(isOn: $model.isOn) { Label(.syncToggle, systemImage: "icloud").labelStyle(.themed) }
                if let problem = model.problem { Notice(problem) }
            } footer: {
                Text(.syncHelp)
            }
            if model.isOn {
                parts
                state
            }
        }
        .animation(.default, value: model.isOn)
    }

    private var parts: some View {
        Section(.syncWhat) {
            DetailRow(title: Text(.syncSettings), detail: Text(.syncSettingsHelp), systemImage: "slider.horizontal.3") { Text(.syncAlways) }
                .accessibilityElement(children: .combine)
            Toggle(isOn: $model.includesWebsites) {
                DetailRow(title: Text(.syncWebsites), detail: Text(.syncWebsitesHelp), systemImage: "pause.circle") {}
            }
            Toggle(isOn: $model.includesTheme) {
                DetailRow(title: Text(.themeTitle), detail: Text(.syncThemeHelp), systemImage: "paintpalette") {}
            }
        }
    }

    private var state: some View {
        Section {
            LabeledContent {
                TimelineView(.everyMinute) { _ in Text(verbatim: model.lastSync) }
            } label: {
                Text(.syncLast)
            }
            Button { model.syncNow() } label: {
                WhileBusy(isBusy: model.isSyncing, delay: .zero) { isBusy in
                    Label { Text(.syncNow) } icon: { BusySymbol(systemImage: "arrow.triangle.2.circlepath", isBusy: isBusy) }
                }
            }
            .disabled(model.isSyncing)
            DestructiveButton(title: .syncDelete, systemImage: "trash") { model.isAskingToDelete = true }
                .confirmationDialog(.syncDeleteQuestion, isPresented: $model.isAskingToDelete, titleVisibility: .visible) {
                    Button(.listsDelete, role: .destructive) { model.delete() }
                } message: {
                    Text(.syncDeleteText)
                }
        }
    }
}
