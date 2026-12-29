// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import AspisModel
import Foundation
import Testing

@Suite("Selectors that CSS alone cannot express")
struct ProceduralSelectorTests {
    /// `base|op(arg)|has[…]`, one for each selector.
    private func written(_ chains: [CompiledProceduralChain]?) -> String? {
        chains.map { chains in
            chains.map { chain in
                ([chain.baseSelector] + chain.steps.map { step in
                    step.inner.map { "\(step.op)[\(written($0) ?? "")]" } ?? "\(step.op)(\(step.arg))"
                }).joined(separator: "|")
            }.joined(separator: " or ")
        }
    }

    @Test("Taken apart", arguments: [
        ("li:contains(Ad)", "li|has-text(Ad)"),
        ("li:-abp-contains('Ad')", "li|has-text(Ad)"),
        (#"li:contains(Ad \(new\))"#, "li|has-text(Ad (new))"),
        ("li:has-text(It's new, really)", "li|has-text(It's new, really)"),
        ("li:has-text(/[(]ad, new/i):upward(2)", "li|has-text(/[(]ad, new/i)|upward(2)"),
        ("li:nth-ancestor(2)", "li|upward(2)"),
        // Inside others
        ("li:has(> a:contains(/Ad/))", "li|has[> a|has-text(/Ad/)]"),
        ("li:has(a:has(b:has-text(x)), .c)", "li|has[a|has[b|has-text(x)] or .c]"),
        ("li:not(:has-text(Keep))", "li|not[|has-text(Keep)]"),
        ("li:if-not(img)", "li:not(img)"),
        ("li:-abp-has(img)", "li:has(img)"),
        // WebKit has no `:has()` inside `:has()`.
        ("li:not(:has(a:has(b)))", "li|not[|has[a:has(b)]]"),
        ("li:has(a):has-text(x)", "li:has(a)|has-text(x)"),
        // What follows
        ("li:has-text(x) > .b", "li|has-text(x)|select(> .b)"),
        ("li:has-text(x) .b", "li|has-text(x)|select(.b)"),
        ("li:has-text(x) + .b", "li|has-text(x)|select(+ .b)"),
        ("li:has-text(x).b", "li|has-text(x)|narrow(.b)"),
        ("li:has-text(x):has(img)", "li|has-text(x)|narrow(:has(img))"),
        ("div > :has-text(x)", "div > *|has-text(x)"),
        ("div:has-text(a) :has-text(b)", "div|has-text(a)|select(*)|has-text(b)"),
        // About the page
        (":matches-path(/news) .ad", ".ad|matches-path(/news)"),
        (":not(:matches-path(/^\\/$/)) .ad", ".ad|not[|matches-path(/^\\/$/)]"),
        // Lists
        (".a, .b:style(top: 0)", ".a, .b|style(top: 0)"),
        (".a, .b:has-text(x)", ".a, .b|has-text(x)"),
        (".a:has-text(x), .b:upward(1):remove()", ".a|has-text(x)|remove() or .b|upward(1)|remove()"),
        // Others
        (".a:matches-css-before(content: /Ad/)", ".a|matches-css(before, content: /Ad/)"),
        (".a:matches-css(after, content: Ad)", ".a|matches-css(after, content: Ad)"),
        (".a:matches-media((min-width: 9px)):style(top: 0)", ".a|matches-media((min-width: 9px))|style(top: 0)"),
        (".a:others()", ".a|others()"),
        (":xpath('//a[contains(., \"x\")]/..')", "|xpath(//a[contains(., \"x\")]/..)")
    ])
    func takenApart(selector: String, expected: String) {
        #expect(written(ProceduralSelectorParser.chains(of: selector)) == expected)
    }

    @Test("Refused, because it would do something else than it says", arguments: [
        ":matches-path(/news)", ":has-text(x)", "li:has-text()", "li:has-text(x", "li:upward(0)", "li:upward(..)", "li:remove() > a",
        "li:remove():remove()", "li:has(a:remove())", "li:is(a:has-text(x))", ".a:-abp-properties(top: 0)", ".a,,.b:has-text(x)",
        ".a:style(background: url(https://ads.example/))", #".a:style(background: \75rl(x))"#, ".a:style()", "li:matches-css(top)"
    ])
    func refused(selector: String) {
        #expect(written(ProceduralSelectorParser.chains(of: selector)) == nil)
    }

    @Test("Rules that Safari itself can follow go to Safari, however a list writes them", arguments: [
        ("a.com#?#.ad:has(img)", ".ad:has(img)"),
        ("a.com##.ad:style(display: none !important;)", ".ad"),
        ("a.com#$#.ad { display: none !important; }", ".ad")
    ])
    func native(rule: String, selector: String) {
        let list = FilterParser().parse(rule, listID: "x", slot: .ads)
        #expect(list.cosmeticRules.map(\.selector) == [selector])
        #expect(list.proceduralRules.isEmpty)
    }

    @Test("AdGuard's styles", arguments: [
        ("a.com#$#body { overflow: auto !important; }", "body|style(overflow: auto !important;)"),
        ("a.com#$?#li:contains(Ad) { remove: true; }", "li|has-text(Ad)|remove()")
    ])
    func styles(rule: String, expected: String) {
        let list = FilterParser().parse(rule, listID: "x", slot: .ads)
        #expect(list.proceduralRules.map { written(ProceduralSelectorParser.chains(of: $0.selector)) } == [expected])
        // Exceptions as well
        let exception = FilterParser().parse(rule.replacing("#$", with: "#@$"), listID: "x", slot: .ads)
        #expect(exception.proceduralRules.map(\.isException) == [true])
        #expect(FilterParser().parse("a.com#$#log hello", listID: "x", slot: .ads).skippedRules.count == 1)
    }

    @Test("A rule for many websites is not stored with all their names for each")
    func storedWithoutWebsites() throws {
        let list = FilterParser().parse("a.com,b.com##body:style(overflow: auto)", listID: "x", slot: .ads)
        let rules = WebExtensionCompiler().compile(parsedLists: [list], enableBaselineTrackingCleanup: false).proceduralByDomain
        #expect(try #require(rules["b.com"]).map(\.raw) == ["##body:style(overflow: auto)"])
    }
}
