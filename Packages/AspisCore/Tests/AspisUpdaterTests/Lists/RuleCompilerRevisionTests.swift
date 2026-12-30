// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
@testable import AspisEngine
import CryptoKit
import Foundation
import Testing

@Suite("Rule compiler revision")
struct RuleCompilerRevisionTests {
    /// Existing installs recompile after an app update only if `RuleCompilerRevision.current` changed.
    /// So whenever this test fails: raise that number by one, then copy the new fingerprint here.
    private static let expected = (revision: 15, fingerprint: "92afb93020827954")

    /// One example per kind of rule. Extend it when the compiler learns a new one.
    private static let sample = """
    ||plain.example^
    ||third.example^$third-party,script
    ||scoped.example^$domain=a.example|~b.a.example
    ||important.example^$important
    @@||allowed.example^
    @@||paused.example^$document
    ||partly.example^
    @@||partly.example^$domain=a.example
    /ad-banner/*$image
    /^https:\\/\\/r[0-9]+\\.example\\//$script
    /^https:\\/\\/[a-z]{3,5}\\.(?:top|xyz)\\/\\?/$script
    *$script,3p,denyallow=cdn.example,domain=site.example
    *$image,to=pictures.example
    $removeparam=everywhere
    ||cancelled.example^
    ||cancelled.example^$badfilter
    ||link.example^$removeparam=ref
    ##.ad-box
    site.example##.sponsored
    site.example#@#.ad-box
    site.example##.card:has-text(Sponsored)
    site.example##+js(set-constant, ads.enabled, false)
    entity.*,~entity.com##+js(set-constant, ads.entity, false)
    ||xhr.example/path$xhr
    ||xhr.example/other$~xhr
    www.youtube.com##+js(trusted-edit-inbound-object, JSON.stringify, 0, [?.a]+={"params":"eAFgAQ"})
    m.youtube.com##+js(json-edit-fetch-response, ..contents.*[?.adSlotRenderer], propsToMatch, /get_watch)
    www.youtube.com##+js(trusted-prevent-dom-bypass, Node.prototype.appendChild, fetch)
    unsupported.example##+js(trusted-json-edit-fetch-response, =call([null\\,"alert"]))
    entity.*##.ad
    consent.site.example##+js(trusted-click-element, .reject)
    consent.site.example##.whole-page
    0.0.0.0 host.example
    site.example##.card:has(> a:contains(Ad)), .other:style(top: 0)
    site.example#$#.adguard { top: 0; }
    /^moving[0-9]+\\.example$/##.ad
    /^moving[0-9]+\\.example$/,site.example>>##+js(set-constant, ads.moving, false)
    ||elsewhere.example^$domain=~entity.*
    ||moving.example^$domain=/^moving[0-9]+\\.example$/
    ||moving.example/page$doc,urlskip=/\\/page\\/(http.+)$/ +https
    ||spaced.example^$script,_____,domain=site.example
    ||frame.example^$frame,redirect=noopframe
    .gif$image,to=pictures.example
    $removeparam=ref,to=shop.example|~a.shop.example
    !#if ext_ublock
    ||for-ublock.example^
    !#endif
    """

    @Test("The compiled output changes only together with the revision")
    func outputMatchesRevision() async throws {
        let store = makeTempStore()
        // The sample as custom rules, plus every bundled starter list.
        let catalog = FilterListCatalog.all.filter { $0.bundledFallbackName != nil }
        var config = AspisConfiguration(enabledListIDs: Set(catalog.map(\.id)))
        config.customRulesText = Self.sample
        config.allowlistedDomains = ["bank.example"]
        try await store.saveConfiguration(config)
        _ = try await SmartListUpdater(store: store, catalog: catalog).compileLocal()

        let state = await store.loadConfiguration().derivedState
        var hashes = ContentBlockerSlot.allCases.map { state.compiledSlotHashes[$0] ?? "missing" }
        hashes.append(state.webExtensionBundleHash ?? "missing")
        hashes.append(state.dnsBlocklistHash ?? "missing")
        let fingerprint = SHA256.hash(data: Data(hashes.joined(separator: "\n").utf8))
            .prefix(8).map { String(format: "%02x", $0) }.joined()

        #expect(fingerprint == Self.expected.fingerprint)
        #expect(RuleCompilerRevision.current == Self.expected.revision)
    }
}
