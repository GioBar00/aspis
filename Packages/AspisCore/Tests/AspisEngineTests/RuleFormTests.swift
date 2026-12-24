// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import Foundation
import Testing

@Suite("The form for one rule, and rules people can read")
struct RuleFormTests {
    private func rule(_ kind: RuleForm.Kind, _ address: String = "", on website: String = "", hiding selector: String = "") -> String? {
        var form = RuleForm()
        (form.kind, form.address, form.website, form.selector) = (kind, address, website, selector)
        return form.rule
    }

    @Test("What is filled in becomes a rule")
    func rules() {
        #expect(rule(.block, "ads.example.com") == "||ads.example.com^")
        #expect(rule(.block, " https://Ads.Example.com/ ") == "||ads.example.com^")
        #expect(rule(.block, "https://example.com/ads/banner.js?id=1") == "||example.com/ads/banner.js")
        #expect(rule(.block, "ads.example.com", on: "https://www.news.example/today") == "||ads.example.com^$domain=news.example")
        #expect(rule(.allow, "cdn.example.com") == "@@||cdn.example.com^")
        #expect(rule(.hide, on: "example.com", hiding: ".promo > a") == "example.com##.promo > a")
    }

    @Test("What makes no rule is refused")
    func refused() {
        #expect(rule(.block) == nil)
        #expect(rule(.block, "ads") == nil)
        #expect(rule(.block, "example.com/a$script") == nil)
        #expect(rule(.block, "ads.example.com", on: "not a website") == nil)
        #expect(rule(.hide, hiding: ".promo") == nil, "It would hide on every website")
        #expect(rule(.hide, on: "example.com", hiding: ".promo:has-text(") == nil)
        #expect(rule(.hide, on: "example.com", hiding: "a{color:red}") == nil)
    }

    @Test("Lines without effect are found, with their number")
    func problems() {
        let text = "! mine\n||ads.example^\n\nexample.com##a:nonsense(\nexample.com##.promo"
        #expect(OwnRulesCheck.problems(in: text).map(\.line) == [4])
        #expect(OwnRulesCheck.problems(in: text, limit: 3).isEmpty)
    }

    @Test("Safari's version is whole, one text for each rule, and its pieces are the text again")
    func json() throws {
        let rules = (1...60).map { "||ads\($0).example^" }.joined(separator: "\n") + "\nexample.com##a[href=\"x\\\"y: 1\"]"
        let compiled = SafariRuleCompiler().compile(parsedLists: [FilterParser().parse(rules, listID: "test", slot: .custom)])
        let payload = try #require(compiled.payloads[.custom])
        let texts = SafariRuleText.rules(in: payload.jsonData)
        #expect(texts.count == payload.ruleCount && texts.count > 1)
        for text in texts { #expect(SafariRuleText.pieces(of: text).map(\.text).joined() == text) }
        let pieces = SafariRuleText.pieces(of: "{\n  \"type\" : \"block\",\n  \"n\" : 3\n}")
        #expect(pieces.filter { $0.kind == .key }.map(\.text) == ["\"type\"", "\"n\""])
        #expect(pieces.filter { $0.kind == .value }.map(\.text) == ["\"block\"", "3"])
        #expect(SafariRuleText.rules(in: Data()).isEmpty)
    }

    @Test("Names of servers may have a wildcard, but not one that means half the internet", arguments: [
        ("*.example.com", "example.com"), ("ads*.Example.com", "ads*.example.com"), ("https://a.**.example.com/x", "a.*.example.com"),
        ("*.*.example.com", "example.com"), ("*", nil), ("*.com", nil), ("ads.*", nil), ("ads.example.*", nil), ("a b*.example.com", nil),
        ("*example.com", nil),
    ] as [(String, String?)])
    func serverNames(text: String, name: String?) {
        #expect(DomainNormalizer.serverName(from: text) == name)
    }
}
