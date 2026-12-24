// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
import Foundation
import Testing
import WebKit

/// Runs the real `addon-dislikes.js` in WebKit, in stand-ins for YouTube's two sites.
///
/// A page outside a window is never drawn, so its animations do not start. The tests send that event themselves, and check
/// that the style which causes it reaches the buttons without a number and no others.
@Suite("Add-ons: the script that shows dislikes")
@MainActor
struct DislikesScriptTests {
    private nonisolated static let button = """
    <dislike-button-view-model><toggle-button-view-model><button-view-model><button aria-label="Dislike this video"
    style="display: flex; width: 56px; padding: 0 16px; font: 500 14px Arial"><div style="width: 24px; height: 24px"></div></button>
    </button-view-model></toggle-button-view-model></dislike-button-view-model>
    """
    private nonisolated static let desktop = """
    <div id="movie_player">\(button)</div><ytd-watch-metadata><div id="place">\(button)</div></ytd-watch-metadata>
    <ytd-comments>\(button)</ytd-comments>
    """
    private nonisolated static let phone = """
    <div id="movie_player">\(button)</div><ytm-slim-video-metadata-section-renderer><div id="place">\(button)</div>
    </ytm-slim-video-metadata-section-renderer>
    """
    /// Numbers by video. `held` keeps answers back until `release`.
    private nonisolated static let stub = """
    window.asked = []; window.waiting = []; window.held = false;
    window.known = { AAAAAAAAAAA: 498153, BBBBBBBBBBB: 1299, CCCCCCCCCCC: null, DDDDDDDDDDD: 0, EEEEEEEEEEE: 999999 };
    window.answer = (id) => ({ ok: true, dislikes: known[id] });
    window.chrome = {
      i18n: { getMessage: (key, value) => key + " " + value },
      runtime: { sendMessage: (message) => {
        asked.push(message.type + " " + message.videoID);
        return held ? new Promise((resolve) => waiting.push(() => resolve(answer(message.videoID)))) : Promise.resolve(answer(message.videoID));
      } }
    };
    window.place = document.querySelector("#place");
    window.ours = () => place.querySelector("button");
    window.settle = () => new Promise((resolve) => setTimeout(resolve, 0));
    // What WebKit does when it draws a button that has the animation.
    window.appeared = async () => {
      for (const button of document.querySelectorAll("button")) {
        const { animationName } = getComputedStyle(button);
        if (animationName !== "none") button.dispatchEvent(new AnimationEvent("animationstart", { animationName, bubbles: true }));
      }
      await settle();
    };
    window.open = async (path) => { history.pushState(null, "", path); document.dispatchEvent(new Event("yt-navigate-finish")); await settle(); };
    window.shown = () => [...document.querySelectorAll("button")]
      .map((b) => getComputedStyle(b, "::after").content.replace(/^"|"$/g, "").replace("none", "-")).join();
    """

    private func page(_ body: String = desktop, at address: String = "https://www.youtube.com/watch?v=AAAAAAAAAAA", before: String = "") async throws -> WKWebView {
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        webView.loadHTMLString("<html lang=en><body>\(body)</body></html>", baseURL: URL(string: address))
        while webView.isLoading { try await Task.sleep(for: .milliseconds(20)) }
        let file = WebExtensionServiceWorkerTests.resourcesURL.appendingPathComponent("addon-dislikes.js")
        _ = try await run("\(Self.stub)\n\(before)\n\(String(contentsOf: file, encoding: .utf8))\nawait settle();", in: webView)
        return webView
    }

    private func run(_ script: String, in webView: WKWebView) async throws -> Any? {
        try await webView.callAsyncJavaScript(script, contentWorld: .page)
    }

    private func text(_ script: String, in webView: WKWebView) async throws -> String {
        try #require(try await run("return String(\(script));", in: webView) as? String)
    }

    @Test("The number shows in the button under the video only, which keeps its name and grows", arguments: [desktop, phone])
    func number(body: String) async throws {
        let webView = try await page(body)
        let others = body == Self.desktop ? ",-" : ""
        #expect(try await text("shown()", in: webView) == "-,498K\(others)")
        #expect(try await text("ours().getAttribute('aria-label')", in: webView) == "Dislike this video")
        #expect(try await text("ours().getAttribute('aria-description')", in: webView) == "estimated_dislikes 498K")
        #expect(try await text("ours().offsetWidth > 70 && ours().children.length === 1", in: webView) == "true")
        #expect(try await text("asked.join()", in: webView) == "GET_DISLIKES AAAAAAAAAAA")
    }

    @Test("Numbers are short, rounded down, and in the page's language")
    func format() async throws {
        let webView = try await page()
        _ = try await run("await open('/watch?v=BBBBBBBBBBB');", in: webView)
        #expect(try await text("shown()", in: webView) == "-,1.2K,-")
        _ = try await run("await open('/watch?v=EEEEEEEEEEE');", in: webView)
        #expect(try await text("shown()", in: webView) == "-,999K,-")
        _ = try await run("await open('/watch?v=DDDDDDDDDDD');", in: webView)
        #expect(try await text("shown()", in: webView) == "-,0,-")
        _ = try await run("document.documentElement.lang = 'it'; known.FFFFFFFFFFF = 1299999; await open('/live/FFFFFFFFFFF');", in: webView)
        #expect(try await text("shown().replace(/\\s/, ' ')", in: webView) == "-,1,2 Mln,-")
        _ = try await run("document.documentElement.lang = 'not a language'; known.GGGGGGGGGGG = 7; await open('/watch?v=GGGGGGGGGGG');", in: webView)
        #expect(try await text("shown()", in: webView) == "-,7,-")
    }

    @Test("The next video never shows the last one's number, not even with a late answer for the last one")
    func nextVideo() async throws {
        let webView = try await page(before: "held = true;")
        _ = try await run("await open('/watch?v=BBBBBBBBBBB');", in: webView)
        _ = try await run("waiting[0](); await settle();", in: webView)
        #expect(try await text("shown()", in: webView) == "-,-,-", "the late answer")
        _ = try await run("waiting[1](); await settle();", in: webView)
        #expect(try await text("shown()", in: webView) == "-,1.2K,-")

        _ = try await run("await open('/watch?v=CCCCCCCCCCC');", in: webView)
        #expect(try await text("shown() + ours().hasAttribute('aria-description')", in: webView) == "-,-,-false", "still waiting")
        _ = try await run("waiting[2](); await settle();", in: webView)
        #expect(try await text("shown()", in: webView) == "-,-,-", "nothing is known about it")
        #expect(try await text("asked.map((a) => a.at(-1)).join('')", in: webView) == "ABC")
    }

    @Test("Each sign of a new video is enough by itself", arguments: [
        "document.dispatchEvent(new Event('yt-navigate-finish'))", "window.dispatchEvent(new Event('state-navigateend'))",
        "document.querySelector('video').dispatchEvent(new Event('loadedmetadata'))",
    ])
    func signs(sign: String) async throws {
        // Safari before 26.2 has no Navigation API, which would tell first here.
        let webView = try await page(Self.desktop + "<video></video>", before: "Object.defineProperty(window, 'navigation', { value: undefined });")
        _ = try await run("history.replaceState(null, '', '/watch?v=BBBBBBBBBBB'); \(sign); await settle();", in: webView)
        #expect(try await text("shown()", in: webView) == "-,1.2K,-")
    }

    @Test("A button that YouTube builds anew gets the number again, without another question")
    func rebuiltButton() async throws {
        let webView = try await page()
        #expect(try await text("getComputedStyle(ours()).animationName", in: webView) == "none", "it has its number")
        _ = try await run("place.innerHTML = place.innerHTML.replace(/ (data-aspis-dislikes|aria-description)=\"[^\"]*\"/g, '');", in: webView)
        #expect(try await text("shown()", in: webView) == "-,-,-")
        _ = try await run("await appeared();", in: webView)
        #expect(try await text("shown()", in: webView) == "-,498K,-")
        #expect(try await text("asked.length", in: webView) == "1")
    }

    @Test("Without a button nobody is asked; one that comes later is enough, and only that one counts")
    func lateButton() async throws {
        let webView = try await page(before: "window.later = place.innerHTML; place.textContent = '';")
        _ = try await run("await appeared();", in: webView)
        #expect(try await text("asked.length", in: webView) == "0")
        _ = try await run("place.innerHTML = later; await appeared();", in: webView)
        #expect(try await text("shown()", in: webView) == "-,498K,-")
    }

    @Test("Going to a page without a video and back asks nothing again")
    func awayAndBack() async throws {
        let webView = try await page()
        _ = try await run("await open('/'); await open('/watch?v=AAAAAAAAAAA'); await appeared();", in: webView)
        #expect(try await text("shown()", in: webView) == "-,498K,-")
        #expect(try await text("asked.length", in: webView) == "1")
    }

    @Test("Without a usable answer there is no number, and the question is not repeated", arguments: [
        "({ ok: false })", "undefined", "({ ok: true, dislikes: -5 })", "({ ok: true, dislikes: '7' })", "({ ok: true, dislikes: 1.5 })",
        "Promise.reject(new Error('gone'))",
    ])
    func noAnswer(answer: String) async throws {
        let webView = try await page(before: "answer = () => \(answer);")
        _ = try await run("await appeared(); document.dispatchEvent(new Event('yt-navigate-finish')); await settle();", in: webView)
        #expect(try await text("shown()", in: webView) == "-,-,-")
        #expect(try await text("asked.length", in: webView) == "1")
    }

    @Test("It stays out of other websites, YouTube Music, Shorts and pages without a video", arguments: [
        "https://music.youtube.com/watch?v=AAAAAAAAAAA", "https://notyoutube.com/watch?v=AAAAAAAAAAA", "https://www.youtube.com/",
        "https://www.youtube.com/shorts/AAAAAAAAAAA", "https://www.youtube.com/watch?v=tooshort", "https://www.youtube.com/watch",
    ])
    func whereItRuns(address: String) async throws {
        let webView = try await page(at: address)
        _ = try await run("await appeared();", in: webView)
        #expect(try await text("asked.length + shown()", in: webView) == "0-,-,-")
    }

    @Test("It runs in the top frame only, and only once")
    func topFrameOnly() async throws {
        let file = WebExtensionServiceWorkerTests.resourcesURL.appendingPathComponent("addon-dislikes.js")
        let source = try String(contentsOf: file, encoding: .utf8)
        let webView = try await page()
        let ran = try await webView.callAsyncJavaScript("""
        const frame = document.createElement("iframe");
        document.body.append(frame);
        let styles = () => document.querySelectorAll("style").length;
        const before = styles();
        // With the frame's own `window`, but at YouTube's address.
        new Function("window", "globalThis", "location", source)(frame.contentWindow, {}, location);
        new Function(source)();
        await settle();
        return [before, styles(), asked.length].join();
        """, arguments: ["source": source], contentWorld: .page) as? String
        #expect(ran == "1,1,1")
    }
}
#endif
