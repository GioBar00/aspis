// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI
import UniformTypeIdentifiers

struct BackupSection: View {
    @State private var model: BackupViewModel

    init(services: AppServices) { _model = State(initialValue: BackupViewModel(services)) }

    var body: some View {
        Section {
            BackupButtons {
                Button(.backupSave, systemImage: "square.and.arrow.down") { model.isExporting = true }
                    .fileExporter(
                        isPresented: $model.isExporting, item: model.backup, contentTypes: [.json], defaultFilename: "aspis-backup",
                        onCompletion: model.exported
                    )
                ShareLink(
                    item: model.backup,
                    preview: SharePreview(.backupFile, image: Image(systemName: "shield.lefthalf.filled"))
                ) {
                    Label(.backupSend, systemImage: "square.and.arrow.up")
                }
                Button(.backupRestore, systemImage: "arrow.counterclockwise") { model.isImporting = true }
                    .fileImporter(isPresented: $model.isImporting, allowedContentTypes: [.json], onCompletion: model.chosen)
                    .confirmationDialog(
                        .backupReplaceQuestion,
                        isPresented: $model.isAskingToReplace,
                        titleVisibility: .visible,
                        presenting: model.backupToRestore
                    ) { url in
                        Button(.backupReplace, role: .destructive) { model.restore(url) }
                    } message: { _ in
                        Text(.backupReplaceText)
                    }
            }
        } header: {
            Text(.backupTitle)
        } footer: {
            Text(.backupHelp)
        }
        Section {
            if !model.earlierSettings.isEmpty {
                Menu {
                    ForEach(model.earlierSettings) { settings in
                        Button { model.settingsToRestore = settings } label: { Text(verbatim: BackupViewModel.name(of: settings)) }
                    }
                } label: {
                    Label(.backupEarlier, systemImage: "clock.arrow.circlepath")
                }
                .confirmationDialog(
                    .backupEarlierQuestion, isPresented: $model.isAskingToGoBack, titleVisibility: .visible, presenting: model.settingsToRestore
                ) { settings in
                    Button(.backupReplace, role: .destructive) { model.restore(settings) }
                } message: { settings in
                    Text(verbatim: BackupViewModel.name(of: settings))
                }
            }
            DestructiveButton(title: .resetAll, systemImage: "arrow.uturn.backward") { model.isAskingToReset = true }
                .confirmationDialog(.resetQuestion, isPresented: $model.isAskingToReset, titleVisibility: .visible) {
                    Button(.resetAction, role: .destructive, action: model.reset)
                } message: {
                    Text(verbatim: model.resetText)
                }
        } footer: {
            Text(.backupEarlierHelp)
        }
    }
}

/// Rows on iPhone, and large buttons beside each other on the Mac.
private struct BackupButtons<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        #if os(macOS)
        HStack(spacing: Space.m) { content }
            .fixedSize(horizontal: false, vertical: true) // All as high as the highest.
            .labelStyle(AboveLabelStyle())
            .buttonStyle(LargeButtonStyle())
            .withoutBox()
        #else
        content
        #endif
    }

    #if os(macOS)
    private struct AboveLabelStyle: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            VStack(spacing: Space.m) {
                configuration.icon
                    .font(.title)
                    .foregroundStyle(.tint)
                configuration.title
                    .multilineTextAlignment(.center)
            }
        }
    }

    private struct LargeButtonStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { LargeButton(configuration: configuration) }
    }

    private struct LargeButton: View {
        let configuration: ButtonStyleConfiguration
        @State private var isPointedAt = false

        var body: some View {
            PressedStyle().makeBody(configuration: configuration)
                .padding(Space.l)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .card(fill: isPointedAt ? AnyShapeStyle(.quaternary.opacity(0.4)) : nil)
                .onHover { isPointedAt = $0 }
        }
    }
    #endif
}
