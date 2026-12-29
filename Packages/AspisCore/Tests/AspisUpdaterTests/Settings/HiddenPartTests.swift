// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import AspisModel
import Foundation
import Testing

@Suite("What someone hid, in words")
struct HiddenPartTests {
    private let day = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("A selector becomes the words a person would use, or none if it says nothing", arguments: [
        ("div.newsletter-popup", "Newsletter popup"), ("#cookieBanner", "Cookie banner"), (".ad", "Ad"), ("#top_ad_wrapper", "Top ad"),
        ("div.Banner_root__3xYz1", "Banner"), ("div.styles__Header-sc-1abc", "Header"), ("div.md\\:flex.mt-4.promo", "Promo"),
        ("div.newsletter.newsletter-box.open-now", "Newsletter open now"), ("#\\31 23-sidebar", "Sidebar"), (".広告-枠", "広告 枠"),
        (#"div[aria-label="Sign up, today"]"#, "Sign up, today"), (#"div[aria-label="Say \"hi\""]"#, #"Say "hi""#),
        (#"div[data-testid="sticky-video"]"#, "Video"), ("ytd-banner-promo-renderer", "Banner promo"),
        ("#page > div.sidebar:not(.wide)", "Sidebar"), ("div.box:has(> .advert) .teaser", "Teaser"), (".promo, .other", "Promo"),
        ("div.css-1x2y3z", nil), (".sc-hKgILt.hKgILt", nil), ("div._1a2b", nil), (".bdfgh", nil), ("div.container > div", nil),
        ("#sidebar > p:nth-of-type(2)", nil), ("body > div:nth-of-type(2)", nil), ("", nil), ("[", nil), ("div[aria-label=\"", nil), ("\\", nil), ("(((", nil),
    ] as [(String, String?)])
    func names(selector: String, expected: String?) {
        #expect(SelectorName.words(in: selector) == expected)
    }

    @Test("The tag says what kind of thing it is", arguments: [
        ("img.logo", HiddenPartNote.Kind.image), ("div > video", .video), ("iframe:nth-of-type(2)", .frame), ("a.promo", .button), ("p", .text),
        ("video > div", .area), (".img", .area),
    ])
    func kinds(selector: String, kind: HiddenPartNote.Kind) {
        #expect(SelectorName.kind(of: selector) == kind)
    }

    @Test("The text of a page becomes one short line without anything invisible", arguments: [
        ("  Get \n\t our\u{0} app ", "Get our app"), ("safe\u{202E}gnp.exe\u{200B}", "safegnp.exe"), ("\u{2066}\u{FEFF}", ""), ("👩‍💻 Jobs", "👩‍💻 Jobs"),
        (String(repeating: "a", count: 80), String(repeating: "a", count: 80)), (String(repeating: "a", count: 81), String(repeating: "a", count: 79) + "…"),
    ])
    func texts(text: String, expected: String) {
        #expect(HiddenPartNote(kind: .text, text: text).text == expected)
    }

    @Test("A letter with endless accents stays short")
    func accents() {
        let note = HiddenPartNote(kind: .text, text: "a" + String(repeating: "\u{301}", count: 100_000))
        #expect(note.text.unicodeScalars.count <= 320)
    }

    @Test("Each website has its parts, the newest first, in words or by number")
    func websites() {
        var config = AspisConfiguration()
        config.customRulesText = "a.test##.css-1x2y3z\n||ads.test^"
        config.hide("b.test##.x1", as: HiddenPartNote(kind: .area, text: "", date: day))
        config.hide("a.test##img", as: HiddenPartNote(kind: .image, text: "Get our app", date: day))
        #expect(config.hiddenWebsites.map(\.website) == ["a.test", "b.test"])
        let parts = config.hiddenWebsites[0].parts
        #expect(parts.map(\.kind) == [.image, .area])
        #expect(parts[0].title.contains("Get our app") && parts[0].detail.contains(day.formatted(date: .abbreviated, time: .omitted)))
        #expect(parts[1].title.contains("1") && !parts[1].detail.isEmpty && parts[1].note == nil)
    }

    @Test("It is forgotten with its rule, in whatever way that goes")
    func forgetting() throws {
        var config = AspisConfiguration()
        for name in ["a", "b", "c"] { config.hide("\(name).test##.x", as: HiddenPartNote(kind: .area, text: name, date: day)) }
        #expect(config.hiddenPartNotes.count == 3)
        config.showAgain(config.hiddenParts(on: "a.test"))
        #expect(Set(config.hiddenPartNotes.keys) == ["b.test##.x", "c.test##.x"])
        config.customRulesText = "! Mine\n c.test##.x "
        #expect(Set(config.hiddenPartNotes.keys) == ["c.test##.x"])
        try AspisStore.changes(of: AspisBackup(from: AspisConfiguration()))(&config)
        #expect(config.hiddenPartNotes.isEmpty)
    }

    @Test("It is stored, compiles nothing, stays when only the advanced settings are reset, and goes neither into a backup nor to iCloud")
    func storing() async throws {
        let store = makeTempStore()
        var config = AspisConfiguration()
        config.addOwnRules(["a.test##.x"])
        let before = config
        config.hide("a.test##.x", as: HiddenPartNote(kind: .image, text: "Very private", date: day))
        #expect(config.ruleChoicesFingerprint == before.ruleChoicesFingerprint)
        try await store.saveConfiguration(config)
        let stored = await store.loadConfiguration()
        #expect(stored.hiddenPartNotes == config.hiddenPartNotes)
        #expect(stored.resetting(.advanced).hiddenPartNotes == config.hiddenPartNotes && stored.resetting(.everything).hiddenPartNotes.isEmpty)
        #expect(AspisBackup(from: stored, exportedAt: day) == AspisBackup(from: before, exportedAt: day))
        for part in SyncedPart.allCases { #expect(part.value(of: stored) == part.value(of: before)) }

        // Another device changes other rules: the words for this one stay.
        var other = before
        other.addOwnRules(["b.test##.y"])
        #expect(try SyncedPart.adopt([.choices: SyncedPart.choices.value(of: other)], in: stored).hiddenPartNotes == config.hiddenPartNotes)
    }

    @Test("Settings from before are read, and a kind from a newer version too")
    func decoding() throws {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        #expect(try decoder.decode(AspisConfiguration.self, from: Data(#"{"customRulesText":"a.test##.x"}"#.utf8)).hiddenPartNotes.isEmpty)
        let new = #"{"customRulesText":"a.test##.x","hiddenPartNotes":{"a.test##.x":{"kind":"hologram","text":"Hi","date":"2027-01-01T00:00:00Z"}}}"#
        #expect(try decoder.decode(AspisConfiguration.self, from: Data(new.utf8)).hiddenPartNotes["a.test##.x"]?.kind == .area)
    }
}
