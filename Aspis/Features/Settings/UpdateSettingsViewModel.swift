// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation
import Observation

/// When Aspis looks for newer lists, and whether the Mac opens it at login.
@Observable
@MainActor
final class UpdateSettingsViewModel {
    @ObservationIgnored private let services: AppServices

    init(_ services: AppServices) { self.services = services }

    var isAdvanced: Bool { services.settings.configuration.interfaceSettings.isAdvanced }

    subscript<Value: Sendable>(field: WritableKeyPath<UpdatePolicy, Value> & Sendable) -> Value {
        get { services.settings.configuration.updatePolicy[keyPath: field] }
        set { services.settings.set { $0.updatePolicy[keyPath: field] = newValue } then: { self.services.applyUpdatePolicy() } }
    }

    /// Whether this build knows where its new versions come from.
    var canCheckForNewVersions: Bool { services.newVersions.isAvailable }

    var checksForNewVersions: Bool {
        get { services.settings.configuration.updatePolicy.checksForNewVersions }
        set { services.settings.set { $0.updatePolicy.checksForNewVersions = newValue } then: { await self.services.newVersions.look() } }
    }

    #if os(macOS)
    var opensAtLogin: Bool {
        get { services.loginItem.isOn }
        set { services.loginItem.isOn = newValue }
    }

    var needsApprovalForLogin: Bool { services.loginItem.status == .requiresApproval }

    func openLoginItemsSettings() { services.loginItem.openSystemSettings() }
    #endif
}
