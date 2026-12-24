// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

@Observable
@MainActor
final class BackupViewModel {
    var isExporting = false
    var isImporting = false
    /// The file someone is asked about before it replaces their settings.
    private(set) var backupToRestore: URL?
    /// The same for settings from before a change.
    var settingsToRestore: EarlierSettings?
    var isAskingToReset = false

    @ObservationIgnored private let services: AppServices

    init(_ services: AppServices) { self.services = services }

    var isAskingToReplace: Bool {
        get { backupToRestore != nil }
        set { if !newValue { backupToRestore = nil } }
    }

    var backup: BackupFile {
        BackupFile(
            configuration: services.settings.configuration,
            filename: "aspis-backup-\(Date.now.formatted(.iso8601.year().month().day())).json"
        )
    }

    func exported(_ result: Result<URL, any Error>) {
        if case .failure(let error) = result {
            services.settings.messages[.error] = String(localized: .backupSaveFailed(error.localizedDescription))
        }
    }

    func chosen(_ result: Result<URL, any Error>) {
        switch result {
        case .success(let url): backupToRestore = url
        case .failure(let error): showFailure(error)
        }
    }

    func restore(_ url: URL) {
        Task {
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            await replaceSettings(.backupRestored) { try Data(contentsOf: url) }
        }
    }

    // MARK: - The settings from before a change

    var earlierSettings: [EarlierSettings] { services.settings.earlierSettings }

    var isAskingToGoBack: Bool {
        get { settingsToRestore != nil }
        set { if !newValue { settingsToRestore = nil } }
    }

    static func name(of settings: EarlierSettings) -> String {
        settings.date.formatted(date: .abbreviated, time: .shortened)
    }

    func restore(_ settings: EarlierSettings) {
        Task { await replaceSettings(.backupEarlierRestored) { try settings.backup() } }
    }

    private func replaceSettings(_ done: LocalizedStringResource, with backup: () throws -> Data) async {
        do {
            try await services.restoreBackup(backup())
            services.settings.messages[.status] = String(localized: done)
        } catch {
            showFailure(error)
        }
    }

    // MARK: - Reset

    var resetText: String { services.resetText(.resetText, whileSyncing: .resetSync) }

    func reset() { services.resetAndTell(.everything) }

    private func showFailure(_ error: any Error) {
        services.settings.messages[.error] = String(localized: .backupRestoreFailed(error.localizedDescription))
    }
}

/// A backup that is written only when someone saves or sends it.
struct BackupFile: Transferable, Sendable {
    let configuration: AspisConfiguration
    let filename: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { file in
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            return try encoder.encode(AspisBackup(from: file.configuration))
        }
        .suggestedFileName { $0.filename }
    }
}
