// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisModel
import Foundation
import Testing
@testable import AspisCore

@Suite("Redirects of one's own")
struct RedirectTests {
    @Test("Addresses as people type them", arguments: [
        ("https://www.Example.com/", "example.org", "example.com", "example.org"),
        (" example.com/Old/ ", "http://example.com/new?a=", "example.com/Old/", "example.com/new?a="),
        ("*.m.example.org", "*.example.org", "*.m.example.org", "*.example.org"),
        ("*.example.org", "example.com", "*.example.org", "example.com"),
        ("bücher.example", "example.com", "xn--bcher-kva.example", "example.com"),
    ])
    func typed(from: String, to: String, cleanFrom: String, cleanTo: String) throws {
        let redirect = try #require(OwnRedirect(from: from, to: to))
        #expect(redirect.from == cleanFrom && redirect.to == cleanTo)
    }

    @Test("What is no address, or leads nowhere else, is refused", arguments: [
        ("example.com", "https://www.example.com"), ("example", "example.org"), ("", "example.org"), ("example.com", "*.example.org"),
        ("exa*ple.com", "example.org"), ("example.com", "javascript:alert(1)"), ("example.com", "user@example.org"), ("example.com", "example.org/a b"),
        ("example.com:8080", "example.org"), ("*", "example.org"),
    ])
    func refused(from: String, to: String) { #expect(OwnRedirect(from: from, to: to) == nil) }

    @Test("A new one replaces the one from the same address, and a backup or iCloud brings only good ones")
    func kept() throws {
        var config = AspisConfiguration()
        config.add(try #require(OwnRedirect(from: "b.example", to: "c.example")))
        config.add(try #require(OwnRedirect(from: "a.example", to: "c.example", isOn: false)))
        config.add(try #require(OwnRedirect(from: "b.example", to: "d.example")))
        #expect(config.redirects.map(\.to) == ["c.example", "d.example"])
        #expect(try JSONDecoder().decode(AspisConfiguration.self, from: JSONEncoder().encode(config)).redirects == config.redirects)

        var restored = AspisConfiguration()
        try AspisStore.changes(of: AspisBackup(from: config))(&restored)
        #expect(restored.redirects == config.redirects)
        #expect(SyncedPart.choices.value(of: config)["redirects"] == nil)
        #expect(try SyncedPart.adopt([.websites: SyncedPart.websites.value(of: config)], in: AspisConfiguration()).redirects == config.redirects)

        config.redirects = try JSONDecoder().decode([OwnRedirect].self, from: Data(#"[{"from":"a.example","to":"javascript:x","isOn":true}]"#.utf8))
        try AspisStore.changes(of: AspisBackup(from: config))(&restored)
        #expect(restored.redirects.isEmpty)
        #expect(config.resetting(.advanced).redirects.isEmpty)
    }

    @Test("A build without them sends none to Aspis: Extra")
    func buildWithout() async throws {
        let store = makeTempStore()
        try await store.mutateConfiguration { $0.add(OwnRedirect(from: "a.example", to: "b.example")!) }
        for (features, count) in [(Set(BuildFeature.allCases), 1), ([], 0)] as [(Set<BuildFeature>, Int)] {
            let handler = WebExtensionNativeMessageHandler(store: store, features: features, updatesLists: false)
            let settings = await handler.handleMessageResponse(["action": "getBundle"]).dictionary["settings"] as? [String: Any]
            #expect((settings?["redirects"] as? [Any])?.count == count)
        }
    }
}
