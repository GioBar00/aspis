// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
@testable import AspisEngine
import Foundation
import Testing

@Suite("Links without tracking codes")
struct LinkCleanerTests {
    private static let rules = """
    ||video.test^$removeparam=si
    ||shop.test/item/$removeparam=ref
    $removeparam=share,domain=social.test
    @@||bank.test^$removeparam
    $removeparam=/^x_/
    """

    private static func cleaner(paused: [String] = [], stripsInSafari: Bool = true) -> LinkCleaner {
        LinkCleaner(bundle: WebExtensionCompiler().compile(
            parsedLists: [FilterParser().parse(rules, listID: "links", slot: .privacy)], allowlistedDomains: paused,
            enableBaselineTrackingCleanup: stripsInSafari
        ), paused: paused)
    }

    @Test("Only the codes go, and the rest of the link stays letter for letter", arguments: [
        ("https://news.test/a?utm_source=mail&id=5&fbclid=x#part", "https://news.test/a?id=5#part"),
        ("https://news.test/a?utm_source=mail", "https://news.test/a"),
        ("https://news.test/a?q=caf%C3%A9+1%2B1&empty=&flag&utm_id=1", "https://news.test/a?q=caf%C3%A9+1%2B1&empty=&flag"),
        // Where a list says so, and nowhere else.
        ("https://www.video.test/watch?v=1&si=abc", "https://www.video.test/watch?v=1"), ("https://other.test/?si=abc", nil),
        ("https://shop.test/item/7?ref=home&size=2", "https://shop.test/item/7?size=2"), ("https://shop.test/list?ref=home", nil),
        ("https://social.test/p/1?share=me", "https://social.test/p/1"), ("https://other.test/p/1?share=me", nil),
        // Codes from sharing, but not what chooses the page: the time in a video, a search, a size.
        ("https://youtu.be/abc?si=x&t=42", "https://youtu.be/abc?t=42"), ("https://x.com/a/status/1?s=20&t=y", "https://x.com/a/status/1"),
        ("https://www.amazon.co.uk/dp/B0?ref_=s&th=1&psc=1", "https://www.amazon.co.uk/dp/B0?th=1&psc=1"),
        ("https://www.google.com/search?q=cats&ved=1&udm=2", "https://www.google.com/search?q=cats&udm=2"),
        ("https://www.facebook.com/a?__cft__%5B0%5D=x&v=1", "https://www.facebook.com/a?v=1"), ("https://notyoutube.com/?si=x", nil),
        // Nothing to remove, or no website.
        ("https://news.test/a?id=5", nil), ("https://news.test/?", nil), ("mailto:a@b.test?utm_source=x", nil),
    ] as [(String, String?)])
    func cleaning(link: String, expected: String?) throws {
        for cleaner in [Self.cleaner(), Self.cleaner(stripsInSafari: false), Self.cleaner(paused: ["news.test", "video.test"])] {
            #expect(cleaner.clean(try #require(URL(string: link))).absoluteString == expected ?? link)
        }
    }

    @Test("A website that a list leaves alone keeps its codes")
    func exceptions() throws {
        let link = try #require(URL(string: "https://bank.test/?gclid=1"))
        #expect(Self.cleaner().clean(link) == link)
    }

    @Test("Without rules on the device, the best known codes still go")
    func withoutRules() async throws {
        let cleaner = await LinkCleaner(store: makeTempStore())
        #expect(cleaner.clean(try #require(URL(string: "https://a.test/?gclid=1&b=2"))).absoluteString == "https://a.test/?b=2")
    }

    @Test("Aspis: Extra gets the link for its button")
    func forTheButton() async {
        let handler = WebExtensionNativeMessageHandler(store: makeTempStore(), buildFlavor: .personal)
        let answer = await handler.handleMessageResponse(["action": "cleanLink", "link": "https://a.test/?gclid=1&b=2"]).dictionary
        #expect(answer["link"] as? String == "https://a.test/?b=2")
    }
}
