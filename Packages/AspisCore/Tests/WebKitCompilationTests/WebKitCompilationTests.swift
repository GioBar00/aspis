// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import AspisEngine
import AspisWebKitTesting
import Foundation
import Testing
#if canImport(WebKit)
import WebKit
#endif

@Suite("WebKit Real Bytecode Compilation Verification")
struct WebKitCompilationTests {

    #if canImport(WebKit) && os(macOS)
    @Test("All 5 bundled starter slots compile cleanly in real WebKit WKContentRuleListStore")
    @MainActor
    func bundledStarterSlotsCompileInWebKit() async throws {
        let parser = FilterParser(environment: .safari(isMobile: false))
        var parsed: [ParsedFilterList] = []
        for list in FilterListCatalog.all {
            if let text = list.bundledFallbackName.flatMap(BundledStarterLists.load) {
                parsed.append(parser.parse(text, listID: list.id, slot: list.slot))
            }
        }

        let output = SafariRuleCompiler().compile(
            parsedLists: parsed,
            paused: WebsiteExemptions(paused: ["example.org"]).bySlot
        )

        for slot in ContentBlockerSlot.allCases {
            let payload = try #require(output.payloads[slot])
            try await RuleListCompiler.compile(payload.jsonData)
        }
    }

    @Test("WebKitRuleListBisector isolates poison regex and bad chunked CSS selector while keeping valid rules")
    @MainActor
    func bisectorIsolatesOnlyPoisonRulesAndSelectors() async throws {
        let validBlock = SafariContentBlockerRule(
            trigger: .init(urlFilter: "^https?://ads\\.example\\.com/"),
            action: .init(type: .block)
        )
        let poisonRegex = SafariContentBlockerRule(
            trigger: .init(urlFilter: "foo(?=bar)"), // Lookahead rejected by WebKit
            action: .init(type: .block)
        )
        let mixedChunkedCosmetic = SafariContentBlockerRule(
            trigger: .init(urlFilter: ".*"),
            action: .init(type: .cssDisplayNone, selector: ".good-1, div..bad-selector, .good-2, #good-3")
        )
        let validAllow = SafariContentBlockerRule(
            trigger: .init(urlFilter: ".*", ifDomain: ["*safe.example.org"]),
            action: .init(type: .ignorePreviousRules)
        )

        let result = await WebKitRuleListBisector.sanitize([
            validBlock,
            poisonRegex,
            mixedChunkedCosmetic,
            validAllow
        ])

        #expect(result.wasModified)
        #expect(result.droppedRules.count == 2) // poisonRegex + `div..bad-selector`
        #expect(result.validRules.contains(validBlock))
        #expect(result.validRules.contains(validAllow))
        #expect(!result.validRules.contains(poisonRegex))

        let keptCosmetic = try #require(result.validRules.first { $0.action.type == .cssDisplayNone })
        #expect(keptCosmetic.action.selector == ".good-1, .good-2, #good-3")

        // Verify the sanitized payload compiles cleanly in real WebKit
        let payload = CompiledSlotPayload(slot: .ads, rules: result.validRules)
        try await RuleListCompiler.compile(payload.jsonData)
    }

    #endif
}
