// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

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

    func copyDetails() {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(details, forType: .string)
        #else
        UIPasteboard.general.string = details
        #endif
        services.settings.messages[.status] = String(localized: .aboutCopied)
    }

    /// For a message about a fault. In English, for whoever reads it, and without websites, own rules or addresses of own lists.
    var details: String {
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
        return lines.joined(separator: "\n")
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
