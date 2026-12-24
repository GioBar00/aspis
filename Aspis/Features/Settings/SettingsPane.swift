// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// The pages of the settings, the same on every device.
enum SettingsPane: String, Identifiable {
    case general, addOns, backup, advanced
    // On the Mac in the Help menu.
    case help, news, privacy, credits

    static let key = "aspis.settingsPane"

    /// The one the Mac's window shows, and opens with the next time.
    static var current: SettingsPane {
        get { UserDefaults.standard.string(forKey: key).flatMap(SettingsPane.init) ?? .general }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    static func main(hasAddOns: Bool) -> [SettingsPane] {
        hasAddOns ? [.general, .addOns, .backup, .advanced] : [.general, .backup, .advanced]
    }

    static let helpPages: [SettingsPane] = [.help, .news, .privacy, .credits]

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .general: .settingsGeneral
        case .addOns: .addOnsTitle
        case .backup: BuildFeature.included.contains(.iCloudSync) ? .backupPage : .backupTitle
        case .advanced: .advancedTitle
        case .help: .helpTitle
        case .news: .newsRow
        case .privacy: .privacyTitle
        case .credits: .creditsTitle
        }
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .addOns: "puzzlepiece"
        case .backup: BuildFeature.included.contains(.iCloudSync) ? "icloud" : "externaldrive"
        case .advanced: AdvancedModeSection.symbol
        case .help: "questionmark.circle"
        case .news: "sparkles"
        case .privacy: "hand.raised"
        case .credits: "heart"
        }
    }

    var label: some View { Label(title, systemImage: systemImage) }
}

/// What a page of the settings shows.
struct SettingsPage: View {
    let pane: SettingsPane
    @Bindable var model: SettingsViewModel
    let services: AppServices

    var body: some View {
        switch pane {
        case .addOns where model.hasAddOns: AddOnsView(services: services)
        case .help, .news, .privacy, .credits: HelpPage(pane: pane, features: services.features)
        default: form.pageTitle(pane.title, isInline: true)
        }
    }

    private var form: some View {
        Form {
            switch pane {
            case .backup:
                if model.hasSync { SyncSections(services: services) }
                BackupSection(services: services)
            case .advanced:
                AdvancedModeSection(model: model)
                if model.isAdvanced {
                    WebExtensionSection(services: services)
                    RuleHelperSettingsSections(services: services)
                    DiagnosticsSections(services: services)
                }
            default:
                ThemeSection(model: model)
                UpdatesSection(services: services)
                Section { Toggle(.noticeToggle, isOn: $model.tellsWhenProtectionStops) }
                Section { LanguageRow(language: model.language) } footer: {
                    #if os(macOS)
                    Text(.settingsLanguageWhereMac)
                    #else
                    Text(.settingsLanguageWhereIos) // iOS does not always go to the page of the app that asks for it.
                    #endif
                }
            }
        }
    }
}
