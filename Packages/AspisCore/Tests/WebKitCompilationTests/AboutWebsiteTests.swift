// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
import Testing
#if os(macOS)

@MainActor
@Suite("Aspis: Extra: what it knows about a website without asking the app")
struct AboutWebsiteTests {
    private func about(_ host: String, _ stored: String) async throws -> String? {
        try await WorkerFiles.run(["background/website.js"], """
        const now = Date.now(), soon = now + 60_000, later = now + 120_000;
        chrome.storage.local = { get: async () => (\(stored)) };
        const { isAllowlisted, pauseEnd, hiddenParts, partsOff, meta } = await aboutWebsite("\(host)");
        const end = { [soon]: "soon", [later]: "later" }[pauseEnd] ?? pauseEnd;
        return [isAllowlisted, end, hiddenParts.map(({ rule }) => rule).join("+"), partsOff.join("+"), Boolean(meta)].join();
        """)
    }

    @Test("A pause also counts for what lies below a website. It has an end only if all have one, the last. One that is over counts no more", arguments: [
        ("['shop.test']", "{}", "true,"),
        ("['shop.test']", "{ 'shop.test': soon }", "true,soon"),
        ("['shop.test', 'www.shop.test']", "{ 'shop.test': soon, 'www.shop.test': later }", "true,later"),
        ("['shop.test', 'www.shop.test']", "{ 'shop.test': soon }", "true,"),
        ("['shop.test']", "{ 'shop.test': now - 1 }", "false,"),
        ("['a.shop.test', 'hop.test']", "{}", "false,"),
    ])
    func pauses(websites: String, ends: String, expected: String) async throws {
        #expect(try await about("www.shop.test", "{ aspisAllowlist: \(websites), aspisWebsites: { pauseEnds: \(ends) } }") == expected + ",,,false")
    }

    @Test("Hidden parts and parts that are off are those of this website and what it belongs to")
    func parts() async throws {
        let stored = """
        { aspisMeta: {}, aspisPartsOff: { trackers: ["shop.test"], ads: ["www.shop.test"], page: ["other.test"], links: [] },
          aspisWebsites: { hiddenParts: [{ website: "shop.test", rule: "a" }, { website: "other.test", rule: "b" }, { website: "www.shop.test", rule: "c" }] } }
        """
        #expect(try await about("www.shop.test", stored) == "false,,a+c,ads+trackers,true")
        #expect(try await about("", stored) == "false,,,,true")
    }
}
#endif
