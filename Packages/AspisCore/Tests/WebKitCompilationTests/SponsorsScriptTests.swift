// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if canImport(JavaScriptCore)
import Foundation
import JavaScriptCore
import Testing

/// Runs the real `addon-sponsors.js` in JavaScriptCore with a stand-in page, video and clock.
@Suite("Add-ons: the script that skips sponsors")
struct SponsorsScriptTests {
    private static let browser = #"""
    globalThis.__listeners = {}; globalThis.__timers = []; globalThis.__messages = []; globalThis.__held = null;
    globalThis.__parts = [{ start: 20, end: 40, category: "sponsor" }, { start: 60, end: 75, category: "intro" }];
    globalThis.__marks = [{ start: 60, end: 75, color: "#00d5ff" }, { start: 300, end: 330, color: "#00d45a" }];
    globalThis.URLSearchParams = class { constructor(s) { this.s = s; } get(k) { return new RegExp("[?&]" + k + "=([^&]*)").exec(this.s)?.[1] ?? null; } };
    globalThis.setTimeout = (f, ms) => __timers.push({ f, ms });
    globalThis.setInterval = (f) => { globalThis.__again = f; return 1; };
    globalThis.clearInterval = () => { globalThis.__again = null; };
    globalThis.clearTimeout = (id) => { if (__timers[id - 1]) __timers[id - 1].f = () => {}; };
    class Element {
      constructor(tag) { this.tag = tag; this.isConnected = true; this.children = []; this.style = {}; this.on = {}; }
      append(...c) { for (const x of c) { x.parent = this; this.children.push(x); } }
      get parentNode() { return this.parent; }
      remove() { this.parent.children = this.parent.children.filter((x) => x !== this); }
      setAttribute() {}
      addEventListener(t, f) { this.on[t] = f; }
      attachShadow() { return (this.root = new Element("root")); }
    }
    globalThis.HTMLVideoElement = class {
      constructor(duration) { Object.assign(this, { duration, currentTime: 0, paused: false, seeking: false, playbackRate: 1, advert: false, isConnected: true, bar: null }); }
      closest(selector) { return selector === ".ad-showing" ? (this.advert ? {} : null) : { querySelector: () => this.bar }; }
      getBoundingClientRect() { return { left: 0, bottom: 400 }; }
    };
    globalThis.__phoneBar = null;
    globalThis.window = { innerHeight: 800 };
    globalThis.document = {
      body: new Element("body"), fullscreenElement: null,
      querySelector: () => __phoneBar,
      createElement: (tag) => new Element(tag),
      addEventListener: (type, f) => { __listeners[type] = f; }
    };
    globalThis.chrome = {
      i18n: { getMessage: (key) => key },
      runtime: { sendMessage(message) {
        __messages.push(message);
        const answer = { ok: true, parts: message.length === 600 ? JSON.parse(JSON.stringify(__parts)) : [], marks: message.length === 600 ? __marks : [] };
        return __held ? new Promise((resolve) => __held.push(() => resolve(answer))) : Promise.resolve(answer);
      } }
    };
    function go(host, path, search = "") { globalThis.location = { hostname: host, pathname: path, search }; }
    function fire(type, video) { __listeners[type]?.({ target: video }); }
    function at(video, time) { video.currentTime = time; fire("timeupdate", video); }
    function notice() { const n = document.body.children[0] || document.fullscreenElement?.children[0]; return n?.root.children[1].children[0].textContent ?? ""; }
    function drawn(bar) { return bar.children.map((c) => c.root.children.slice(1).map((m) => m.style.left + " " + m.style.width + " " + m.style.backgroundColor).join()).join(" / "); }
    function pressUndo() { document.body.children[0].root.children[1].children[1].on.click(); }
    function questions() { return __messages.filter((m) => m.type === "GET_SPONSOR_PARTS").map((m) => m.videoID + " " + m.length); }
    """#

    private let context: JSContext

    init() throws {
        context = try #require(JSContext())
        context.exceptionHandler = { _, exception in Issue.record("JavaScript exception: \(exception?.toString() ?? "?")") }
        context.evaluateScript(Self.browser)
        context.evaluateScript("go('www.youtube.com', '/watch', '?v=AAAAAAAAAAA'); globalThis.video = new HTMLVideoElement(600);")
    }

    @discardableResult
    private func js(_ script: String) -> JSValue { context.evaluateScript(script) }
    private var time: Double { js("video.currentTime").toDouble() }

    private func start() throws {
        let file = WebExtensionServiceWorkerTests.resourcesURL.appendingPathComponent("addon-sponsors.js")
        js(try String(contentsOf: file, encoding: .utf8))
    }

    @Test("Each part is skipped once; going back by hand plays it, and so does Undo")
    func skipsOnce() throws {
        try start()
        js("fire('playing', video); at(video, 10);")
        #expect(time == 10)
        js("at(video, 20.1);")
        #expect(time == 40)
        #expect(js("notice()").toString() == "sponsor_skipped")
        #expect(js("__messages.at(-1).entries[0].detail").toString() == "0:20–0:40")
        js("at(video, 25);")
        #expect(time == 25, "going back by hand plays it")

        js("at(video, 60);")
        #expect(time == 75)
        #expect(js("notice()").toString() == "intro_skipped")
        js("pressUndo(); fire('seeked', video);")
        #expect(time == 60)
        #expect(js("notice()").toString() == "")
        js("at(video, 61);")
        #expect(time == 61)

        // From the start again, both are skipped again
        js("at(video, 600); fire('ended', video); at(video, 21);")
        #expect(time == 40)
        #expect(js("questions().join()").toString() == "AAAAAAAAAAA 600", "one question for the video")
    }

    @Test("The jump is timed to the start of the part, also at double speed")
    func timing() throws {
        try start()
        js("video.playbackRate = 2; fire('playing', video); at(video, 19);")
        #expect(js("__timers.at(-1).ms").toDouble() == 500)
        js("video.currentTime = 19.96; __timers.at(-1).f();")
        #expect(time == 40)
        js("at(video, 59.5); video.paused = true; video.currentTime = 60; __timers.at(-1).f();")
        #expect(time == 60, "a paused video stays where it is")
        js("video.paused = false; fire('playing', video);")
        #expect(time == 75)
    }

    @Test("Adverts in the same player are neither asked about nor skipped in, with or without YouTube's mark")
    func adverts() throws {
        try start()
        js("video.advert = true; video.duration = 30; fire('playing', video); at(video, 21);")
        #expect(js("questions().length").toInt32() == 0)
        #expect(time == 21)
        js("video.advert = false; at(video, 22);")
        #expect(time == 22, "its length is not that of the marked video")
        js("video.duration = 600; fire('playing', video); at(video, 21);")
        #expect(time == 40)
        #expect(js("questions().join()").toString() == "AAAAAAAAAAA 30,AAAAAAAAAAA 600")
    }

    @Test("The next video in the same page gets its own parts, and a late answer for the last one is ignored")
    func nextVideo() throws {
        try start()
        js("__held = []; fire('playing', video); go('www.youtube.com', '/watch', '?v=BBBBBBBBBBB'); __parts = [{ start: 100, end: 120, category: 'sponsor' }]; fire('playing', video);")
        js("__held.pop()();")
        js("__held.pop()();")
        js("at(video, 21);")
        #expect(time == 21)
        js("at(video, 101);")
        #expect(time == 120)
        #expect(js("questions().join()").toString() == "AAAAAAAAAAA 600,BBBBBBBBBBB 600")
        // In YouTube's small player the address names no video any more
        js("go('www.youtube.com', '/'); __parts = []; fire('ended', video); at(video, 101);")
        #expect(time == 120)
        // A preview on the same page has another length
        js("globalThis.preview = new HTMLVideoElement(45); fire('playing', preview); at(preview, 20);")
        #expect(js("questions().length").toInt32() == 2)
    }

    @Test("A length that keeps changing does not cause endless questions")
    func limitedQuestions() throws {
        try start()
        js("for (let i = 1; i < 50; i++) { video.duration = i * 10; fire('timeupdate', video); }")
        #expect(js("questions().length").toInt32() == 8)
    }

    @Test("It runs in embedded players, and not on other websites, YouTube Music, Shorts or without a video's length", arguments: [
        ("www.youtube-nocookie.com", "/embed/AAAAAAAAAAA", 600.0, 1),
        ("www.youtube.com", "/live/AAAAAAAAAAA", 600, 1),
        ("www.youtube.com", "/live/AAAAAAAAAAA", .infinity, 0),
        ("www.youtube.com", "/shorts/AAAAAAAAAAA", 600, 0),
        ("www.youtube.com", "/", 600, 0),
        ("music.youtube.com", "/watch", 600, 0),
        ("notyoutube.com", "/watch", 600, 0),
    ])
    func whereItRuns(host: String, path: String, length: Double, questions: Int32) throws {
        js("go('\(host)', '\(path)', '?v=AAAAAAAAAAA'); video.duration = \(length.isFinite ? "\(length)" : "Infinity");")
        try start()
        js("fire('playing', video);")
        #expect(js("questions().length").toInt32() == questions)
    }

    @Test("The bar shows the marked parts in their colours, once, and only while the video itself plays")
    func marksOnTheBar() throws {
        js("globalThis.bar = video.bar = new Element('bar'); globalThis.phone = globalThis.__phoneBar = new Element('phone');")
        try start()
        js("fire('playing', video); at(video, 1); at(video, 2);")
        let both = "10% 2.5% #00d5ff,50% 5% #00d45a"
        #expect(js("drawn(bar)").toString() == both)
        #expect(js("drawn(phone)").toString() == both)

        js("video.advert = true; at(video, 3);")
        #expect(js("drawn(bar) + drawn(phone)").toString() == "")
        js("video.advert = false; at(video, 4);")
        #expect(js("drawn(bar)").toString() == both)

        // YouTube replaced its bar
        js("bar.isConnected = false; globalThis.bar = video.bar = new Element('bar'); at(video, 5);")
        #expect(js("drawn(bar)").toString() == both)

        js("go('www.youtube.com', '/watch', '?v=BBBBBBBBBBB'); __marks = []; at(video, 6);")
        #expect(js("drawn(bar) + drawn(phone)").toString() == "")
    }

    @Test("A preview that plays beside the video changes nothing")
    func previewBesideTheVideo() throws {
        try start()
        js("fire('playing', video); globalThis.preview = new HTMLVideoElement(45); fire('playing', preview); at(preview, 21);")
        #expect(js("questions().length").toInt32() == 1)
        #expect(js("preview.currentTime").toDouble() == 21)
        js("at(video, 21);")
        #expect(time == 40)
    }

    @Test("Without an answer from the app the video simply plays")
    func noAnswer() throws {
        js("chrome.runtime.sendMessage = () => Promise.reject(new Error('gone'));")
        try start()
        js("fire('playing', video); at(video, 21);")
        #expect(time == 21)
    }
}

#if os(macOS)
import WebKit

@Suite("Add-ons: the marks on YouTube's bar in WebKit")
@MainActor
struct SponsorsMarksTests {
    @Test("The marks hide with the bar, whichever way YouTube hides it", arguments: ["visibility: hidden", "display: none", "opacity: 0"])
    func hideWithTheBar(style: String) async throws {
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let page = """
        <div id="controls"><yt-progress-bar><yt-progress-bar-line style="display: block; position: absolute; width: 600px; height: 3px">
        </yt-progress-bar-line></yt-progress-bar></div><video></video>
        <script>
        window.chrome = { i18n: { getMessage: (key) => key }, runtime: { sendMessage: async () =>
          ({ ok: true, parts: [], marks: [{ start: 60, end: 75, color: "#00d5ff" }] }) } };
        const video = document.querySelector("video");
        for (const [key, value] of Object.entries({ duration: 600, currentTime: 5, paused: false, seeking: false }))
          Object.defineProperty(video, key, { value });
        </script>
        """
        webView.loadHTMLString(page, baseURL: URL(string: "https://m.youtube.com/watch?v=AAAAAAAAAAA"))
        while webView.isLoading { try await Task.sleep(for: .milliseconds(20)) }
        let file = WebExtensionServiceWorkerTests.resourcesURL.appendingPathComponent("addon-sponsors.js")
        _ = try await webView.evaluateJavaScript(String(contentsOf: file, encoding: .utf8) + "; true")
        let seen = try await webView.callAsyncJavaScript("""
        const bar = document.querySelector("yt-progress-bar-line"), controls = document.querySelector("#controls");
        for (let i = 0; i < 100 && !bar.firstElementChild; i++) {
          video.dispatchEvent(new Event("timeupdate"));
          await new Promise((resolve) => setTimeout(resolve, 20));
        }
        const shows = () => bar.firstElementChild.checkVisibility({ visibilityProperty: true, opacityProperty: true });
        const before = shows();
        controls.style = style;
        const hidden = shows();
        controls.style = "";
        return [before, hidden, shows()];
        """, arguments: ["style": style], contentWorld: .page) as? [Bool]
        #expect(seen == [true, false, true])
    }

    @Test("The notice is above the bar, and moves down while YouTube hides it", arguments: ["visibility: hidden", "display: none", "opacity: 0"])
    func noticeFollowsTheBar(style: String) async throws {
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let page = """
        <body style="margin: 0"><div class="html5-video-player" style="position: relative; width: 600px; height: 400px">
        <video style="width: 600px; height: 400px"></video><div id="controls" style="position: absolute; bottom: 90px">
        <div class="ytp-progress-bar" style="width: 600px; height: 5px"></div></div></div>
        <script>
        window.chrome = { i18n: { getMessage: (key) => key }, runtime: { sendMessage: async () =>
          ({ ok: true, parts: [{ start: 5, end: 75, category: "sponsor" }], marks: [] }) } };
        const video = document.querySelector("video");
        for (const [key, value] of Object.entries({ duration: 600, paused: false, seeking: false })) Object.defineProperty(video, key, { value });
        Object.defineProperty(video, "currentTime", { value: 6, writable: true });
        </script>
        """
        webView.loadHTMLString(page, baseURL: URL(string: "https://www.youtube.com/watch?v=AAAAAAAAAAA"))
        while webView.isLoading { try await Task.sleep(for: .milliseconds(20)) }
        let file = WebExtensionServiceWorkerTests.resourcesURL.appendingPathComponent("addon-sponsors.js")
        _ = try await webView.evaluateJavaScript(String(contentsOf: file, encoding: .utf8) + "; true")
        // How far its place is above the lower edge of the player, once it is `expected`.
        let seen = try await webView.callAsyncJavaScript("""
        const controls = document.querySelector("#controls"), place = controls.style.cssText;
        const height = async (expected) => {
          let above = NaN;
          for (let i = 0; i < 40 && above !== expected; i++) {
            video.dispatchEvent(new Event("timeupdate"));
            await new Promise((resolve) => setTimeout(resolve, 50));
            const notice = document.body.lastElementChild;
            above = parseFloat(notice.style.bottom) - (window.innerHeight - video.getBoundingClientRect().bottom);
          }
          return above;
        };
        const shown = await height(107);
        controls.style.cssText = place + ";" + style;
        const hidden = await height(12);
        controls.style.cssText = place;
        return [shown, hidden, await height(107)];
        """, arguments: ["style": style], contentWorld: .page) as? [Double]
        #expect(seen == [107, 12, 107])
    }
}
#endif
#endif
