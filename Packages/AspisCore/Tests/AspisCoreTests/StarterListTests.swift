// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import AspisEngine
import Testing

@Suite("The lists that ship with Aspis")
struct StarterListTests {
    @Test("Bundled offline starter lists load and compile across all 5 slots")
    func bundledStarterLists() {
        var parsed: [ParsedFilterList] = []
        let parser = FilterParser()
        for list in FilterListCatalog.all {
            if let text = list.bundledFallbackName.flatMap(BundledStarterLists.load) {
                parsed.append(parser.parse(text, listID: list.id, slot: list.slot))
            }
        }
        #expect(parsed.count == ContentBlockerSlot.allCases.count)

        let output = SafariRuleCompiler().compile(parsedLists: parsed)
        #expect(output.report.totalNativeRules > 50)
        #expect(output.report.dnsDomainsExtracted > 40)
    }
}
