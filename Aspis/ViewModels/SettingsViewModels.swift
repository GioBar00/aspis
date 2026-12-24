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

/// When Aspis looks for newer lists, and whether the Mac opens it at login.
@Observable
@MainActor
final class UpdateSettingsViewModel {
    @ObservationIgnored private let services: AppServices

    init(_ services: AppServices) { self.services = services }

    var isAdvanced: Bool { services.settings.configuration.interfaceSettings.isAdvanced }

    subscript<Value: Sendable>(field: WritableKeyPath<UpdatePolicy, Value> & Sendable) -> Value {
        get { services.settings.configuration.updatePolicy[keyPath: field] }
        set { services.settings.set { $0.updatePolicy[keyPath: field] = newValue } then: { self.services.applyUpdatePolicy() } }
    }

    #if os(macOS)
    var opensAtLogin: Bool {
        get { services.loginItem.isOn }
        set { services.loginItem.isOn = newValue }
    }

    var needsApprovalForLogin: Bool { services.loginItem.status == .requiresApproval }

    func openLoginItemsSettings() { services.loginItem.openSystemSettings() }
    #endif
}

@Observable
@MainActor
final class SyncViewModel {
    var isAskingToDelete = false
    /// The settings someone is asked about before they replace the present ones.
    var settingsToRestore: SettingsSync.EarlierSettings?

    @ObservationIgnored private let services: AppServices
    private var sync: SyncService { services.sync }

    init(_ services: AppServices) { self.services = services }

    var isOn: Bool {
        get { sync.status.isOn }
        set { sync.setOn(newValue) }
    }

    var includesWebsites: Bool {
        get { sync.status.includesWebsites }
        set { sync.setIncludesWebsites(newValue) }
    }

    var isSyncing: Bool { sync.isSyncing }
    var problem: String? { sync.problem?.text }
    var earlierSettings: [SettingsSync.EarlierSettings] { sync.earlierSettings }

    var lastSync: String {
        guard let date = sync.status.lastSyncedAt else { return String(localized: .syncNever) }
        // "In 0 seconds" would be odd.
        return date.timeIntervalSinceNow > -60 ? String(localized: .syncJustNow) : date.formatted(.relative(presentation: .named))
    }

    static func name(of settings: SettingsSync.EarlierSettings) -> String {
        settings.date.formatted(date: .abbreviated, time: .shortened)
    }

    func syncNow() { Task { await sync.syncNow() } }

    func delete() { sync.deleteFromCloud() }

    var isAskingToRestore: Bool {
        get { settingsToRestore != nil }
        set { if !newValue { settingsToRestore = nil } }
    }

    func restore(_ settings: SettingsSync.EarlierSettings) {
        Task {
            do {
                try await services.restoreBackup(settings.backup())
                services.settings.messages[.status] = String(localized: .syncEarlierRestored)
            } catch {
                services.settings.messages[.error] = String(localized: .backupRestoreFailed(error.localizedDescription))
            }
        }
    }
}

@Observable
@MainActor
final class BackupViewModel {
    var isExporting = false
    var isImporting = false
    /// The file someone is asked about before it replaces their settings.
    private(set) var backupToRestore: URL?

    @ObservationIgnored private let services: AppServices

    init(_ services: AppServices) { self.services = services }

    var isAskingToReplace: Bool {
        get { backupToRestore != nil }
        set { if !newValue { backupToRestore = nil } }
    }

    var backup: BackupFile {
        BackupFile(
            configuration: services.settings.configuration,
            filename: "aspis-backup-\(Date.now.formatted(.iso8601.year().month().day())).json"
        )
    }

    func exported(_ result: Result<URL, any Error>) {
        if case .failure(let error) = result {
            services.settings.messages[.error] = String(localized: .backupSaveFailed(error.localizedDescription))
        }
    }

    func chosen(_ result: Result<URL, any Error>) {
        switch result {
        case .success(let url): backupToRestore = url
        case .failure(let error): showFailure(error)
        }
    }

    func restore(_ url: URL) {
        Task {
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            do {
                try await services.restoreBackup(Data(contentsOf: url))
                services.settings.messages[.status] = String(localized: .backupRestored)
                await services.rules.updateIfDue()
            } catch {
                showFailure(error)
            }
        }
    }

    private func showFailure(_ error: any Error) {
        services.settings.messages[.error] = String(localized: .backupRestoreFailed(error.localizedDescription))
    }
}

/// A backup that is written only when someone saves or sends it.
struct BackupFile: Transferable, Sendable {
    let configuration: AspisConfiguration
    let filename: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { file in
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            return try encoder.encode(AspisBackup(from: file.configuration))
        }
        .suggestedFileName { $0.filename }
    }
}

/// Advanced mode: Aspis: Extra, the rule helper and the technical details.
@Observable
@MainActor
final class AdvancedSettingsViewModel {
    @ObservationIgnored private let services: AppServices
    private var configuration: AspisConfiguration { services.settings.configuration }

    init(_ services: AppServices) { self.services = services }

    /// Aspis: Extra gets them with the rules.
    subscript(extra field: WritableKeyPath<WebExtensionSettings, Bool> & Sendable) -> Bool {
        get { configuration.webExtensionSettings[keyPath: field] }
        set { services.rules.set { $0.webExtensionSettings[keyPath: field] = newValue } }
    }

    subscript(helper field: WritableKeyPath<AISettings, Bool> & Sendable) -> Bool {
        get { configuration.aiSettings[keyPath: field] }
        set { services.settings.set { $0.aiSettings[keyPath: field] = newValue } }
    }

    var appleIntelligence: LocalAIReadiness { services.ruleHelper.readiness }

    let version = Bundle.main.versionAndBuild
    let edition = BuildFlavor.current == .appStore ? "App Store" : String(localized: .aboutEditionPersonal)
    let appGroup = ContentBlockerSlot.resolvedAppGroupIdentifier()
    /// For a message about a fault. In English, for whoever reads it, and without websites, own rules or addresses of own lists.
    func copyDetails() {
        let safari = services.safari
        let states = SafariSwitch.allCases.map { "\($0.rawValue)=\(Self.word(for: safari.monitor.switches?.states[$0]))" }
        let failed = configuration.listStates.values.filter { $0.lastError != nil && !$0.listID.hasPrefix("custom-") }.map(\.listID).sorted()
        let rules = report?.slots.map { "\($0.slot.rawValue)=\($0.ruleCount)" } ?? []
        var lines = [
            "Aspis \(version), \(BuildFlavor.current.rawValue)",
            "System: \(Self.system), \(Bundle.main.preferredLocalizations.first ?? "?")",
            "Blocking: \(configuration.isBlockingOn ? "on" : "off")",
            "Safari: \(states.joined(separator: ", ")), every website=\(configuration.extraRunsOnEveryWebsite)",
            "Rules: \(rules.joined(separator: ", ")), built \(report?.compiledAt.formatted(.iso8601) ?? "never")",
            "Lists: \(configuration.enabledListIDs.sorted().joined(separator: ", "))",
            "Last update: \(configuration.updatePolicy.lastSuccessfulSyncAt?.formatted(.iso8601) ?? "never"), failed: \(failed.isEmpty ? "none" : failed.joined(separator: ", "))",
            "Own: \(configuration.usesOwnRules ? "on" : "off"), lists=\(configuration.customSubscriptions.count), "
                + "rule lines=\(configuration.customRulesText.split(whereSeparator: \.isNewline).count), paused websites=\(configuration.allowlistedDomains.count)",
            "iCloud: \(services.sync.status.isOn ? "on" : "off")",
        ]
        if services.features.contains(.dnsShield) {
            let isOn = configuration.dnsShieldSettings.isEnabled
            lines.append("DNS Shield: \(isOn ? "on" : "off"), \(services.dnsShield.status), \(configuration.dnsShieldSettings.upstreamPreset.rawValue)")
        }
        let text = lines.joined(separator: "\n")
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
        services.settings.messages[.status] = String(localized: .aboutCopied)
    }

    private static func word(for state: SlotExtensionState?) -> String {
        switch state {
        case .enabled: "on"
        case .disabled: "off"
        case .unknown, nil: "unknown"
        }
    }

    private static var system: String {
        var info = utsname()
        uname(&info)
        let machine = withUnsafeBytes(of: info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        #if os(macOS)
        return "macOS \(ProcessInfo.processInfo.operatingSystemVersionString), \(machine)"
        #else
        return "iOS \(ProcessInfo.processInfo.operatingSystemVersionString), \(machine)"
        #endif
    }

    var isUnsigned: Bool { !services.hasSharedFolder }
    var report: CompilationReport? { configuration.lastCompilationReport }
}

@Observable
@MainActor
final class AddOnsViewModel {
    let addOns = AddOn.included()

    @ObservationIgnored private let services: AppServices
    private var settings: AddOnSettings { services.settings.configuration.addOns }

    init(_ services: AppServices) { self.services = services }

    // No rule depends on the add-ons, so nothing is compiled.

    subscript(isOn addOn: AddOn) -> Bool {
        get { settings[addOn] }
        set { services.settings.set { $0.addOns[addOn] = newValue } then: { await self.services.safari.notifyExtra() } }
    }

    subscript(skips category: SponsorCategory) -> Bool {
        get { settings.alsoSkips.contains(category) }
        set {
            services.settings.set {
                if newValue { $0.addOns.alsoSkips.insert(category) } else { $0.addOns.alsoSkips.remove(category) }
            } then: { await self.services.safari.notifyExtra() }
        }
    }
}

private extension Bundle {
    var version: String { object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
    var versionAndBuild: String { "\(version) (\(object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""))" }
}
