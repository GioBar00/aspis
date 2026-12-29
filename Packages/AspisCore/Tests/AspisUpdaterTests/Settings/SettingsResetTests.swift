// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import Foundation
import Testing

@Suite("Resetting the settings")
struct SettingsResetTests {
    typealias Change = @Sendable (inout AspisConfiguration) -> Void

    /// Everything someone can change without Advanced Mode, and what Aspis writes by itself.
    private static let standard: [Change] = [
        { $0.isBlockingOn = false },
        { ProtectionCategory.ads.set(enabled: false, in: &$0.enabledListIDs) },
        { ProtectionCategory.popups.set(enabled: true, in: &$0.enabledListIDs) },
        { $0.allowlistedDomains = ["example.com"] },
        { $0.customRulesText = "example.com##.promo\n" },
        { $0.updatePolicy.backgroundRefreshEnabled = false },
        { $0.updatePolicy.usesCellularData = true },
        { $0.updatePolicy.lastSyncAttemptAt = .now },
        { $0.dnsShieldSettings.isEnabled = true },
        { $0.interfaceSettings = InterfaceSettings(isAdvanced: true, theme: .bronze) },
        { $0.addOns[.skipSponsors] = true },
        { $0.listStates["easylist"] = ListSyncState(listID: "easylist") },
        { $0.compiledChoices = "abc" },
        { $0.safariSwitchesSeenOn = [.extra] },
    ]

    private static let advanced: [Change] = [
        { $0.enabledListIDs.remove("easylist") },
        { $0.enabledListIDs.insert("urlhaus-1") },
        { $0.enabledListIDs.remove("ublock-unbreak") },
        { $0.customSubscriptions = [CustomSubscription(name: "Mine", urlString: "https://example.com/list.txt")] },
        { $0.customRulesText = "||ads.example^" },
        { $0.usesOwnRules = false },
        { $0.updatePolicy.minimumRefreshIntervalHours = 48 },
        { $0.webExtensionSettings.showBadgeCounts = false },
        { $0.dnsShieldSettings.upstreamPreset = .customDoH },
        { $0.dnsShieldSettings.networkDNSDomains = ["home.example"] },
        { $0.aiSettings.isEnabled = false },
    ]

    @Test("What standard mode shows is no advanced change, and stays", arguments: standard.indices)
    func standardChange(_ index: Int) {
        var settings = AspisConfiguration()
        Self.standard[index](&settings)
        #expect(settings != AspisConfiguration())
        #expect(!settings.hasAdvancedChanges)
        #expect(settings.resetting(.advanced) == settings)
    }

    @Test("What only Advanced Mode shows is one, and goes", arguments: advanced.indices)
    func advancedChange(_ index: Int) {
        var settings = AspisConfiguration()
        Self.standard.forEach { $0(&settings) }
        let before = settings
        #expect(!before.hasAdvancedChanges)
        let rules = settings.customRulesText
        Self.advanced[index](&settings)
        // Ads are off here, so these two would say nothing.
        if index == 0 { ProtectionCategory.ads.set(enabled: true, in: &settings.enabledListIDs); settings.enabledListIDs.remove("easylist") }
        #expect(settings.hasAdvancedChanges)
        let after = settings.resetting(.advanced)
        #expect(!after.hasAdvancedChanges)
        #expect(after.allowlistedDomains == before.allowlistedDomains && after.addOns == before.addOns)
        if settings.customRulesText == rules { #expect(after.customRulesText == rules) }
    }

    @Test("The default DNS service of 1.1 stays after an update, and is no advanced change")
    func formerDefault() throws {
        var settings = AspisConfiguration()
        settings.dnsShieldSettings.upstreamPreset = .quad9DoH
        let stored = try JSONDecoder().decode(AspisConfiguration.self, from: JSONEncoder().encode(settings))
        #expect(stored.dnsShieldSettings.upstreamPreset == .quad9DoH && !stored.hasAdvancedChanges)
        #expect(stored.resetting(.advanced).dnsShieldSettings.upstreamPreset == .cloudflareDoH)
    }

    @Test("Own rules are added once each, and work again")
    func addingRules() {
        var settings = AspisConfiguration()
        settings.customRulesText = "||a.example^"
        settings.usesOwnRules = false
        var isNew = settings.addOwnRules(["||a.example^", "||b.example^", "||b.example^"])
        #expect(isNew)
        #expect(settings.customRulesText == "||a.example^\n||b.example^" && settings.usesOwnRules)
        isNew = settings.addOwnRules(["||b.example^"])
        #expect(!isNew)
    }

    @Test("Hidden parts stay when the other own rules go")
    func hiddenParts() {
        var settings = AspisConfiguration()
        settings.customRulesText = "! Mine\nexample.com##.promo\n||ads.example^\nexample.org##.box"
        #expect(settings.resetting(.advanced).customRulesText == "example.com##.promo\nexample.org##.box")
    }

    @Test("Everything goes back to the defaults, except what Aspis found out by itself")
    func everything() {
        var settings = AspisConfiguration()
        (Self.standard + Self.advanced).forEach { $0(&settings) }
        var expected = AspisConfiguration()
        expected.derivedState = settings.derivedState
        #expect(settings.resetting(.everything) == expected)
        #expect(!expected.listStates.isEmpty)
    }

    @Test("A reset and a restored backup keep a copy of the settings from before, which brings them back")
    func copies() async throws {
        let store = makeTempStore()
        try await store.mutateConfiguration { $0.allowlistedDomains = ["example.com"] }
        let backup = try await store.exportBackup()

        #expect(try await store.reset(.everything).allowlistedDomains.isEmpty)
        let copy = try #require(EarlierSettings.all(in: store.container).first)
        #expect(try await store.importBackup(copy.backup()).allowlistedDomains == ["example.com"])
        #expect(EarlierSettings.all(in: store.container).count == 2)
        _ = try await store.importBackup(backup)
        #expect(EarlierSettings.all(in: store.container).count == 3)
    }

    @Test("Copies made at the same moment are all kept, the newest first")
    func sameMoment() throws {
        let store = makeTempStore()
        for number in 1...4 {
            var settings = AspisConfiguration()
            settings.customRulesText = "\(number)"
            try EarlierSettings.keep(settings, in: store.container)
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let kept = try EarlierSettings.all(in: store.container).map { try decoder.decode(AspisBackup.self, from: $0.backup()).customRulesText }
        #expect(kept == ["4", "3", "2", "1"])
    }
}
