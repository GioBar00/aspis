// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation
import Observation

/// The main page below the shield, and the Mac's menu bar panel: what Aspis blocks, and what is left to do in Safari.
@Observable
@MainActor
final class HomeViewModel {
    @ObservationIgnored private let services: AppServices
    private var configuration: AspisConfiguration { services.settings.configuration }

    init(_ services: AppServices) {
        self.services = services
        isSetupHidden = services.memory.bool(forKey: Self.setupKey)
    }

    var isAdvanced: Bool { configuration.interfaceSettings.isAdvanced }
    var hasDNSShield: Bool { services.features.contains(.dnsShield) }
    var isBlockingOn: Bool { configuration.isBlockingOn }

    // MARK: - What Aspis blocks

    var enabledLists: Set<String> { configuration.enabledListIDs }

    func isPartlyOn(_ category: ProtectionCategory) -> Bool { category.state(in: configuration.enabledListIDs) == .partlyOn }

    /// Partly on counts as off, so that the first tap turns all of it on instead of throwing a selection away.
    subscript(blocks category: ProtectionCategory) -> Bool {
        get { category.state(in: configuration.enabledListIDs) == .on }
        set { services.rules.setLists(isOn: newValue) { category.set(enabled: newValue, in: &$0.enabledListIDs) } }
    }

    // MARK: - Setting up Safari

    var protection: SafariProtection { services.safari.protection }
    var switchCount: Int { services.safari.switchCount }
    var enabledSwitchCount: Int { services.safari.enabledSwitchCount }
    var switchesGoneOff: [SafariSwitch] { services.safari.switchesGoneOff }

    /// Someone hid the steps, although Aspis does not know yet that they are done.
    private var isSetupHidden: Bool {
        didSet { services.memory.set(isSetupHidden, forKey: Self.setupKey) }
    }
    private static let setupKey = "aspis.finishedSafariSetup"

    var needsSetup: Bool {
        guard isBlockingOn else { return false }
        return switch protection {
        case .checking: false
        case .off, .partlyOn: true
        case .on: !configuration.extraRunsOnEveryWebsite && !isSetupHidden
        // Whoever turned the switches on before does not need the steps again because Safari is silent.
        case .unknown: !isSetupHidden && configuration.safariSwitchesSeenOn.isEmpty
        }
    }

    /// Only for steps that may be done already.
    var canHideSetup: Bool { protection == .on || protection == .unknown }

    func hideSetup() { isSetupHidden = true }

    /// If Aspis: Extra went off, Safari also forgot on which websites it may run, and that step is needed again.
    func switchesGoneOffChanged() {
        if switchesGoneOff.contains(.extra) { isSetupHidden = false }
    }

    func openSafariSettings(for switches: [SafariSwitch] = SafariSwitch.allCases) {
        Task { await services.safari.openSettings(for: switches) }
    }

    /// Goes on until cancelled.
    func watchSafari() async {
        await services.safari.watchSwitches { isBlockingOn && (needsSetup || protection != .on) }
    }

    /// The panel opened, which is like coming to the front.
    func panelOpened() { Task { await services.comeBack() } }
}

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

    func checkAgain() {
        Task {
            await services.safari.checkSwitches()
            await services.refreshSystemStates()
        }
    }

    /// Both say with a message what goes on.
    func downloadAll() {
        guard !services.rules.isWorking else { return }
        Task { await services.rules.sync(forceNetworkCheck: true) }
    }

    func rebuild() {
        guard !services.rules.isWorking else { return }
        Task { await services.rules.compile(forceReloadAll: true) }
    }

    func watchSafari() async {
        await services.safari.watchSwitches { services.safari.protection != .on }
    }
}
