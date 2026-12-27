// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import AspisDNS
import Foundation
import Observation

/// The DNS Shield: whether it works, and its settings.
@Observable
@MainActor
final class DNSShieldService {
    private(set) var status = DNSTunnelStatus.disconnected
    private(set) var snapshot: DNSShieldSnapshot?
    private(set) var isOtherVPNOn = false
    private(set) var isSwitching = false
    private(set) var isCheckingResolver = false

    let isIncluded: Bool

    @ObservationIgnored private let settings: LiveSettings
    @ObservationIgnored private let rules: RuleService
    @ObservationIgnored private let coordinator: any DNSTunnelCoordinating
    @ObservationIgnored private let memory: UserDefaults
    @ObservationIgnored private let checkForOtherVPN: @Sendable () -> Bool
    @ObservationIgnored private let answers: @Sendable (DNSUpstreamEndpoint) async -> Bool
    @ObservationIgnored private var observation: Task<Void, Never>?

    init(settings: LiveSettings, rules: RuleService, isIncluded: Bool, dependencies: AppDependencies) {
        self.settings = settings
        self.rules = rules
        self.isIncluded = isIncluded
        coordinator = dependencies.dnsTunnel
        memory = dependencies.memory
        checkForOtherVPN = dependencies.isOtherVPNOn
        answers = dependencies.dnsServiceAnswers
    }

    // MARK: - On and off

    private var isWanted: Bool { settings.configuration.isBlockingOn && settings.configuration.dnsShieldSettings.isEnabled }

    /// While it starts, it is on as far as the person who turned it on is concerned. What it does is said beside it.
    var isOn: Bool {
        get { goal ?? (isSwitching ? isWanted : status.isActive) }
        set {
            guard settings.configuration.isBlockingOn else { return }
            goal = newValue
            Task { await reachGoal() }
        }
    }

    /// What the switch was last set to, until the shield has got there.
    private var goal: Bool?

    /// Taps while the shield still starts or stops count too: it goes on until it has done the last one.
    private func reachGoal() async {
        guard !isSwitching else { return }
        isSwitching = true
        while let next = goal, settings.configuration.isBlockingOn {
            await turn(on: next)
            if goal == next { break }
        }
        goal = nil
        isSwitching = false
    }

    private func turn(on isOn: Bool) async {
        settings.messages[.error] = nil
        guard await settings.save({ $0.dnsShieldSettings.isEnabled = isOn }) else { return }
        if isOn {
            if settings.configuration.dnsBlocklistHash == nil { await rules.build() }
            await start()
        } else {
            await coordinator.stop()
        }
        if status != .awaitingSystemApproval { await refresh() }
    }

    private func start() async {
        do {
            try await coordinator.start()
            status = await coordinator.status()
        } catch let error as DNSTunnelError where error == .awaitingSystemApproval {
            status = .awaitingSystemApproval
            settings.messages[.status] = error.localizedDescription
        } catch {
            settings.messages[.error] = error.localizedDescription
        }
    }

    /// It was on when blocking was switched off, so it comes back with it.
    @ObservationIgnored private var waitsForBlocking: Bool {
        get { memory.bool(forKey: "aspis.dnsShieldWaitsForBlocking") }
        set { memory.set(newValue, forKey: "aspis.dnsShieldWaitsForBlocking") }
    }

    /// Stops while all blocking is off, and starts again with it.
    func followBlocking() async {
        guard isIncluded, !isSwitching else { return }
        if settings.configuration.isBlockingOn {
            guard waitsForBlocking else { return }
            waitsForBlocking = false
            guard settings.configuration.dnsShieldSettings.isEnabled else { return }
            isSwitching = true
            await start()
        } else {
            guard await coordinator.status().isActive else { return }
            isSwitching = true
            waitsForBlocking = true
            await coordinator.stop()
        }
        isSwitching = false
        await refresh()
        if goal != nil { await reachGoal() }
    }

    /// After other settings took the place of the old ones. It never starts by itself, because the system asks about that.
    func stopIfUnwanted() async {
        guard isIncluded, !isSwitching, !settings.configuration.dnsShieldSettings.isEnabled else { return }
        waitsForBlocking = false
        if await coordinator.status().isActive { await coordinator.stop() }
        await refresh()
    }

    // MARK: - Status

    func observeStatus() {
        guard observation == nil, isIncluded else { return }
        let updates = coordinator.statusUpdates()
        observation = Task { [weak self] in
            for await status in updates {
                guard let self, !Task.isCancelled else { break }
                await self.show(status)
            }
        }
    }

    func refresh() async {
        isOtherVPNOn = checkForOtherVPN()
        await show(await coordinator.status())
    }

    /// Shows the status, after one attempt to repair a shield that runs without the current rules.
    private func show(_ newStatus: DNSTunnelStatus) async {
        var newStatus = newStatus
        if newStatus == .notFiltering(.rulesNotLoaded), settings.configuration.dnsBlocklistHash != nil, !isSwitching {
            await coordinator.reloadRulesIfRunning()
            newStatus = await coordinator.status()
        }
        let newSnapshot = newStatus.isActive ? await coordinator.fetchLiveSnapshot() : nil
        if status != newStatus { status = newStatus }
        if snapshot != newSnapshot { snapshot = newSnapshot }
    }

    /// An app update brings a new macOS extension, but the system keeps running the old one until asked.
    func updateExtensionIfNeeded() async {
        do {
            guard try await coordinator.updateExtensionIfNeeded() else { return }
        } catch {
            settings.messages[.error] = error.localizedDescription
        }
        await refresh()
    }

    func clearLog() async {
        await coordinator.clearLiveLog()
        await refresh()
    }

    // MARK: - Settings

    /// Saves the settings. Returns `false`, changing nothing, if they name a service that does not answer.
    @discardableResult
    func change(_ change: @escaping @Sendable (inout DNSShieldSettings) -> Void) async -> Bool {
        let before = settings.configuration.dnsShieldSettings
        var after = before
        change(&after)
        if after.primaryEndpoint != before.primaryEndpoint {
            isCheckingResolver = true
            defer { isCheckingResolver = false }
            guard await answers(after.primaryEndpoint) else {
                settings.messages[.error] = String(localized: .dnsServiceKept(after.primaryEndpoint.name, before.primaryEndpoint.name))
                return false
            }
            settings.messages[.error] = nil
        }
        guard await settings.save({ change(&$0.dnsShieldSettings) }) else { return true }
        if before.customBlockedDomains != after.customBlockedDomains || before.customAllowedDomains != after.customAllowedDomains {
            await rules.build(tellsExtensions: true) // The names to block are part of the compiled rules.
        } else {
            await coordinator.reloadRulesIfRunning()
        }
        await refresh()
        return true
    }

    /// Always blocks or always allows a name, or neither if `isBlocked` is `nil`.
    func decide(_ domain: String, isBlocked: Bool?) async {
        await change { settings in
            settings.customBlockedDomains.removeAll { $0 == domain }
            settings.customAllowedDomains.removeAll { $0 == domain }
            switch isBlocked {
            case true?: settings.customBlockedDomains = (settings.customBlockedDomains + [domain]).sorted()
            case false?: settings.customAllowedDomains = (settings.customAllowedDomains + [domain]).sorted()
            case nil: break
            }
        }
    }

    /// Lets the network's own DNS server answer for this name and those below it.
    func addNetworkDomain(_ domain: String) async {
        await change { $0.networkDNSDomains = Set($0.networkDNSDomains + [domain]).sorted() }
    }

    /// What someone typed as the name of a server, or nothing if it is none.
    static func domain(from text: String) -> String? {
        DomainNormalizer.serverName(from: text)
    }
}
