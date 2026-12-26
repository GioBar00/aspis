// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation
import Observation
import SwiftUI

/// Whether Aspis works, in words and with the shield, and the two buttons below it. The home screen, the Mac's menu bar panel
/// and its menus share one.
@Observable
@MainActor
final class ProtectionViewModel {
    let shield: ShieldPlayer

    @ObservationIgnored private let services: AppServices
    private var configuration: AspisConfiguration { services.settings.configuration }
    private var safari: SafariService { services.safari }

    init(_ services: AppServices) {
        self.services = services
        shield = ShieldPlayer(memory: services.memory)
    }

    // MARK: - The switch for all blocking

    var isBlockingOn: Bool { configuration.isBlockingOn }

    /// With every switch in Safari off, there is nothing Aspis could switch off itself.
    var canSwitchBlocking: Bool {
        guard isBlockingOn else { return true }
        return switch safari.protection {
        case .off: false
        case .checking: !configuration.safariSwitchesSeenOn.isEmpty
        case .unknown, .partlyOn, .on: true
        }
    }

    func switchBlocking() {
        if canSwitchBlocking { services.setBlocking(!isBlockingOn) }
    }

    // MARK: - Updating

    var isWorkingOnRules: Bool { services.rules.isWorking }
    var lastUpdateFailed: Bool { services.rules.lastUpdateFailed }
    var lastUpdate: Date? { configuration.updatePolicy.lastSuccessfulSyncAt }

    func update(reduceMotion: Bool) async {
        // Nothing would bounce off a shield that is down.
        guard isBlockingOn else { return _ = await updateNow() }
        await shield.update(reduceMotion: reduceMotion) {
            if case .failed = await self.updateNow() { false } else { true }
        }
    }

    /// The shield shows that it is done, which VoiceOver does not see. Everything else comes as a message, and those are read out.
    private func updateNow() async -> RuleService.Outcome {
        let outcome = await services.rules.updateNow()
        if outcome == .done, !configuration.interfaceSettings.isAdvanced {
            AccessibilityNotification.Announcement(String(localized: .updateJustNow)).post()
        }
        return outcome
    }

    /// Not at once, or a second tap on the button would stop what the first one started.
    var canCancelUpdate: Bool { (services.rules.download?.pace ?? .usual) != .usual }

    func cancelUpdate() { services.rules.cancelDownload() }

    /// Whether the button and the text below it speak of an update. Not while Safari only loads rules that are here already.
    var isShowingListUpdate: Bool { shield.isShowingUpdate && services.rules.latestWork == .updating }

    /// How far the update is. The lists come first; building the rules from them often takes longer, and nobody can count it.
    var updateProgress: LocalizedStringResource? {
        guard isShowingListUpdate else { return nil }
        guard let download = services.rules.download else { return .updatePreparing }
        // Before the first answer there is nothing to say yet.
        return download.listCount > 0 ? .updateChecked(download.finishedLists, download.listCount) : nil
    }

    var isDownloadSlow: Bool { services.rules.download?.pace == .slow }

    // MARK: - The shield

    /// What the shield has to say now.
    var look: ShieldLook {
        guard isBlockingOn else { return .switchedOff }
        return switch safari.protection {
        case .checking, .unknown: .unknown
        case .off: .off
        case .partlyOn: .partlyOn
        case .on: .on
        }
    }

    func showShield(isWatched: Bool, reduceMotion: Bool) {
        let blocked = ProtectionCategory.allCases.filter { $0.state(in: configuration.enabledListIDs) != .off }
        shield.show(look, categories: blocked, isWatched: isWatched, reduceMotion: reduceMotion)
    }

    /// Shows the work on the rules that goes on now, if any, whatever started it.
    func followWork(reduceMotion: Bool) {
        shield.follow(reduceMotion: reduceMotion) { [services] in
            services.rules.isWorking
        } worked: { [services] isAskedFor in
            // Without a connection an automatic update just tries again later. That is no reason for a warning.
            isAskedFor ? !services.rules.lastUpdateFailed : services.settings.messages[.error] == nil
        }
    }

    // MARK: - In words

    /// Whether the text says that all blocking is off. While the shield rises, it waits for its sign.
    var isOff: Bool { shield.look == .switchedOff || !isBlockingOn }

    /// The last state stays while Aspis asks Safari again, and this says that it is not confirmed yet.
    var isAskingSafari: Bool { safari.monitor.isAsking && !isOff && state != .checking && !isUpdating }

    /// Says so for as long as the shield shows it. What is wrong in Safari is more important and stays.
    var isUpdating: Bool { shield.isShowingUpdate && !isOff && state == .on }

    /// The line below the title meanwhile. After blocking was off, Safari blocks nothing until it has loaded the rules.
    var updatingText: LocalizedStringResource { services.rules.latestWork == .updating ? .homeUpdatingText : .homeLoadingText }

    /// While the shield turns on, the text waits for its sign.
    var state: SafariProtection {
        guard safari.protection == .on else { return safari.protection }
        return switch shield.turningOnFrom {
        case .off: .off
        case .partlyOn: .partlyOn
        default: .on
        }
    }

    var title: LocalizedStringResource {
        if isOff { return .homeSwitchedOffTitle }
        return switch state {
        case .on:
            if !isUpdating { .homeOnTitle } else if services.rules.latestWork == .updating { .homeUpdatingTitle } else { .homeLoadingTitle }
        case .partlyOn: safari.switchesGoneOff.isEmpty ? .homePartlyTitle : .homeGoneOffTitle
        case .off: .homeOffTitle
        case .checking: .homeCheckingTitle
        case .unknown: .homeUnknownTitle
        }
    }

    var subtitle: LocalizedStringResource {
        if isOff {
            return AddOn.included().contains { configuration.addOns[$0] } ? .homeSwitchedOffTextAddOns : .homeSwitchedOffText
        }
        let switchCount = LocalizedStringResource.homePartlyText(safari.enabledSwitchCount, safari.switchCount)
        return switch state {
        case .on: safari.monitor.switches?.saysWhetherExtraIsOn == false ? .homeOnTextWithoutExtra : .homeOnText
        case .partlyOn: switchCount
        case .off: safari.switchesGoneOff.isEmpty ? .homeOffText : switchCount
        case .checking: .homeCheckingText
        case .unknown: .homeUnknownText
        }
    }

    var menuBarSymbol: String {
        guard isBlockingOn else { return "shield.slash" }
        return switch safari.protection {
        case .on: "checkmark.shield.fill"
        case .partlyOn: "exclamationmark.shield.fill"
        case _ where services.dnsShield.status.isFiltering: "shield.lefthalf.filled"
        case .checking, .unknown: "shield"
        case .off: "shield.slash"
        }
    }
}
