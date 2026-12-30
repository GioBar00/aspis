// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
@testable import AspisEngine
import AspisModel
import Foundation
import Testing

@Suite("Parts of Aspis that are off on one website")
struct WebsiteExceptionTests {
    @Test("A part is off on the website and below it, and turning it on again also ends an exception further up")
    func setting() {
        var config = AspisConfiguration()
        config.setPartsOff([.ads, .page], on: "example.com")
        #expect(config.partsOff(on: "news.example.com") == [.ads, .page])
        #expect(config.partsOff(on: "example.org").isEmpty)

        config.setPartsOff([.ads, .trackers], on: "news.example.com")
        #expect(config.partsOff(on: "news.example.com") == [.ads, .trackers])
        #expect(config.partsOff(on: "example.com") == [.ads])
        #expect(config.websiteExceptions.map(\.website) == ["example.com", "news.example.com"])

        config.setPartsOff([], on: "news.example.com")
        #expect(config.websiteExceptions.isEmpty)
    }

    @Test("One part goes off and on by itself, and the others stay as they are")
    func onePart() {
        var config = AspisConfiguration()
        config.setPartsOff([.ads], on: "example.com")
        config.set(.doNotSell, isOn: false, on: "example.com")
        #expect(config.partsOff(on: "example.com") == [.ads, .doNotSell])
        #expect(config.exceptions(for: .doNotSell) == ["example.com"] && config.exceptions(for: .trackers).isEmpty)
        config.set(.doNotSell, isOn: true, on: "example.com")
        #expect(config.partsOff(on: "example.com") == [.ads])
    }

    @Test("Each blocker does nothing on the paused websites and those where its part is off")
    func compiling() throws {
        let lists = [
            FilterParser().parse("||ads.test^", listID: "a", slot: .ads), FilterParser().parse("||spy.test^", listID: "p", slot: .privacy)
        ]
        let exemptions = WebsiteExemptions(paused: ["paused.test"], exceptions: [WebsiteException(website: "shop.test", parts: [.ads, .links])])
        let output = SafariRuleCompiler().compile(parsedLists: lists, paused: exemptions.bySlot)
        for slot in ContentBlockerSlot.allCases {
            let json = try #require(output.payloads[slot]?.jsonData)
            let last = try #require(JSONDecoder().decode([SafariContentBlockerRule].self, from: json).last)
            #expect(last.trigger.ifDomain == (slot == .ads ? ["*paused.test", "*shop.test"] : ["*paused.test"]), "\(slot)")
        }
        #expect(exemptions.websites(without: .links) == ["paused.test", "shop.test"])
    }

    @Test("Without exceptions, the choices look the same as before there were any, so nothing is compiled again")
    func fingerprint() {
        var config = AspisConfiguration()
        let before = config.ruleChoicesFingerprint
        config.setPartsOff([.ads], on: "example.com")
        #expect(config.ruleChoicesFingerprint != before)
        config.setPartsOff([], on: "example.com")
        #expect(config.ruleChoicesFingerprint == before)
    }

    @Test("A part that only a newer version knows is left out, and the rest is read")
    func newerParts() throws {
        let saved = Data(#"{"websiteExceptions": [{"id": "example.com", "parts": ["ads", "telepathy"]}]}"#.utf8)
        #expect(try JSONDecoder().decode(AspisConfiguration.self, from: saved).websiteExceptions == [WebsiteException(website: "example.com", parts: [.ads])])
    }

    @Test("They are part of a backup and stay when only the advanced settings are reset")
    func backupAndReset() throws {
        var config = AspisConfiguration()
        config.setPartsOff([.nuisances], on: "example.com")
        var restored = AspisConfiguration()
        try AspisStore.changes(of: AspisBackup(from: config))(&restored)
        #expect(restored.websiteExceptions == config.websiteExceptions)
        #expect(config.resetting(.advanced).websiteExceptions == config.websiteExceptions)
        #expect(config.resetting(.everything).websiteExceptions.isEmpty)
    }

    @Test("They go to iCloud with the paused websites, which have a switch of their own")
    func sync() throws {
        var config = AspisConfiguration()
        config.setPartsOff([.ads], on: "example.com")
        #expect(SyncedPart.choices.value(of: config)["websiteExceptions"] == nil)
        let adopted = try SyncedPart.adopt([.websites: SyncedPart.websites.value(of: config)], in: AspisConfiguration())
        #expect(adopted.websiteExceptions == config.websiteExceptions)
        // A record that an earlier version wrote has none.
        #expect(try SyncedPart.adopt([.websites: .object(["allowlistedDomains": .array([.string("a.test")])])], in: config).allowlistedDomains == ["a.test"])
    }

    @Test("Only parts that do something are offered")
    func partsInUse() {
        var config = AspisConfiguration()
        #expect(config.partsInUse == [.page, .nuisances, .trackers, .ads, .links])
        config.customRulesText = "a.test##.ad"
        config.webExtensionSettings.enableBannerClicks = false
        for category in [ProtectionCategory.cookieBanners, .popups] { config.set(category, isOn: false) }
        #expect(config.partsInUse == [.page, .trackers, .ads, .links, .ownRules])
        config.addOns[.stopAutoplay] = true
        #expect(config.partsInUse == [.page, .trackers, .ads, .links, .autoplay, .ownRules])
        config.addOns[.appleVideoControls] = true
        #expect(config.partsInUse.contains(.videoControls))
        #expect(!config.partsInUse.contains(.copyAndPaste))
        config.addOns[.copyAndPaste] = true
        #expect(config.partsInUse.contains(.copyAndPaste))
    }
}
