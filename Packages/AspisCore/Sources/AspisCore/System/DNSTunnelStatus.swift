// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisDNS
import AspisModel
import Foundation

/// Why a DNS Shield that is switched on does not filter.
public enum DNSShieldProblem: Equatable, Sendable {
    case notAnswering
    case rulesNotLoaded
}

public enum DNSTunnelStatus: Equatable, Sendable {
    /// On, and confirmed to filter with the current rules.
    case connected
    /// Switched on, but not filtering as it should.
    case notFiltering(DNSShieldProblem)
    case connecting
    case disconnecting
    case reasserting
    case awaitingSystemApproval
    case disconnected
    case notConfigured
    case notInThisBuild
    case invalid(String)

    /// Whether the shield is switched on. See `isFiltering` for whether it also works.
    public var isActive: Bool {
        switch self {
        case .connected, .notFiltering, .connecting, .reasserting: true
        default: false
        }
    }

    public var isFiltering: Bool {
        self == .connected
    }

    /// Status of a shield that the system reports as running, judged by what it says about itself.
    static func running(snapshot: DNSShieldSnapshot?, expectedBlocklist: String?) -> DNSTunnelStatus {
        guard let snapshot else { return .notFiltering(.notAnswering) }
        guard let expectedBlocklist, snapshot.blocklistSHA256 == expectedBlocklist else {
            return .notFiltering(.rulesNotLoaded)
        }
        return .connected
    }

    public var label: String {
        switch self {
        case .connected: String(localized: "dns.status.active", defaultValue: "Active", bundle: .module)
        case .notFiltering: String(localized: "dns.status.not_filtering", defaultValue: "On, but Not Working", bundle: .module)
        case .connecting: String(localized: "dns.status.starting", defaultValue: "Starting…", bundle: .module)
        case .disconnecting: String(localized: "dns.status.stopping", defaultValue: "Stopping…", bundle: .module)
        case .reasserting: String(localized: "dns.status.reconnecting", defaultValue: "Reconnecting…", bundle: .module)
        case .awaitingSystemApproval: String(localized: "dns.status.needs_approval", defaultValue: "Approval Needed", bundle: .module)
        case .disconnected: String(localized: "dns.status.stopped", defaultValue: "Stopped", bundle: .module)
        case .notConfigured: String(localized: "dns.status.not_set_up", defaultValue: "Not Set Up", bundle: .module)
        case .notInThisBuild: String(localized: "dns.status.personal_only", defaultValue: "Not in This Version", bundle: .module)
        case .invalid: String(localized: "dns.status.unavailable", defaultValue: "Unavailable", bundle: .module)
        }
    }
}

public enum DNSTunnelError: Error, LocalizedError, Equatable, Sendable {
    case notInThisBuild
    case missingNetworkExtensionFramework
    case awaitingSystemApproval
    case rebootRequired
    case startedWithoutRules
    case startFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notInThisBuild:
            String(localized: "dns.error.not_included", defaultValue: "This version of Aspis cannot block ads in other apps.", bundle: .module)
        case .missingNetworkExtensionFramework:
            String(localized: "dns.error.unsupported", defaultValue: "Blocking in other apps does not work on this device.", bundle: .module)
        case .awaitingSystemApproval:
            String(localized: "dns.error.needs_approval", defaultValue: "Allow Aspis in System Settings → General → Login Items & Extensions, then turn on blocking in other apps again.", bundle: .module)
        case .rebootRequired:
            String(localized: "dns.error.restart", defaultValue: "Restart your Mac to finish updating the blocking in other apps.", bundle: .module)
        case .startedWithoutRules:
            String(localized: "dns.error.rules_not_loaded", defaultValue: "Blocking in other apps is on but did not load its rules, so it blocks nothing yet. Turn it off and on again.", bundle: .module)
        case .startFailed(let detail):
            String(localized: "dns.error.start_failed", defaultValue: "Blocking in other apps could not start: \(detail)", bundle: .module)
        }
    }
}
