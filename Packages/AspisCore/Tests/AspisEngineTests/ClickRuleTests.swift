// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisEngine
import Foundation
import Testing

@Suite("Rules that click: taking the arguments apart")
struct ClickRuleTests {
    @Test("Steps", arguments: [
        ("button.no", [ClickRule.Step(path: ["button.no"])]),
        ("500, .a, .b", [.init(wait: 500), .init(path: [".a"]), .init(path: [".b"])]),
        ("#host >>> p>>>button", [.init(path: ["#host", "p", "button"])]),
        (#"button[title="Yes, I agree"], :is(.a, .b)"#, [.init(path: [#"button[title="Yes, I agree"]"#]), .init(path: [":is(.a, .b)"])]),
        ("when-visible:#no", [.init(path: ["#no"], whenVisible: true)]),
        (#"when-visible:xpath://a[contains(., "x")]"#, [.init(xpath: #"//a[contains(., "x")]"#, whenVisible: true)]),
        (#"a[href="javascript:no()"]"#, [.init(path: [#"a[href="javascript:no()"]"#])])
    ])
    func steps(text: String, expected: [ClickRule.Step]) throws {
        #expect(try #require(ClickRule(arguments: [text])).steps == expected)
    }

    @Test("Conditions and the delay")
    func conditions() throws {
        let rule = try #require(ClickRule(arguments: [".a", "!cookie:/^a[^=]+=/, localStorage:promo=/^y/, cookie:b", "750"]))
        #expect(rule.delay == 750)
        #expect(rule.conditions == [
            .init(isNegated: true, place: .cookie, key: "/^a[^=]+=/", value: nil),
            .init(isNegated: false, place: .localStorage, key: "promo", value: "/^y/"),
            .init(isNegated: false, place: .cookie, key: "b", value: nil)
        ])
        #expect(ClickRule(arguments: [".a", "", ""])?.delay == 0)
    }

    @Test("What the extension could not do is refused", arguments: [
        [], [""], ["500"], [".a, , .b"], ["-5, .a"], ["#host >>>"], ["xpath:"], ["button:nonsense(x)"],
        [".a", "1000"], [".a", "cookie:"], [".a", "sessionStorage:x"], [".a", "", "soon"], [".a", "", "-1"]
    ])
    func refused(arguments: [String]) {
        #expect(ClickRule(arguments: arguments) == nil)
    }

    @Test("Rules an earlier version of Aspis compiled can still be read")
    func bundleWithoutClicks() throws {
        let bundle = WebExtensionCompiler().compile(parsedLists: [])
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(bundle)) as? [String: Any])
        #expect(json.removeValue(forKey: "clicksByDomain") != nil)
        let old = try JSONSerialization.data(withJSONObject: json)
        #expect(try JSONDecoder().decode(WebExtensionRuleBundle.self, from: old).clicksByDomain == nil)
    }
}
