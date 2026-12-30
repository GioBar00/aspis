// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
import AspisWebKitTesting
import Foundation
import Testing
import WebKit

@Suite("Add-on: Apple's Video Controls")
@MainActor
struct VideoControlsTests {
    /// A player as most websites build it. It takes a press on its video for one on its play button.
    private static let page = """
    <body style="margin:0">
    <div id="player" style="position:relative;width:640px;height:360px">
      <div><video src="\(silentFilm)" style="width:640px;height:360px"></video></div>
      <div id="bar" style="position:absolute;inset:0"></div><div class="vjs-text-track-display">Words</div><div class="video-ads">Skip</div>
      <div data-aspis="notice">Undo</div>
    </div><p id="below">Text</p>
    <script>
      const video = document.querySelector("video");
      let presses = 0;
      const shown = (selector) => document.querySelector(selector).checkVisibility();
      const state = () => [video.controls, shown("#bar"), shown(".vjs-text-track-display"), shown(".video-ads"), shown("[data-aspis]"), shown("#below")].join(" ");
    </script></body>
    """
    private static let theirs = "false true true true true true", apples = "true false true true true true"

    /// The page with the add-on, after `change` and the start of its video.
    private func player(_ change: String = "") async throws -> WKWebView {
        let settings = WKWebViewConfiguration()
        settings.mediaTypesRequiringUserActionForPlayback = []
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: settings)
        settings.userContentController.addUserScript(
            WKUserScript(source: try WorkerFiles.source("addon-controls.js"), injectionTime: .atDocumentStart, forMainFrameOnly: true)
        )
        try await webView.show(Self.page, at: "http://film.example/")
        _ = try await webView.callAsyncJavaScript("""
        video.addEventListener("click", () => { presses += 1; });
        \(change)
        // In a page nobody sees, WebKit starts only videos without sound, and never says that they play.
        const isQuiet = video.muted;
        video.muted = true;
        video.play().catch(() => {});
        video.muted = isQuiet;
        await new Promise((done) => setTimeout(done, 200));
        """, contentWorld: .page)
        return webView
    }

    private func answer(_ script: String, in webView: WKWebView) async throws -> String? {
        try await webView.callAsyncJavaScript(script, contentWorld: .page) as? String
    }

    @Test("A film that plays gets them, what lies on it goes, and the website gets no press on it any more")
    func film() async throws {
        let webView = try await player("if (state() !== '\(Self.theirs)') throw new Error(state()); video.click();")
        #expect(try await answer("return state();", in: webView) == Self.apples)
        #expect(try await answer("video.click(); return String(presses);", in: webView) == "1")
        #expect(try await answer("video.controls = false; await null; return state();", in: webView) == Self.apples)
    }

    @Test("Not a video without sound, in a link, upright or small", arguments: [
        "video.muted = true;", "const link = document.createElement('a'); link.href = '/'; video.before(link); link.append(video);",
        "video.style.width = '200px';", "video.style.width = '160px'; video.style.height = '90px';",
    ])
    func others(change: String) async throws {
        let webView = try await player(change)
        #expect(try await answer("return state();", in: webView) == Self.theirs)
        #expect(try await answer("video.click(); return String(presses);", in: webView) == "1")
    }

    @Test("One without sound gets them once someone turns it on")
    func soundLater() async throws {
        let webView = try await player("video.muted = true;")
        #expect(try await answer("video.muted = false; await new Promise((done) => setTimeout(done, 200)); return state();", in: webView) == Self.apples)
    }
}

extension InTheBrowser {
    @Suite("Apple's Video Controls")
    @MainActor
    struct VideoControls {
        @Test("They come with the page while the add-on is on, not on websites without it")
        func inThePage() async throws {
            guard #available(macOS 15.4, *) else { return }
            let page = "<body><script>const add = EventTarget.prototype.addEventListener; setInterval(() => { document.title = String(add !== EventTarget.prototype.addEventListener); }, 100);</script></body>"
            let browser = try await ExtensionBrowser(snapshotRules: "", liveRules: "", pages: ["film.test": page, "other.test": page]) {
                $0.addOns[.appleVideoControls] = true
                $0.setPartsOff([.videoControls], on: "other.test")
            }
            // The first page may come before the extension is ready.
            try await browser.eventually("the add-on", timeout: .seconds(60)) {
                browser.webView.load(URLRequest(url: URL(string: "http://film.test/")!))
                try await Task.sleep(for: .seconds(2))
                return browser.webView.title == "true" ? () : nil
            }
            browser.webView.load(URLRequest(url: URL(string: "http://other.test/")!))
            try await Task.sleep(for: .seconds(2))
            #expect(browser.webView.url?.host() == "other.test" && browser.webView.title == "false")
            browser.close()
        }
    }
}
#endif
