// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// The pages in the sidebar of the settings, on the Mac, on iPad and on an open iPhone Duo.
enum SettingsPane: String, Identifiable {
    case general, addOns, backup, advanced
    // In the list on iPhone, which has the rest of "General" and "Advanced" itself.
    case updates, extra, ruleHelper, diagnostics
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

    /// The page of the sidebar that has what this one shows on iPhone.
    var inSidebar: SettingsPane {
        switch self {
        case .updates: .general
        case .extra, .ruleHelper, .diagnostics: .advanced
        default: self
        }
    }

    var title: LocalizedStringResource {
        switch self {
        case .general: .settingsGeneral
        case .addOns: .addOnsTitle
        case .backup: BuildFeature.included.contains(.iCloudSync) ? .backupPage : .backupTitle
        case .advanced: .advancedTitle
        case .updates: .updateTitle
        case .extra: .commonExtra
        case .ruleHelper: .helperTitle
        case .diagnostics: .aboutTitle
        case .help: .helpTitle
        case .news: .newsRow
        case .privacy: .privacyTitle
        case .credits: .creditsTitle
        }
    }

    var image: Image {
        switch self {
        case .general: Image(systemName: "gearshape")
        case .addOns: Image(systemName: "puzzlepiece")
        case .backup: Image(systemName: BuildFeature.included.contains(.iCloudSync) ? "icloud" : "externaldrive")
        case .advanced: Image(systemName: AdvancedModeSection.symbol)
        case .updates: Image(systemName: "arrow.triangle.2.circlepath")
        case .extra: .aspis
        case .ruleHelper: Image(systemName: "wand.and.stars")
        case .diagnostics: Image(systemName: "info.circle")
        case .help: Image(systemName: "questionmark.circle")
        case .news: Image(systemName: "sparkles")
        case .privacy: Image(systemName: "hand.raised")
        case .credits: Image(systemName: "heart")
        }
    }

    var label: some View {
        Label { Text(title) } icon: { image }
    }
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
                AdvancedModeSection(model: model, isPointedAt: Bindable(AppNavigation.shared).pointsAtAdvancedMode)
                if model.isAdvanced {
                    WebExtensionSection(services: services)
                    RuleHelperSettingsSections(services: services)
                    DiagnosticsSections(services: services)
                }
            case .updates: UpdatesSection(services: services)
            case .extra: WebExtensionSection(services: services)
            case .ruleHelper: RuleHelperSettingsSections(services: services)
            case .diagnostics: DiagnosticsSections(services: services)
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
