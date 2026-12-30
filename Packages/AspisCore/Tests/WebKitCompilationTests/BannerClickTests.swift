// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
import AspisWebKitTesting
@testable import AspisCore
import AspisEngine
import Foundation
import JavaScriptCore
import Testing
import WebKit

/// `banner-clicks.js` and `banner-refusals.js` in a real page, where selectors, XPath, shadow roots and visibility are WebKit's own.
@Suite("Clicking the buttons of a cookie banner")
@MainActor
struct BannerClickTests {
    private nonisolated static let files = ["matching.js", "banner-refusals.js", "banner-clicks.js"]

    /// Every element with an ID reports its clicks.
    private nonisolated static let page = """
    <html><head><script>
    document.cookie = "seen=yes"; localStorage.setItem("promo", "no");
    window.clicks = []; document.addEventListener("click", (event) => clicks.push(event.composedPath()[0].id), true);
    </script></head><body>
    <button id="accept" class="choice">Accept, please</button><button id="reject" class="choice">Reject all</button>
    <button id="hidden" style="display: none">x</button>
    <button id="faded" class="late" style="opacity: 0">x</button><button id="shown" class="late">x</button>
    <svg width="20" height="20"><circle id="cross" r="10"></circle></svg>
    <a id="link" href="javascript:window.clicks.push('ran')">x</a>
    <section id="empty"></section><section id="host"></section>
    <script>
    document.querySelector("#host").attachShadow({ mode: "open" }).innerHTML = "<p></p><button id='inside'>x</button>";
    document.querySelector("#host").shadowRoot.querySelector("p").attachShadow({ mode: "open" }).innerHTML = "<button id='deep'>x</button>";
    </script></body></html>
    """

    /// Runs the files the click rules need, and nothing else of the extension, apart from the page's scripts as in Safari.
    private func open(_ rules: [ClickRule], html: String = page) async throws -> WKWebView {
        let files = try Self.files.map {
            try String(contentsOf: WebExtensionServiceWorkerTests.resourcesURL.appendingPathComponent($0), encoding: .utf8)
        }
        let json = String(decoding: try JSONEncoder().encode(rules), as: UTF8.self)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(
            source: """
            document.cookie = 'consent=no'; localStorage.setItem('theme', 'dark'); \(files.joined(separator: "\n"))
            globalThis.reported = []; AspisBannerClicks.followRules(\(json), (clicked) => reported.push(clicked));
            """,
            injectionTime: .atDocumentStart, forMainFrameOnly: true, in: Self.world
        ))
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        try await webView.show(html, at: "https://shop.example/")
        return webView
    }

    private static let world = WKContentWorld.world(name: "extension")

    /// The IDs clicked by the time an extra last rule, a click on `#accept`, has run.
    private func clicks(_ steps: String, conditions: String = "", delay: String = "", html: String = page) async throws -> [String] {
        let rule = try #require(ClickRule(arguments: [steps, conditions, delay]))
        let webView = try await open([rule, try #require(ClickRule(arguments: ["500, #accept"]))], html: html)
        // Counted in looks at the page, not in seconds: on a busy computer the time passes while the test waits for its turn.
        for _ in 0..<600 {
            let clicked = try await webView.callAsyncJavaScript("return window.clicks ?? []", contentWorld: .page) as? [String] ?? []
            // On a busy computer a click with a long delay may already have come after it.
            if let last = clicked.firstIndex(of: "accept") {
                let reported = try await webView.callAsyncJavaScript("return reported", contentWorld: Self.world) as? [String]
                #expect(reported?.count == clicked.count { $0 != "ran" })
                return Array(clicked[..<last])
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("The last click never came")
        return []
    }

    @Test("Finds what the lists name", arguments: [
        (".choice + .choice", ["reject"]),
        ("#hidden", ["hidden"]),
        (".late", ["faded"]),
        ("when-visible:.late", ["shown"]),
        ("when-visible:#hidden", []),
        ("#cross", ["cross"]),
        ("[href^='javascript:']", ["link", "ran"]),
        ("section >>> button", ["inside"]),
        ("section >>> p >>> button", ["deep"]),
        (#"xpath://button[contains(text(), "Reject")]"#, ["reject"]),
        (#"when-visible:xpath://button[text()="x"]"#, ["shown"]),
        ("#reject, 50, #shown, #inside, #hidden", ["reject", "shown"]),
        ("#shown, section >>> #inside, #reject", ["shown", "inside", "reject"])
    ])
    func targets(steps: String, expected: [String]) async throws {
        #expect(try await clicks(steps) == expected)
    }

    /// A banner whose first button, `#yes`, is what the rule names.
    private func click(inBanner banner: String, steps: String = "#yes") async throws -> [String] {
        let end = #"<main><button id="accept">x</button></main></body>"#
        return try await clicks(steps, html: Self.page.replacing(#/<body>[\s\S]*<\/body>/#, with: "<body><div>\(banner)</div>\(end)"))
    }

    @Test("Says no instead of yes where the banner has a button for it", arguments: [
        (#"<button id="yes">Accept all</button><button id="no">Reject all</button>"#, "no"),
        (#"<p><span><button id="yes">Alle akzeptieren</button></span></p><footer><a id="no" href="\#">  Alle   ablehnen. </a></footer>"#, "no"),
        (#"<button id="yes">OK</button><input type="button" id="no" value="Tout refuser">"#, "no"),
        (#"<button id="yes">同意する</button><div role="button" id="no">すべて拒否</div>"#, "no"),
        (#"<button id="yes">Yes</button><button id="onetrust-reject-all-handler">Nej</button>"#, "onetrust-reject-all-handler"),
        ("""
        <ytd-button-renderer class="ytd-consent-bump-v2-lightbox"><button id="no">Hafna öllu</button></ytd-button-renderer>\
        <ytd-button-renderer class="ytd-consent-bump-v2-lightbox"><button id="yes">Samþykkja allt</button></ytd-button-renderer>
        """, "no"),
        // One word is enough only where the text is about cookies.
        (#"We use cookies. <button id="yes">Accept</button><button id="no">Reject</button>"#, "no"),
        (#"Our terms of use. <button id="yes">Accept</button><button id="no">Reject</button>"#, "yes"),
        // It costs money, cannot be seen, or there is none.
        (#"<button id="yes">Accept</button><button id="didomi-notice-disagree-button">Reject and subscribe</button>"#, "yes"),
        (#"<button id="yes">Accept</button><button id="no" style="display: none">Reject all</button>"#, "yes"),
        (#"<button id="yes">Accept</button><button id="other">Settings</button>"#, "yes"),
        // The rule names a button that says no by itself.
        (#"<a id="no">Continue without accepting</a><button id="yes"><b>Reject all</b></button>"#, "yes")
    ])
    func refusals(banner: String, expected: String) async throws {
        #expect(try await click(inBanner: banner) == [expected])
    }

    @Test("A hidden banner is answered with no as well, and the rest of the rule is left out")
    func hiddenBanner() async throws {
        let banner = #"<section style="display: none"><button id="yes">Settings</button><button id="no">Reject all</button><button id="save">Save</button></section>"#
        #expect(try await click(inBanner: banner, steps: "#yes, #save") == ["no"])
    }

    @Test("Clicks only if the cookies and stored items are as the rule says when the page starts", arguments: [
        ("cookie:consent", true), ("cookie:consent=no", true), ("cookie:consent=yes", false), ("!cookie:consent", false),
        ("!cookie:seen", true), ("cookie:/^con[a-z]+=no$/", true), ("!cookie:/^con[a-z]+=no$/", false),
        ("cookie:consent, !localStorage:promo", true), ("cookie:consent, localStorage:promo", false), ("localStorage:theme=dark", true),
        ("localStorage:/^the/=/^l/", false)
    ])
    func conditions(conditions: String, isClicked: Bool) async throws {
        #expect(try await clicks("#reject", conditions: conditions) == (isClicked ? ["reject"] : []))
    }

    @Test("Waits as long as the rule says")
    func delay() async throws {
        #expect(try await clicks("#reject", delay: "50") == ["reject"])
        #expect(try await clicks("#reject", delay: "5000") == [])
    }

    @Test("Waiting for an element ends after 10 seconds, and the time a page loads does not count")
    func givesUp() throws {
        let context = try #require(JSContext())
        context.evaluateScript("""
        const later = []; let waited = 0; let searches = 0;
        globalThis.setTimeout = (callback, ms) => { waited += ms; later.push(callback); };
        globalThis.document = { readyState: "loading", cookie: "", querySelectorAll: () => { searches += 1; return []; } };
        """)
        for file in Self.files {
            context.evaluateScript(try String(
                contentsOf: WebExtensionServiceWorkerTests.resourcesURL.appendingPathComponent(file), encoding: .utf8
            ))
        }
        context.evaluateScript(#"AspisBannerClicks.followRules([{ conditions: [], delay: 0, steps: [{ path: [".no"] }] }], () => {})"#)
        /// One timer at a time: what waits for it goes on after each call.
        func fire(_ times: Int) { for _ in 0..<times { context.evaluateScript("later.shift()?.()") } }
        fire(300)
        #expect(context.evaluateScript("searches")?.toInt32() == 300)
        context.evaluateScript("document.readyState = 'complete'; waited = 0;")
        fire(300)
        #expect(context.evaluateScript("later.length === 0 && waited >= 9900 && waited <= 10000")?.toBool() == true)
        #expect(context.exception == nil)
    }
}
#endif
