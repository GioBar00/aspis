// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// iCloud, above the backup file.
struct SyncSection: View {
    @State private var model: SyncViewModel

    init(services: AppServices) { _model = State(initialValue: SyncViewModel(services)) }

    var body: some View {
        Section {
            Toggle(.syncToggle, isOn: $model.isOn)
            if model.isOn {
                Toggle(.syncWebsites, isOn: $model.includesWebsites)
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
            }
            if let problem = model.problem {
                Label { Text(verbatim: problem) } icon: { Image(systemName: "exclamationmark.triangle").foregroundStyle(.warning) }
                    .font(.footnote)
            }
            if model.isOn {
                DestructiveButton(title: .syncDelete, systemImage: "trash") { model.isAskingToDelete = true }
                    .confirmationDialog(.syncDeleteQuestion, isPresented: $model.isAskingToDelete, titleVisibility: .visible) {
                        Button(.listsDelete, role: .destructive) { model.delete() }
                    } message: {
                        Text(.syncDeleteText)
                    }
            }
        } header: {
            Text(.syncTitle)
        } footer: {
            VStack(alignment: .leading, spacing: Space.s) {
                Text(.syncHelp)
                if model.isOn { Text(.syncWebsitesHelp) }
            }
        }
        .animation(.default, value: model.isOn)
    }
}
