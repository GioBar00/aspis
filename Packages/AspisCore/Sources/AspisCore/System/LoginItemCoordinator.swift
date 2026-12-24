// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
#if os(macOS)
import ServiceManagement
#endif

/// Registration state of Aspis's optional macOS login-item refresher (`SMAppService.mainApp`).
public enum LoginItemStatus: Equatable, Sendable {
    case enabled
    case requiresApproval
    case notRegistered
    case unsupported

    public var isEnabled: Bool {
        self == .enabled
    }
}

public protocol LoginItemCoordinating: Sendable {
    func currentStatus() -> LoginItemStatus
    func setEnabled(_ enabled: Bool) throws
    @MainActor func openSystemSettings()
}

/// Manages macOS Launch-at-Login via `SMAppService.mainApp` so background filter list updates
/// stay fresh across reboots without third-party daemons or launchd plists.
public struct LiveLoginItemCoordinator: LoginItemCoordinating {
    public init() {}

    public func currentStatus() -> LoginItemStatus {
        #if os(macOS)
        return switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .requiresApproval: .requiresApproval
        default: .notRegistered
        }
        #else
        return .unsupported
        #endif
    }

    public func setEnabled(_ enabled: Bool) throws {
        #if os(macOS)
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
        #endif
    }

    @MainActor
    public func openSystemSettings() {
        #if os(macOS)
        SMAppService.openSystemSettingsLoginItems()
        #endif
    }
}
