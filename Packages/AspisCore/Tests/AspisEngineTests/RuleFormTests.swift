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

    @Test("Each line without effect says why", arguments: [
        ("example.com##a:nonsense(", OwnRulesCheck.Reason.selector),
        ("||ads.example^$nonsense", .option),
        ("example.com##+js(nonsense, a)", .scriptlet("nonsense")),
        ("example.com##+js(set-constant, a, alert(1))", .scriptletArguments("set-constant")),
        ("example.com#%#alert(1)", .kind),
    ])
    func reasons(rule: String, reason: OwnRulesCheck.Reason) {
        #expect(OwnRulesCheck.problems(in: rule).map(\.reason) == [reason])
    }

    @Test("Scriptlets that only trusted lists may use work in own rules")
    func trustedScriptlet() {
        #expect(OwnRulesCheck.problems(in: "example.com##+js(trusted-click-element, .no)\nexample.com#@#+js(nonsense)").isEmpty)
    }

    @Test("The line of a problem is found in the text, unless the text has changed since")
    func place() throws {
        let text = "||ads.example^\r\n  example.com##a:nonsense(\n||b.example^"
        let problem = try #require(OwnRulesCheck.problems(in: text).first)
        #expect(problem.line == 2)
        #expect(OwnRulesCheck.range(of: problem, in: text).map { String(text[$0]) } == "  example.com##a:nonsense(")
        #expect(OwnRulesCheck.range(of: problem, in: "||ads.example^") == nil)
        #expect(OwnRulesCheck.range(of: problem, in: "a\nb") == nil)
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
