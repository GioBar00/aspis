// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisEngine
import Testing

@Suite("Content policy rules")
struct ContentPolicyRuleTests {
    /// What is forbidden on `a.test`.
    private func forbidden(_ lines: String..., host: String = "a.test") -> [[String]] {
        let list = FilterParser().parse(lines.joined(separator: "\n"), listID: "a-subscription", slot: .ads)
        return WebExtensionCompiler().compile(parsedLists: [list]).scriptletsByDomain[host]?.filter { $0.name == "forbid" }.map(\.args) ?? []
    }

    @Test("Become what they forbid", arguments: [
        ("||a.test^$csp=worker-src 'none';", [["workers"]]),
        ("*$doc,csp=worker-src 'none',domain=a.test", [["workers"]]),
        ("||a.test^$csp=sandbox allow-forms allow-same-origin allow-scripts allow-modals", [["windows"]])
    ])
    func abilities(line: String, expected: [[String]]) {
        #expect(forbidden(line) == expected)
    }

    @Test("Under every country's ending")
    func entity() {
        #expect(forbidden("||name.*^$csp=worker-src 'none'", host: "name.*") == [["workers"]])
    }

    @Test("Leave out what Aspis could do only in part", arguments: [
        "||a.test^$csp=script-src 'self'", "||a.test^$csp=worker-src 'none'; script-src 'self'", "||a.test^$csp=worker-src blob:",
        "||a.test^$csp=sandbox allow-scripts allow-same-origin allow-forms allow-popups", "||a.test^$csp=sandbox",
        "||a.test/page^$csp=worker-src 'none'", "||a.test^$csp=worker-src 'none',method=get", "||a.test^$csp"
    ])
    func unsupported(line: String) {
        #expect(forbidden(line).isEmpty)
    }

    @Test("Exceptions switch them off")
    func exceptions() {
        #expect(forbidden("||a.test^$csp=worker-src 'none'", "@@*$csp,domain=a.test").isEmpty)
        #expect(forbidden("||a.test^$csp=worker-src 'none'", "@@*$csp,domain=b.test") == [["workers"]])
    }
}
