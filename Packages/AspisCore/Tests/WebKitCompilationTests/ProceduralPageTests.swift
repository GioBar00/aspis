// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
@testable import AspisCore
import AspisModel
import Foundation
import Testing
import WebKit

/// Rules as the lists write them, compiled and then followed by `procedural.js` in a real page.
@Suite("Hiding by more than a selector, in a page")
@MainActor
struct ProceduralPageTests {
    private nonisolated static let page = """
    <html><head><style>#before::before { content: "Ad" } #fixed { position: fixed } #wide { width: 100px }</style></head><body>
    <main id="main">
    <ul id="list"><li id="ad"><a><b>Sponsored</b></a></li><li id="news" class="new"><a>News</a></li><li id="last"><img>Sponsored</li></ul>
    <p id="before" data-kind-7="+12P">x</p><p id="fixed">x</p><p id="wide">x</p>
    </main>
    <footer id="footer">x</footer></body></html>
    """

    /// The IDs of what the rule hides or removes, in the order of the page.
    private func hidden(by rule: String, path: String = "/news/1?a=b") async throws -> [String] {
        let list = FilterParser().parse("shop.example##\(rule)", listID: "x", slot: .ads)
        let bundle = WebExtensionCompiler().compile(parsedLists: [list], enableBaselineTrackingCleanup: false)
        let rules = String(decoding: try JSONEncoder().encode(bundle.proceduralByDomain["shop.example"] ?? []), as: UTF8.self)
        let files = try ["matching.js", "procedural.js"].map {
            try String(contentsOf: WebExtensionServiceWorkerTests.resourcesURL.appendingPathComponent($0), encoding: .utf8)
        }
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        webView.loadHTMLString(Self.page, baseURL: URL(string: "https://shop.example\(path)"))
        while webView.isLoading { try await Task.sleep(for: .milliseconds(20)) }
        let found = try await webView.callAsyncJavaScript("""
            const all = [...document.querySelectorAll("[id]")];
            \(files.joined(separator: "\n"))
            AspisProcedural.applyProceduralRules(\(rules));
            return all.filter((el) => !el.isConnected || el.style.display === "none").map((el) => el.id);
            """, contentWorld: .world(name: "extension"))
        return try #require(found as? [String])
    }

    @Test("Finds what the rule says, and nothing else", arguments: [
        ("li:contains(Sponsored)", ["ad", "last"]),
        ("li:has(b:has-text(/^sponsored$/i))", ["ad"]),
        ("li:has(> b:has-text(Sponsored))", []),
        ("li:has(+ li:has-text(News))", ["ad"]),
        ("li:not(:has-text(Sponsored))", ["news"]),
        ("ul:has(li:has(b))", ["list"]),
        ("li:has-text(Sponsored) + li", ["news"]),
        ("li:has-text(Sponsored) ~ li", ["news", "last"]),
        ("li:has-text(Sponsored):has(img)", ["last"]),
        ("ul:has-text(Sponsored).new", []),
        ("li:has-text(News):upward(1)", ["list"]),
        ("#fixed:has-text(x), li:has-text(News):remove()", ["news", "fixed"]),
        ("p:matches-css-before(content: /Ad/)", ["before"]),
        ("p:matches-css(position: fixed)", ["fixed"]),
        ("p:matches-css(width: 0px)", []),
        ("p:matches-attr(\"/^data-[a-z]+/\"=\"/\\+[0-9]+P/\")", ["before"]),
        ("p:matches-attr(id=\"wide\")", ["wide"]),
        ("p:matches-attr(id=\"wid\")", []),
        (":matches-path(/^\\/news/) #footer", ["footer"]),
        (":not(:matches-path(/^\\/news/)) #footer", []),
        ("#footer:matches-media((min-width: 1px))", ["footer"]),
        ("#footer:matches-media((max-width: 1px))", []),
        ("#ad:others()", ["news", "last", "before", "fixed", "wide", "footer"])
    ])
    func finds(rule: String, expected: [String]) async throws {
        #expect(try await hidden(by: rule) == expected)
    }
}
#endif
