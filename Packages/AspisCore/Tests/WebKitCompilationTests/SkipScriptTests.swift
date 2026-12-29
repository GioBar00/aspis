// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
@testable import AspisCore
import Foundation
import JavaScriptCore
import Testing
import WebKit

/// The extension's side of `$urlskip`: `background/skips.js` in the worker and `link-skips.js` in pages.
@Suite("Skipping tracking pages")
@MainActor
struct SkipScriptTests {
    private static func source(_ name: String) throws -> String {
        try String(contentsOf: WebExtensionServiceWorkerTests.resourcesURL.appending(path: name), encoding: .utf8)
    }

    @Test("The address inside is found step by step, or not at all", arguments: [
        ("https://t.test/go?url=https%3A%2F%2Fgoal.test%2F%3Fa%3D1", ["?url"], "https://goal.test/?a=1"),
        ("https://t.test/go?url=https%3A%2F%2Fu.test%2F%3Fto%3Dhttps%253A%252F%252Fgoal.test%252F", ["?url", "?to"], "https://goal.test/"),
        ("https://t.test/go?https%3A%2F%2Fgoal.test%2F", ["&1"], "https://goal.test/"),
        ("https://t.test/go#https://goal.test/", ["#"], "https://goal.test/"),
        ("https://t.test/go?url=goal.test/a", ["?url", "+https"], "https://goal.test/a"),
        ("https://t.test/go?url=http://goal.test/a", ["?url", "+https"], "https://goal.test/a"),
        ("https://t.test/go?u=aHR0cHM6Ly9nb2FsLnRlc3Qvw6k=", ["?u", "-base64"], "https://goal.test/%C3%A9"),
        ("https://t.test/to/aHR0cHM6Ly9nb2FsLnRlc3QvP2E9Pj4_", ["/\\/to\\/([^?]+)/", "-safebase64"], "https://goal.test/?a=%3E%3E?"),
        ("https://t.test/CL0/https:%2F%2Fgoal.test%2Fa/1/x", ["/\\/CL0\\/(http.*?)\\/\\d\\//", "-uricomponent", "-blocked"], "https://goal.test/a"),
        // Not another website's address.
        ("https://t.test/go?url=javascript:alert(1)", ["?url"], nil), ("https://t.test/go?url=file:///etc/hosts", ["?url"], nil),
        ("https://t.test/go?url=goal", ["?url", "+https"], nil), ("https://t.test/go?url=%2Fhome", ["?url"], nil),
        ("https://t.test/go", ["?url"], nil), ("https://t.test/go?url=x", ["?url", "-base64"], nil), ("https://t.test/go?url=x", ["other"], nil)
    ] as [(String, [String], String?)])
    func addressInside(address: String, steps: [String], expected: String?) async throws {
        try await inWorker("return addressInside(address, steps);", ["address": address, "steps": steps]) { #expect($0 == expected) }
    }

    @Test("A page leads on only where a rule says so", arguments: [
        ("https://t.test/go?url=https://goal.test/", "https://goal.test/"),
        ("https://t.test/go?url=https://u.example/r?to=https://goal.test/", "https://goal.test/"), // one tracker after the other
        ("https://t.test/stay?url=https://goal.test/", nil), // an exception
        ("https://u.test/r?to=https://goal.test/", nil), // not one of the rule's websites
        ("https://paused.t.test/go?url=https://goal.test/", nil),
        ("https://goal.test/", nil)
    ] as [(String, String?)])
    func rules(address: String, expected: String?) async throws {
        let list = FilterParser().parse("""
        ||t.test^$doc,urlskip=?url
        @@||t.test/stay^$doc,urlskip
        /\\/r\\?to=/$doc,to=u.example,urlskip=?to
        """, listID: "ublock-privacy", slot: .privacy)
        let rules = try #require(WebExtensionCompiler().compile(parsedLists: [list]).skipRules)
        let json = String(decoding: try JSONEncoder().encode(rules), as: UTF8.self)
        let arguments: [String: Any] = ["address": address, "rules": json]
        let state = """
        memCache = { bundle: { skipRules: JSON.parse(rules) }, allowlist: ["paused.t.test", "paused.test"], settings: { skipsTrackingPages: isOn } };
        """
        for (isOn, from) in [(true, "news.test"), (false, "news.test"), (true, "paused.test")] {
            try await inWorker("\(state) return skippedAddress(address, \"\(from)\");", arguments.merging(["isOn": isOn]) { $1 }) {
                #expect($0 == (isOn && from == "news.test" ? expected : nil), "\(isOn) \(from)")
            }
        }
    }

    @Test("A website that sends people back to the tracking page is not left again and again")
    func circles() async throws {
        try await inWorker("""
        let opened = 0, now = 1_000_000;
        Date.now = () => now;
        memCache = { bundle: { skipRules: [{ address: "*", websites: ["t.test"], steps: ["?url"] }] }, allowlist: [], settings: { skipsTrackingPages: true } };
        const visit = async (tabId) => {
          opened = 0;
          for (let count = 0; count < 20; count++) await leaveTrackingPage({ tabId, frameId: 0, url: `https://t.test/go?n=${count}&url=https://goal.test/` }, async () => opened++);
          return opened;
        };
        const results = [await visit(1), await visit(1), await visit(2)];
        now += 11_000;
        return [...results, await visit(1)].join(" ");
        """, [:]) { #expect($0 == "5 0 5 5") }
    }

    @Test("A link is changed as it is pressed, and the worker is asked only about links with an address inside")
    func links() async throws {
        let webView = WKWebView()
        let result = try await webView.callAsyncJavaScript("""
        const asked = [], listeners = [];
        globalThis.browser = { runtime: { sendMessage: async ({ type, address }) => {
          asked.push(type); return { address: address.includes("goal") ? "https://goal.test/" : null };
        } } };
        document.addEventListener = (type, listener) => listeners.push(listener);
        (0, eval)(source);
        const press = async (href, isTrusted = true) => {
          const link = Object.assign(document.createElement("a"), { href });
          const text = link.appendChild(document.createElement("span"));
          await listeners[0]({ isTrusted, composedPath: () => [text, link, document] });
          return link.href;
        };
        return [
          await press("https://t.test/go?url=https%3A%2F%2Fgoal.test"), await press("https://t.test/go?u=aHR0cHM6Ly9nb2FsLnRlc3Qv&goal"),
          await press("https://t.test/go?url=https://other.test"), await press("https://t.test/go?url=https://goal.test", false),
          await press("https://t.test/a/goal"), await press("mailto:https://goal.test"), asked.length
        ].join(" ");
        """, arguments: ["source": try Self.source("link-skips.js")], contentWorld: .page) as? String
        #expect(result == """
        https://goal.test/ https://goal.test/ https://t.test/go?url=https://other.test https://t.test/go?url=https://goal.test \
        https://t.test/a/goal mailto:https://goal.test 3
        """)
    }

    /// Runs the body of a function beside the worker's own scripts.
    private func inWorker(_ script: String, _ arguments: [String: Any], check: (String?) -> Void) async throws {
        let webView = WKWebView()
        let sources = try ["background/state.js", "background/skips.js"].map(Self.source).joined(separator: "\n")
        check(try await webView.callAsyncJavaScript("""
        globalThis.chrome = globalThis.browser = { storage: { onChanged: { addListener() {} } } };
        \(sources)
        \(script)
        """, arguments: arguments, contentWorld: .page) as? String)
    }
}
#endif
