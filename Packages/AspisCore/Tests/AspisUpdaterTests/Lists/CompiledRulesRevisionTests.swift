// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import AspisEngine
import CryptoKit
import Foundation
import Testing

@Suite("Revision of the compiled rules")
struct CompiledRulesRevisionTests {
    /// Existing installs compile their rules again after an update only if `CompiledRulesRevision.current` changed. So when this test
    /// fails: a new engine has changed the number already, otherwise raise `ownPart` by one. Then copy both values here.
    private static let expected = (revision: 2100, fingerprint: "b04ef1ef149346fa")

    /// The engine has tests of its own for every kind of rule. This is one for each file that Aspis writes.
    private static let sample = """
    ||plain.example^
    ##.ad-box
    site.example##.card:has-text(Sponsored)
    site.example##+js(set-constant, ads.enabled, false)
    ||link.example^$removeparam=ref
    0.0.0.0 host.example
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
        #expect(CompiledRulesRevision.current == Self.expected.revision)
    }
}
