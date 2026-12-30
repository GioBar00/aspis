// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisEngine
import Foundation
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
        (#"/ad\d/$xhr,redirect-rule=nooptext,domain=a.test"#, [["request", #"/ad\d/i"#]]),
        ("*$script,redirect=google-ima.js,domain=a.test", [["script", "*", "google-ima"]]),
        ("*$xhr,redirect=noopvmap-1.0,domain=a.test", [["request", "*", "vmap"]]),
        ("*$media,redirect-rule=noopmp3-0.1s,domain=a.test", [["media", "*"]]),
        ("*$script,3p,redirect-rule=noopjs,domain=a.test", [["script", "*"]]),
        // Which sites belong together is not known in the page, so it waits for another rule to block.
        ("*$media,3p,redirect=noop-1s.mp4,domain=a.test", [["media", "*"]]),
        // The rule blocks as well, and few lists do that for a video.
        ("*$media,redirect=noop-1s.mp4,domain=a.test", [["media", "*", "always"]]),
        // Files of the site itself.
        ("||www.a.test/ads.js$script,1p,redirect=noopjs", [["script", #"/^[^:]+://+([^:/?#]+\.)?www\.a\.test/ads\.js/i"#]])
    ])
    func kinds(line: String, expected: [[String]]) {
        #expect(standIns(line) == expected)
    }

    @Test("An empty page in a frame is a block, but not if another rule has to block first", arguments: [
        ("||ads.example^$subdocument,redirect=noop.html,domain=a.example", 1), ("||ads.example^$frame,redirect=noopframe:100", 1),
        ("||ads.example^$frame,redirect-rule=noopframe", 0), ("||ads.example^$frame,script,redirect=noopframe", 0),
        ("||ads.example^$redirect=noopframe", 0), ("@@||ads.example^$frame,redirect=noopframe", 0)
    ])
    func frames(rule: String, blocks: Int) throws {
        let output = SafariRuleCompiler().compile(parsedLists: [FilterParser().parse(rule, listID: "x", slot: .ads)])
        let rules = try JSONDecoder().decode([SafariContentBlockerRule].self, from: try #require(output.payloads[.ads]).jsonData)
        let frames = rules.filter { $0.trigger.loadContext == ["child-frame"] && $0.action.type == .block }
        #expect(frames.count == blocks)
    }

    @Test("Leave out what the page's side cannot do", arguments: [
        "||ads.test^$script,redirect=noopjs", // for every site
        "||ads.test^$script,redirect=scorecardresearch.com/beacon.js,domain=a.test",
        "||a.test^$script,3p,redirect=noopjs",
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
