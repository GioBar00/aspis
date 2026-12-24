// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation
import Observation

@Observable
@MainActor
final class SyncViewModel {
    var isAskingToDelete = false

    @ObservationIgnored private let services: AppServices
    private var sync: SyncService { services.sync }

    init(_ services: AppServices) { self.services = services }

    var isOn: Bool {
        get { sync.status.isOn }
        set { sync.setOn(newValue) }
    }

    var includesWebsites: Bool {
        get { sync.status.includesWebsites }
        set { sync.setIncludesWebsites(newValue) }
    }

    var includesTheme: Bool {
        get { sync.status.includesTheme }
        set { sync.setIncludesTheme(newValue) }
    }

    var isSyncing: Bool { sync.isSyncing }
    var problem: String? { sync.problem?.text }

    var lastSync: String {
        guard let date = sync.status.lastSyncedAt else { return String(localized: .syncNever) }
        // "In 0 seconds" would be odd.
        return date.timeIntervalSinceNow > -60 ? String(localized: .syncJustNow) : date.formatted(.relative(presentation: .named))
    }

    func syncNow() { Task { await sync.syncNow() } }

    func delete() { sync.deleteFromCloud() }
}
