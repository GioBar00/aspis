// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
import AspisCore
import Observation

/// Whether the Mac opens Aspis at login.
@Observable
@MainActor
final class LoginItemService {
    private(set) var status = LoginItemStatus.unsupported

    @ObservationIgnored private let coordinator: any LoginItemCoordinating
    @ObservationIgnored private let settings: LiveSettings

    init(settings: LiveSettings, coordinator: any LoginItemCoordinating) {
        self.settings = settings
        self.coordinator = coordinator
    }

    var isOn: Bool {
        get { status.isEnabled }
        set {
            settings.messages[.error] = nil
            do {
                try coordinator.setEnabled(newValue)
            } catch {
                settings.messages[.error] = String(localized: .loginItemFailed(error.localizedDescription))
            }
            refresh()
        }
    }

    func refresh() { status = coordinator.currentStatus() }

    func openSystemSettings() { coordinator.openSystemSettings() }
}
#endif
