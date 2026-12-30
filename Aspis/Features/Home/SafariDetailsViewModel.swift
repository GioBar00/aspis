// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import AspisEngine
import Foundation
import Observation

/// Advanced mode: every switch in Safari and the rules behind it.
@Observable
@MainActor
final class SafariDetailsViewModel {
    @ObservationIgnored private let services: AppServices

    init(_ services: AppServices) { self.services = services }

    var report: CompilationReport? { services.settings.configuration.lastCompilationReport }

    enum SwitchState { case on, off, checking, unknown(reason: String?) }

    func state(of safariSwitch: SafariSwitch) -> SwitchState {
        guard let switches = services.safari.monitor.switches else {
            return services.safari.monitor.isSilent ? .unknown(reason: nil) : .checking
        }
        return switch switches.states[safariSwitch] {
        case .enabled: .on
        case .disabled: .off
        case .unknown(let reason): .unknown(reason: reason)
        case nil: .unknown(reason: nil) // Aspis: Extra before iOS 26.2.
        }
    }

    func ruleCount(of slot: ContentBlockerSlot) -> Int {
        report?.slots.first { $0.slot == slot }?.ruleCount ?? 0
    }

    func openSafariSettings() { Task { await services.safari.openSettings() } }

    /// Both say with a message what goes on.
    func downloadAll() {
        guard !services.rules.isWorking else { return }
        Task { await services.rules.update(.fromScratch) }
    }

    func rebuild() {
        guard !services.rules.isWorking else { return }
        Task { await services.rules.build(fromScratch: true) }
    }

    func watchSafari() async {
        await services.safari.watchSwitches { services.safari.protection != .on }
    }
}
