// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
import Foundation
import Testing
import WebKit

/// `trusted-click-element` in a real page, where selectors, XPath, shadow roots and visibility are WebKit's own.
@Suite("Scriptlets: clicking the buttons of a cookie banner")
@MainActor
struct ClickElementTests {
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
    <section id="empty"></section><section id="host"></section>
    <script>
    document.querySelector("#host").attachShadow({ mode: "open" }).innerHTML = "<p></p><button id='inside'>x</button>";
    document.querySelector("#host").shadowRoot.querySelector("p").attachShadow({ mode: "open" }).innerHTML = "<button id='deep'>x</button>";
    </script></body></html>
    """

    /// The IDs clicked by the time an extra last step, a click on `#accept`, has run.
    private func clicks(_ steps: String, conditions: String = "", delay: String = "") async throws -> [String] {
        let source = try String(
            contentsOf: WebExtensionServiceWorkerTests.resourcesURL.appendingPathComponent("page-scriptlets.js"), encoding: .utf8
        )
        let calls = [["name": "trusted-click-element", "args": [steps, conditions, delay]], ["name": "trusted-click-element", "args": ["500, #accept"]]]
        let json = String(decoding: try JSONSerialization.data(withJSONObject: calls), as: UTF8.self)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(
            source: "document.cookie = 'consent=no'; \(source)\n__aspisExecuteScriptlets(\(json));",
            injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        webView.loadHTMLString(Self.page, baseURL: URL(string: "https://shop.example/"))
        let deadline = ContinuousClock.now + .seconds(30)
        while ContinuousClock.now < deadline {
            let clicked = try await webView.callAsyncJavaScript("return window.clicks ?? []", contentWorld: .page) as? [String] ?? []
            if clicked.last == "accept" { return clicked.dropLast() }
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

    @Test("Clicks only if the cookies and stored items are as the rule says when the page starts", arguments: [
        ("cookie:consent", true), ("cookie:consent=no", true), ("cookie:consent=yes", false), ("!cookie:consent", false),
        ("!cookie:seen", true), ("cookie:/^con[a-z]+=no$/", true), ("!cookie:/^con[a-z]+=no$/", false),
        ("cookie:consent, !localStorage:promo", true), ("cookie:consent, localStorage:promo", false), ("nonsense", false)
    ])
    func conditions(conditions: String, isClicked: Bool) async throws {
        #expect(try await clicks("#reject", conditions: conditions) == (isClicked ? ["reject"] : []))
    }

    @Test("Waits as long as the rule says")
    func delay() async throws {
        #expect(try await clicks("#reject", delay: "50") == ["reject"])
        #expect(try await clicks("#reject", delay: "5000") == [])
    }
}
#endif
