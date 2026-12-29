// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
@testable import AspisCore
import Foundation
import Testing
import WebKit

/// The add-ons that open another page of the same website: Google Without AI, Old Reddit and Shorts as Videos.
@Suite("Add-ons: other pages of a website")
@MainActor
struct OtherPagesTests {
    @Test("Each add-on names another address only for the pages it is for, while it is on and the website is not paused", arguments: [
        ("searchesWithoutAI", "https://www.google.com/search?q=cats%20b&client=safari", "https://www.google.com/search?q=cats%20b&client=safari&udm=14"),
        ("searchesWithoutAI", "https://www.google.co.uk/search?q=cats#top", "https://www.google.co.uk/search?q=cats&udm=14#top"),
        // Another tab of Google, "All" pressed by hand, and other pages.
        ("searchesWithoutAI", "https://www.google.com/search?q=cats&udm=2", nil), ("searchesWithoutAI", "https://www.google.com/search?q=cats&udm=14", nil),
        ("searchesWithoutAI", "https://www.google.com/search?q=cats&tbm=isch", nil), ("searchesWithoutAI", "https://www.google.com/search?q=cats&source=lnms", nil),
        ("searchesWithoutAI", "https://www.google.com/maps?q=cats", nil), ("searchesWithoutAI", "https://www.google.com/search", nil),
        ("searchesWithoutAI", "https://mail.google.com/search?q=cats", nil), ("searchesWithoutAI", "https://www.notgoogle.com/search?q=cats", nil),
        ("opensOldReddit", "https://www.reddit.com/r/cats/comments/1abc/title/?sort=new", "https://old.reddit.com/r/cats/comments/1abc/title/?sort=new"),
        ("opensOldReddit", "https://reddit.com/", "https://old.reddit.com/"), ("opensOldReddit", "https://sh.reddit.com/r/cats", "https://old.reddit.com/r/cats"),
        ("opensOldReddit", "https://www.reddit.com/gallery/1abc", "https://old.reddit.com/comments/1abc"),
        ("opensOldReddit", "https://old.reddit.com/r/cats", nil), ("opensOldReddit", "https://i.reddit.com/a.png", nil),
        // Reddit sends these back to the new design.
        ("opensOldReddit", "https://www.reddit.com/media?url=a", nil), ("opensOldReddit", "https://www.reddit.com/r/cats/s/AbC", nil),
        ("opensOldReddit", "https://www.reddit.com/login/", nil), ("opensOldReddit", "https://www.reddit.com/message/compose/?to=a", nil),
        ("opensOldReddit", "https://www.reddit.com/r/settings", "https://old.reddit.com/r/settings"),
    ] as [(String, String, String?)])
    func otherAddress(setting: String, address: String, expected: String?) async throws {
        let host = try #require(URL(string: address)?.host())
        for (isOn, allowlist) in [(true, []), (false, []), (true, [host])] as [(Bool, [String])] {
            let found = try await WorkerFiles.run(["background/detours.js", "background/other-pages.js"], """
            memCache = { allowlist, settings: { [setting]: isOn } };
            return otherAddress(address);
            """, ["setting": setting, "address": address, "isOn": isOn, "allowlist": allowlist])
            #expect(found == (isOn && allowlist.isEmpty ? expected : nil), "\(isOn) \(allowlist)")
        }
    }

    @Test("A search opens in the other tab before Google is asked, and does not go in circles")
    func search() async throws {
        guard #available(macOS 15.4, *) else { return }
        // Not a name of Google's own: WebKit would insist on https, which the local proxy does not speak.
        let browser = try await ExtensionBrowser(snapshotRules: "", liveRules: "", pages: [:]) { $0.addOns[.searchWithoutAI] = true }
        try await browser.eventually("the other tab") {
            try? await browser.load("http://www.google.test/search?q=cats").url?.query() == "q=cats&udm=14" ? () : nil
        }
        #expect(try await browser.load("http://www.google.test/search?q=cats&udm=2").url?.query() == "q=cats&udm=2")
        browser.close()
    }

    @Test("A Short opens as a normal video: from its address, from a link, and as YouTube goes to it in the same page")
    func shorts() async throws {
        #expect(try await addressAfter("https://www.youtube.com/shorts/AbCdEfGh_-1?feature=share") == "https://www.youtube.com/watch?v=AbCdEfGh_-1")
        #expect(try await addressAfter("https://m.youtube.com/", "document.querySelector('b').click()") == "https://m.youtube.com/watch?v=AbCdEfGh_-1")
        #expect(try await addressAfter("https://www.youtube.com/", """
        history.pushState(null, "", "/shorts/AbCdEfGh_-1"); document.querySelector("video").dispatchEvent(new Event("loadstart"))
        """) == "https://www.youtube.com/watch?v=AbCdEfGh_-1")
        // Other pages and links stay as they are.
        #expect(try await addressAfter("https://www.youtube.com/@channel/shorts") == nil)
        #expect(try await addressAfter("https://www.youtube.com/", "document.querySelector('video').dispatchEvent(new Event('loadstart'))") == nil)
    }

    /// Where the page wants to go, with the add-on's script in it and after `action`.
    private func addressAfter(_ address: String, _ action: String = "null") async throws -> String? {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(WKUserScript(
            source: try WorkerFiles.source("addon-shorts.js"), injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .world(name: "extension")
        ))
        let webView = WKWebView(frame: .zero, configuration: configuration), watcher = Watcher()
        webView.navigationDelegate = watcher
        webView.loadSimulatedRequest(
            URLRequest(url: try #require(URL(string: address))),
            responseHTML: "<body><a href='/shorts/AbCdEfGh_-1'><b>Short</b></a><video></video></body>"
        )
        let deadline = ContinuousClock.now + .seconds(30)
        while !watcher.isLoaded, watcher.next == nil, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
        if watcher.next == nil { _ = try? await webView.evaluateJavaScript(action) }
        for _ in 0..<20 where watcher.next == nil { try await Task.sleep(for: .milliseconds(50)) }
        return watcher.next
    }

    /// Notes and refuses the second page.
    private final class Watcher: NSObject, WKNavigationDelegate {
        private(set) var isLoaded = false
        private(set) var next: String?
        private var isFirst = true

        func webView(_: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            if isFirst { isFirst = false; return .allow }
            next = action.request.url?.absoluteString
            return .cancel
        }

        func webView(_: WKWebView, didFinish _: WKNavigation!) { isLoaded = true }
    }
}
#endif
