// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
import AspisCore
import Foundation
import Testing
import WebKit

@Suite("Redirects of one's own: in Aspis: Extra")
@MainActor
struct RedirectScriptTests {
    @Test("Names another address for pages that begin like this", arguments: [
        ("a.example", "b.example", "https://www.a.example/x?y=1#z", "https://b.example/x?y=1#z"),
        ("a.example", "b.example", "https://sub.a.example/x", nil), ("a.example", "b.example", "https://nota.example/x", nil),
        ("a.example", "b.example/a/", "https://a.example/x", "https://b.example/a/x"),
        ("*.m.a.example", "*.a.example", "https://en.m.a.example/wiki/$&", "https://en.a.example/wiki/$&"),
        ("*.m.a.example", "*.a.example", "https://m.a.example/", nil), ("*.a.example", "b.example", "https://en.a.example/x", "https://b.example/x"),
        ("a.example/short/", "a.example/watch?v=", "https://a.example/short/42?from=x", "https://a.example/watch?v=42&from=x"),
        ("a.example/short/", "a.example/watch?v=", "https://a.example/watch?v=42", nil),
        ("a.example/search", "b.example", "https://a.example/search?q=cats", "https://b.example/?q=cats"),
        // One is the beginning of the other.
        ("a.example", "a.example/new", "https://a.example/old", "https://a.example/new/old"), ("a.example", "a.example/new", "https://a.example/new/old", nil),
        ("a.example", "a.example.org", "https://a.example/x", "https://a.example.org/x"),
    ] as [(String, String, String, String?)])
    func destination(from: String, to: String, address: String, expected: String?) async throws {
        #expect(OwnRedirect(from: from, to: to)?.to == to)
        let found = try await WorkerFiles.run(["background/detours.js", "background/redirects.js", "background/other-pages.js"], """
        memCache = { allowlist: ["paused.example"], settings: { redirects: [{ from: "paused.example", to: "b.example" }, { from, to }] } };
        if (await otherAddress("https://paused.example/")) throw new Error("paused");
        return otherAddress(address);
        """, ["from": from, "to": to, "address": address])
        #expect(found == expected)
    }
}

extension InTheBrowser {
    @Suite("Redirects of one's own")
    @MainActor
    struct Redirects {
        @Test("The other page opens, only while the redirect is on")
        func opens() async throws {
            guard #available(macOS 15.4, *) else { return }
            let browser = try await ExtensionBrowser(snapshotRules: "", liveRules: "", pages: [:]) {
                $0.add(OwnRedirect(from: "old.test", to: "new.test")!)
                $0.add(OwnRedirect(from: "off.test", to: "new.test", isOn: false)!)
            }
            try await browser.load("http://old.test/page?a=1", leadsTo: "http://new.test/page?a=1")
            #expect(try await browser.load("http://off.test/page").url?.host() == "off.test")
            browser.close()
        }
    }
}
#endif
