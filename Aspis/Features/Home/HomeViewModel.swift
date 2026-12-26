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

    // MARK: - A new version of Aspis

    var newVersion: NewVersion? { services.newVersions.offer }
    /// Both have their build if nothing else tells them apart.
    var newVersionName: String {
        guard let newVersion else { return "" }
        guard services.newVersions.isOnlyNewBuild, let build = newVersion.build else { return newVersion.version }
        return "\(newVersion.version) (\(build))"
    }
    var installedVersion: String { services.newVersions.isOnlyNewBuild ? Bundle.main.versionAndBuild : Bundle.main.version }
    var isNewVersionInAppStore: Bool { BuildFlavor.current == .appStore }
    var canInstallNewVersion: Bool { services.newVersions.canInstall }
    var installation: NewVersionInstallation? { services.newVersions.installation }
    func installNewVersion() async { await services.newVersions.install() }
    func cancelInstallation() { services.newVersions.cancelInstallation() }
    func skipNewVersion() { services.newVersions.skip() }

    // MARK: - Setting up Safari

    var protection: SafariProtection { services.safari.protection }
    var switchCount: Int { services.safari.switchCount }
    var enabledSwitchCount: Int { services.safari.enabledSwitchCount }
    var switchesOff: [SafariSwitch] { SafariSwitch.allCases.filter { services.safari.monitor.switches?.states[$0] == .disabled } }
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
