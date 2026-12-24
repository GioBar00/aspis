// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
import AppKit
#endif
import AspisCore
import Foundation
import Observation

/// Everything between Aspis and Safari: its switches, its settings and the rules it is given.
@Observable
@MainActor
final class SafariService {
    let monitor: SafariSwitchMonitor

    @ObservationIgnored private let coordinator: any SafariBlockerCoordinating
    @ObservationIgnored private let store: AspisStore
    @ObservationIgnored private let settings: LiveSettings
    /// Read at the start, because the shield replaces it with what Safari says first. A device restored from a backup has it
    /// too, but no compiled rules, and it really has to be set up again.
    @ObservationIgnored private let shieldSaidOn: Bool
    #if os(macOS)
    @ObservationIgnored private var menuBarWatch: [Task<Void, Never>] = []
    #endif

    init(store: AspisStore, settings: LiveSettings, coordinator: any SafariBlockerCoordinating, memory: UserDefaults) {
        self.store = store
        self.settings = settings
        self.coordinator = coordinator
        // A restored device remembers Safari's last answer too, but there the switches have to be set up again.
        let hasRules = settings.configuration.compilerRevision != nil
        monitor = SafariSwitchMonitor(coordinator: coordinator, memory: hasRules ? memory : nil)
        shieldSaidOn = hasRules && ShieldPlayer.lastSeen(in: memory) == .on
    }

    // MARK: - Switches

    var protection: SafariProtection { monitor.protection }

    /// The switches Safari shows for Aspis, as far as an app can ask about them.
    var switchCount: Int { monitor.switches?.states.count ?? 0 }

    var enabledSwitchCount: Int { monitor.switches?.turnedOn.count ?? 0 }

    /// Switches that were on and went off without Aspis, for example after an update. They can wait while all blocking is off.
    var switchesGoneOff: [SafariSwitch] {
        settings.configuration.isBlockingOn ? settings.configuration.switchesGoneOff(in: monitor.switches) : []
    }

    /// Asks Safari for its switches until cancelled, for a page that shows them. Safari tells no one when they change, and
    /// on the Mac its settings are beside Aspis, which then never comes back to the front.
    /// - Parameter isWaiting: Whether someone may be turning them on right now.
    func watchSwitches(isWaiting: () -> Bool) async {
        monitor.startOver(onlyIfOld: true)
        while !Task.isCancelled {
            await checkSwitches()
            try? await Task.sleep(for: .seconds(isWaiting() ? 2 : 10))
        }
    }

    func checkSwitches() async {
        guard let switches = await monitor.check() else { return }
        var remembered = settings.configuration
        if remembered.remember(switches) {
            await settings.save { $0.remember(switches) }
        } else if !settings.configuration.extraRunsOnEveryWebsite, switches.states[.extra] != .disabled {
            await settings.reload() // Aspis: Extra saves this when it first runs on every website.
        }
    }

    /// Versions before 1.1 did not store which switches were on, only what the shield last said.
    func keepSwitchesOfOlderVersion() async {
        guard shieldSaidOn, settings.configuration.safariSwitchesSeenOn.isEmpty else { return }
        // It did not count Aspis: Extra where Safari does not tell.
        let switches = SafariSwitch.allCases.filter { $0 != .extra || settings.configuration.extraRunsOnEveryWebsite }
        await settings.save { $0.safariSwitchesSeenOn.formUnion(switches) }
    }

    #if os(macOS)
    /// The icon in the menu bar says all day whether Aspis is on, also while no window is open.
    func watchSwitchesForMenuBar() {
        guard menuBarWatch.isEmpty else { return }
        menuBarWatch = [
            Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(300), tolerance: .seconds(60))
                    await self?.checkSwitches()
                }
            },
            Task { [weak self] in
                // Someone who was in Safari may have changed the switches there.
                let left = NSWorkspace.shared.notificationCenter
                    .notifications(named: NSWorkspace.didDeactivateApplicationNotification)
                    .map { ($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier }
                for await app in left where app == "com.apple.Safari" { await self?.checkSwitches() }
            },
        ]
    }
    #endif

    /// - Parameter switches: The ones to turn on. The Mac shows the first of them.
    func openSettings(for switches: [SafariSwitch] = SafariSwitch.allCases) async {
        let slots = switches.compactMap(\.slot)
        let isOpen = slots.isEmpty
            ? await coordinator.openWebExtensionSettings()
            : await coordinator.openExtensionSettings(for: slots)
        guard !isOpen else { return }
        #if os(iOS)
        settings.messages[.status] = String(localized: .safariOpenSettingsIos)
        #else
        settings.messages[.status] = String(localized: .safariOpenSettingsMac)
        #endif
    }

    // MARK: - Rules

    /// Lets Safari load the rules of these content blockers again.
    func reload(_ slots: [ContentBlockerSlot]) async {
        guard !slots.isEmpty else { return }
        let failures = await coordinator.reload(slots, recordingIn: store)
        await settings.reload()
        // Safari does not load rules for a switch that is off, which the home screen already shows.
        guard !failures.isEmpty else { return }
        await checkSwitches()
        if failures.keys.contains(where: { monitor.switches?.states[SafariSwitch($0)] == .enabled }) {
            settings.messages[.error] = String(localized: .safariKeptOldRules)
        }
    }

    /// Tells Aspis: Extra that its rules or settings changed. It learns of it at once on the Mac, and with the next page on
    /// iPhone and iPad.
    func notifyExtra() async {
        await coordinator.notifyWebExtensionRulesChanged()
    }
}
