// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisEngine
import Testing

@Suite("Rules that skip a tracking page")
struct SkipRuleTests {
    private func rules(_ lines: String..., listID: String = "ublock-privacy") -> [SkipRule] {
        let list = FilterParser().parse(lines.joined(separator: "\n"), listID: listID, slot: .privacy)
        return WebExtensionCompiler().compile(parsedLists: [list]).skipRules ?? []
    }

    @Test("Are taken apart", arguments: [
        ("||t.test/go?$urlskip=?url", nil, ["?url"]),
        ("||t.test/go^$doc,to=a.t.test|b.t.test,urlskip=/x(.+)/ -base64 +https", ["a.t.test", "b.t.test"], ["/x(.+)/", "-base64", "+https"]),
        ("@@||t.test/go^$doc,urlskip", nil, [])
    ] as [(String, [String]?, [String])])
    func parts(line: String, websites: [String]?, steps: [String]) throws {
        let rule = try #require(rules(line).first)
        #expect(rule.address.hasPrefix(#"/^[^:]+://+([^:/?#]+\.)?t\.test/go"#) && rule.address.hasSuffix("/i"))
        #expect(rule.websites == websites)
        #expect(rule.steps == steps)
    }

    @Test("Leave out what the extension cannot do as asked", arguments: [
        "||t.test^$urlskip=", "||t.test^$urlskip=?url +other", "||t.test^$media,urlskip=?url", "||t.test^$urlskip=?url,domain=a.test",
        "||t.test^$urlskip=?url,to=~a.test", "||t.test^$urlskip=?url,method=get", "||t.test^$urlskip=&0"
    ])
    func unsupported(line: String) {
        #expect(rules(line).isEmpty)
    }

    @Test("Count only in lists that Aspis trusts, and $badfilter cancels them")
    func trust() {
        #expect(rules("||t.test^$urlskip=?url", listID: "a-subscription").isEmpty)
        #expect(rules("||t.test^$urlskip=?url", "||t.test^$urlskip=?url,badfilter").isEmpty)
    }
}
