// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisEngine
import Foundation
import Testing

@Suite("Lists that are broken or mean harm")
struct HostileListTests {
    /// The thread of a task has a small stack, as in the app. Before there was a limit, each of these ended it.
    @Test("A line nested without end is left out, and the rules around it stay", arguments: [
        (":not(", ")"), (":has(", ")"), (":is(", ")"), (":nth-child(1 of ", ")"), (":-abp-has(", ")"), ("(", ")"), ("[a=\"", "")
    ], [200, 800, 20_000])
    func nestedSelectors(brackets: (open: String, close: String), depth: Int) async {
        let nested = ["a", "a:has-text(x)"].map { "##div" + String(repeating: brackets.open, count: depth) + $0 + String(repeating: brackets.close, count: depth) }
        let bundle = await Task.detached {
            let list = FilterParser().parse((["##.before"] + nested + ["##.after"]).joined(separator: "\n"), listID: "test", slot: .ads)
            _ = SafariRuleCompiler().compile(parsedLists: [list])
            return (list.cosmeticRules.map(\.selector), WebExtensionCompiler().compile(parsedLists: [list]).globalProcedural.count)
        }.value
        #expect(bundle == ([".before", ".after"], 0))
    }

    @Test("What real lists nest is far below the limit")
    func usualNesting() {
        let nested = { (count: Int) in "div" + String(repeating: ":not(", count: count) + ".a" + String(repeating: ")", count: count) }
        #expect(CSSSelectorValidator.isValidWebKitSelector(nested(SelectorNesting.limit)))
        #expect(!CSSSelectorValidator.isValidWebKitSelector(nested(SelectorNesting.limit + 1)))
        // Side by side is not nested.
        #expect(CSSSelectorValidator.isValidWebKitSelector("div" + String(repeating: ":not(.a)", count: 100)))
    }

    @Test("A condition nested without end is not met", arguments: ["!", "("])
    func nestedConditions(sign: String) async {
        let text = "!#if " + String(repeating: sign, count: 100_000) + "ext_ublock\n||a.example^\n!#endif\n||b.example^"
        let lines = await Task.detached { FilterPreprocessor(environment: .safari(isMobile: true)).process(text).lines }.value
        #expect(lines == ["||b.example^"])
    }
}

@Suite("Where the options of a rule begin")
struct OptionStartTests {
    private func rule(_ line: String) throws -> NetworkRule {
        try #require(FilterParser().parse(line, listID: "test", slot: .ads).networkRules.first)
    }

    @Test("A $ in the value of an option does not begin the options", arguments: [
        (#"||a.example/img/$domain=/^shop[a-z0-9-]+\.click$/"#, "||a.example/img/"),
        (#"||a.example/v1/$urlskip=/\/v1\/\w+\/(http.+)$/ -uricomponent +https"#, "||a.example/v1/"),
        (#"||a.example/$doc,urlskip=/([^/]+$)/ -base64"#, "||a.example/"),
        (#"||a.example^$xhr,removeparam=/^((?!SMIL|formats).)*$/"#, "||a.example^"),
        (#"||a.example/navi/$doc,uritransform=/navi(\/\d+)/new\/view\$1/"#, "||a.example/navi/"),
        (#"/^https:\/\/[^/]+\/x\.js$/$script,header=etag:/^W\/"[0-9a-f]{32}"$/"#, #"/^https:\/\/[^/]+\/x\.js$/"#),
        // A `$` in the address
        ("||a.example/$cart/ad.js$script", "||a.example/$cart/ad.js"),
        ("||a.example/ad$", "||a.example/ad$"),
        // An option that is new to Aspis
        ("||a.example/$new-option", "||a.example/")
    ])
    func start(line: String, pattern: String) throws {
        #expect(try rule(line).pattern == pattern)
    }

    @Test("Such a rule holds on the websites it names, and one with an unknown option is left out")
    func meaning() throws {
        let named = try rule(#"||a.example/img/$domain=/^shop[a-z0-9-]+\.click$/"#)
        #expect(named.domains.patterns.map(\.source) == [#"^shop[a-z0-9-]+\.click$"#] && named.advancedModifiers.isEmpty)
        #expect(try rule("||a.example/$new-option").advancedModifiers == ["new-option"])
    }

    @Test("The option of underscores means nothing")
    func underscores() throws {
        let spaced = try rule("||a.example^$script,_____,domain=b.example"), plain = try rule("||a.example^$script,domain=b.example")
        #expect(spaced.badFilterMatchKey == plain.badFilterMatchKey)
    }
}
