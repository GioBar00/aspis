// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import Testing

@Suite("Redirect rules")
struct RedirectRuleTests {
    /// The stand-ins on `a.test`, without their name.
    private func standIns(_ lines: String...) -> [[String]] {
        let list = FilterParser().parse(lines.joined(separator: "\n"), listID: "a-subscription", slot: .ads)
        return WebExtensionCompiler().compile(parsedLists: [list]).scriptletsByDomain["a.test"]?.filter { $0.name == "stand-in" }.map(\.args) ?? []
    }

    @Test("Become a stand-in for each kind of file", arguments: [
        ("*$script,redirect-rule=noopjs,domain=a.test", [["script", "*"]]),
        ("||ads.test^$script,xhr,redirect=noopjs:5,domain=a.test", [["script", #"/^[^:]+://+([^:/?#]+\.)?ads\.test[:/?#]/i"#], ["request", #"/^[^:]+://+([^:/?#]+\.)?ads\.test[:/?#]/i"#]]),
        ("||ads.test^$3p,redirect=1x1.gif,domain=a.test", [["image", #"/^[^:]+://+([^:/?#]+\.)?ads\.test[:/?#]/i"#]]),
        (#"/ad\d/$xhr,redirect-rule=nooptext,domain=a.test"#, [["request", #"/ad\d/i"#]])
    ])
    func kinds(line: String, expected: [[String]]) {
        #expect(standIns(line) == expected)
    }

    @Test("Leave out what the page's side cannot do", arguments: [
        "||ads.test^$script,redirect=noopjs", // for every site
        "*$script,3p,redirect-rule=noopjs,domain=a.test", // whose sites belong together is not known there
        "||ads.test^$script,redirect=google-ima.js,domain=a.test",
        "||ads.test^$script,redirect=none,domain=a.test",
        "||ads.test^$frame,redirect=noopjs,domain=a.test",
        "||ads.test^$script,redirect=noopjs,method=post,domain=a.test"
    ])
    func unsupported(line: String) {
        #expect(standIns(line).isEmpty)
    }

    @Test("Exceptions and $badfilter switch them off", arguments: [
        "@@||ads.test^$script,redirect-rule,domain=a.test", "@@*$redirect-rule=noopjs,domain=a.test", "a.test#@#+js()",
        "@@||a.test^$document", "||ads.test^$script,redirect=noopjs,domain=a.test,badfilter"
    ])
    func exceptions(line: String) {
        #expect(standIns("||ads.test^$script,redirect=noopjs,domain=a.test", line).isEmpty)
    }
}
