// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation
import Observation

/// When the settings go to iCloud and come from there: when Aspis starts or comes back, a moment after a change, before updates
/// in the background, and when someone asks for it.
@Observable
@MainActor
final class SyncService {
    /// Not in a build without signature, which has no iCloud.
    let isAvailable: Bool
    private(set) var status: SettingsSync.Status
    private(set) var isSyncing = false
    private(set) var problem: SyncProblem?

    @ObservationIgnored private let sync: SettingsSync
    @ObservationIgnored private let settings: LiveSettings
    /// What to do with settings that came from another device.
    @ObservationIgnored var didReceive: @MainActor () async -> Void = {}
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var lastChoices: AspisBackup

    init(sync: SettingsSync, settings: LiveSettings, container: AppGroupContainer, isAvailable: Bool) {
        self.sync = sync
        self.settings = settings
        self.isAvailable = isAvailable
        status = SettingsSync.storedStatus(in: container)
        lastChoices = settings.configuration.choices
        if isAvailable { settings.didChange = { [weak self] in self?.settingsChanged() } }
    }

    func setOn(_ isOn: Bool) {
        status.isOn = isOn
        problem = nil
        run { try await $0.setOn(isOn) }
    }

    func setIncludesWebsites(_ includes: Bool) {
        status.includesWebsites = includes
        run { try await $0.setIncludesWebsites(includes) }
    }

    func setIncludesTheme(_ includes: Bool) {
        status.includesTheme = includes
        run { try await $0.setIncludesTheme(includes) }
    }

    func deleteFromCloud() {
        problem = nil
        run { try await $0.deleteFromCloud() }
    }

    /// Off on this device, as if it had never been on.
    func forget() async throws {
        waiting?.cancel()
        try await sync.forget()
        status = await sync.status
        problem = nil
    }

    /// Does this and then syncs, if sync is on.
    private func run(_ change: @escaping @Sendable (SettingsSync) async throws -> Void) {
        Task {
            do {
                try await change(sync)
                await syncNow()
            } catch {
                await show(error)
            }
        }
    }

    /// Without being asked. If a sync is running, that is enough.
    func catchUp() async {
        if !isSyncing { await syncNow() }
    }

    func syncNow() async {
        status = await sync.status
        guard isAvailable, status.isOn else { return }
        let backgroundTime = BackgroundTime(for: "Sync settings")
        isSyncing = true
        defer {
            isSyncing = false
            backgroundTime.end()
        }
        do {
            let hasChanged = try await sync.sync()
            problem = nil
            status = await sync.status
            guard hasChanged else { return }
            await didReceive()
        } catch {
            await show(error)
        }
    }

    private func show(_ error: any Error) async {
        status = await sync.status
        guard !(error is CancellationError) else { return } // It went off meanwhile.
        problem = error as? SyncProblem ?? .other(error.localizedDescription)
        // Nobody may be looking at the page of sync when it goes off by itself.
        if problem == .turnedOff { settings.messages[.status] = problem?.text }
    }

    /// Waits a little, because one change is often followed by another.
    private func settingsChanged() {
        let choices = settings.configuration.choices
        guard choices != lastChoices else { return }
        lastChoices = choices
        guard status.isOn else { return }
        waiting?.cancel()
        waiting = Task {
            // Also if someone goes to Safari right after the change.
            let backgroundTime = BackgroundTime(for: "Sync a change")
            defer { backgroundTime.end() }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { await syncNow() }
        }
    }
}

private extension AspisConfiguration {
    /// To see whether something changed that may have to go to iCloud, and not only when Aspis updated last.
    var choices: AspisBackup {
        var configuration = self
        configuration.updatePolicy.lastSyncAttemptAt = nil
        configuration.updatePolicy.lastSuccessfulSyncAt = nil
        return AspisBackup(from: configuration, exportedAt: .distantPast)
    }
}

extension SyncProblem {
    var text: String {
        switch self {
        case .signedOut: String(localized: .syncProblemSignedOut)
        case .unreachable: String(localized: .syncProblemUnreachable)
        case .storageFull: String(localized: .syncProblemFull)
        case .tooLarge: String(localized: .syncProblemLarge)
        case .needsNewerVersion: String(localized: .syncProblemNewer)
        case .turnedOff: String(localized: .syncProblemTurnedOff)
        case .other(let detail): String(localized: .syncProblemOther(detail))
        }
    }
}
