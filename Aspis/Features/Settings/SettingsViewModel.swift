// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// The settings page on iPhone and the settings window on the Mac: which pages there are, and the app's colour and mode.
@Observable
@MainActor
final class SettingsViewModel {
    @ObservationIgnored let services: AppServices
    private var configuration: AspisConfiguration { services.settings.configuration }

    init(_ services: AppServices) { self.services = services }

    var hasAddOns: Bool { !AddOn.included().isEmpty }
    var hasDNSShield: Bool { services.features.contains(.dnsShield) }

    var theme: AppTheme {
        get { configuration.interfaceSettings.theme }
        set { services.setInterface { $0.theme = newValue } }
    }

    var isAdvanced: Bool {
        get { configuration.interfaceSettings.isAdvanced }
        set { services.setInterface { $0.isAdvanced = newValue } }
    }

    // MARK: - Turning Advanced Mode on

    /// The page that says what Advanced Mode brings and what can go wrong with it.
    var isIntroducingAdvanced = false
    @ObservationIgnored private var hasAgreed = false

    /// Goes on only after that page.
    var advancedSwitch: Bool {
        get { isAdvanced }
        set { if newValue { isIntroducingAdvanced = true } else { isAdvanced = false } }
    }

    func agreeToAdvanced() {
        hasAgreed = true
        isIntroducingAdvanced = false
    }

    /// The switch moves when the page is gone, so that it can be seen.
    func introductionClosed() {
        if hasAgreed { isAdvanced = true }
        hasAgreed = false
    }

    // MARK: - What was changed in Advanced Mode

    /// Something is not as Aspis set it, and only Advanced Mode shows it.
    var hasAdvancedChanges: Bool { configuration.hasAdvancedChanges }
    var isAskingToReset = false
    var resetText: String { services.resetText(.advancedResetText, whileSyncing: .advancedResetSync) }

    func resetAdvanced() { services.resetAndTell(.advanced) }

    // MARK: - What the rows say

    /// The language Aspis is in now, by its own name. The system keeps the choice for each app.
    var language: String {
        let code = Bundle.main.preferredLocalizations.first ?? "en"
        let locale = Locale(identifier: code)
        return locale.localizedString(forIdentifier: code)?.capitalized(with: locale) ?? code
    }

    var tellsWhenProtectionStops: Bool {
        get { services.notice.isOn }
        set { services.notice.setOn(newValue) }
    }

    var hasSync: Bool { services.sync.isAvailable }
    var syncsSettings: Bool { services.sync.status.isOn }
    var backupTitle: LocalizedStringResource { hasSync ? .backupPage : .backupTitle }

    var updatesAutomatically: Bool { configuration.updatePolicy.backgroundRefreshEnabled }

    /// How many add-ons are on.
    var addOnsSummary: String {
        let count = AddOn.included().count { configuration.addOns[$0] }
        return count == 0 ? String(localized: .commonOff) : count.formatted()
    }

    var version: String { isAdvanced ? Bundle.main.versionAndBuild : Bundle.main.version }
    let copyright = Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String
}
