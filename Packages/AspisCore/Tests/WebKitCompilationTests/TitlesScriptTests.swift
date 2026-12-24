// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
import Foundation
import Testing
import WebKit

/// Runs the real `addon-titles.js` in WebKit, in pages built like YouTube's, with a stand-in app that has made-up titles.
@Suite("Add-ons: the script that shows better titles", .serialized)
@MainActor
struct TitlesScriptTests {
    /// `titles` is what the app knows, `asked` what it was asked. While `held` is a list, answers wait in it.
    private static let app = #"""
    window.asked = []; window.held = null; window.titles = {};
    window.chrome = { runtime: { sendMessage(message) {
      if (message.type !== "GET_VIDEO_TITLES") throw new Error("unknown message");
      asked.push(message.videoIDs);
      const answer = { ok: true, titles: Object.fromEntries(message.videoIDs.filter((id) => Object.hasOwn(titles, id)).map((id) => [id, titles[id]])) };
      return held ? new Promise((resolve) => held.push(() => resolve(answer))) : Promise.resolve(answer);
    } } };
    // These tests put no page on the screen. WebKit then lets timers wait for a second, but not those of workers.
    const waiting = new Map(); let last = 0;
    window.setTimeout = (run, ms = 0) => { waiting.set(++last, { run, at: performance.now() + ms }); return last; };
    window.clearTimeout = (timer) => waiting.delete(timer);
    new Worker(URL.createObjectURL(new Blob(["setInterval(() => postMessage(0), 5)"]))).onmessage = () => {
      for (const [timer, { run, at }] of [...waiting]) if (at <= performance.now() && waiting.delete(timer)) run();
    };
    // And its own one of these never reports.
    window.IntersectionObserver = class {
      constructor(report, { rootMargin }) { Object.assign(this, { report, margin: parseInt(rootMargin), near: new Map() }); const look = () => { this.look(); setTimeout(look, 20); }; look(); }
      observe(target) { this.near.set(target, null); }
      look() {
        const entries = [];
        for (const [target, was] of this.near) {
          const { top, bottom } = target.getBoundingClientRect();
          const isIntersecting = target.isConnected && bottom >= -this.margin && top <= innerHeight + this.margin;
          if (isIntersecting !== was) entries.push({ target, isIntersecting });
          this.near.set(target, isIntersecting);
        }
        if (entries.length > 0) this.report(entries);
      }
    };
    window.id = (n) => "video" + String(n).padStart(6, "0");
    // Lists of the desktop site, of its older pages, and of the phone site.
    window.lockup = (n, title, more = "") => `<yt-lockup-view-model><yt-lockup-metadata-view-model><h3><a class="link" href="/watch?v=${id(n)}${more}"
      aria-label="${title} 10 minutes"><span class="text">${title}</span></a></h3></yt-lockup-metadata-view-model></yt-lockup-view-model>`;
    window.search = (n, title) => `<ytd-video-renderer><h3><a class="link" id="video-title" title="${title}" aria-label="${title} 10 minutes"
      href="/watch?v=${id(n)}&pp=x"><yt-icon hidden></yt-icon> <yt-formatted-string class="text" aria-label="${title} 10 minutes">${title}</yt-formatted-string> </a></h3></ytd-video-renderer>`;
    window.panel = (n, title) => `<ytd-playlist-panel-video-renderer><a class="link" href="/watch?v=${id(n)}&list=PL1&index=${n}"><span>${n}</span>
      <h4><span id="video-title" class="text" title="${title}">${title}</span></h4><span>Channel</span></a></ytd-playlist-panel-video-renderer>`;
    window.phone = (n, title) => `<ytm-media-item><div><a class="link" href="/watch?v=${id(n)}"><h3 class="media-item-headline"><span class="text" role="text"
      aria-label="${title} by Someone">${title}</span></h3><div>Someone</div></a></div></ytm-media-item>`;
    window.phoneChannel = (n, title) => `<ytm-compact-video-renderer><a class="link" href="/watch?v=${id(n)}"><h4><span class="text">${title}</span></h4></a></ytm-compact-video-renderer>`;
    window.short = (n, title) => `<ytm-shorts-lockup-view-model><a class="link" href="/shorts/${id(n)}"><h3 aria-label="${title}, 5 views"><span class="text">${title}</span></h3></a></ytm-shorts-lockup-view-model>`;
    window.item = (n) => document.querySelector(`[data-item="${n}"]`);
    window.add = (n, html, style = "") => { const box = document.createElement("div"); box.dataset.item = n; box.style = style; box.innerHTML = html; document.body.append(box); };
    window.text = (n) => item(n).querySelector(".text").textContent.trim();
    window.sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
    window.until = async (check) => { for (let i = 0; i < 400; i++) { if (check()) return true; await sleep(20); } return false; };
    """#

    private func page(_ address: String = "https://www.youtube.com/", body: String = "") async throws -> WKWebView {
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        webView.loadHTMLString("<title>YouTube</title><body>\(body)<script>\(Self.app)</script></body>", baseURL: URL(string: address))
        while webView.isLoading { try await Task.sleep(for: .milliseconds(20)) }
        return webView
    }

    private func start(in webView: WKWebView) async throws {
        let file = WebExtensionServiceWorkerTests.resourcesURL.appendingPathComponent("addon-titles.js")
        _ = try await webView.evaluateJavaScript(String(contentsOf: file, encoding: .utf8) + "; true")
    }

    @discardableResult
    private func js<T>(_ webView: WKWebView, _ script: String, as type: T.Type = T.self) async throws -> T {
        try #require(try await webView.callAsyncJavaScript(script, contentWorld: .page) as? T)
    }

    @Test("Titles in every kind of list change in one question; the original stays in the title attribute and leaves the label", arguments: [
        "lockup", "search", "panel", "phone", "phoneChannel", "short",
    ])
    func lists(kind: String) async throws {
        let webView = try await page(kind.hasPrefix("phone") ? "https://m.youtube.com/" : "https://www.youtube.com/")
        try await start(in: webView)
        let result: [String] = try await js(webView, """
        titles = { [id(1)]: "Calm $& one" };
        add(1, \(kind)(1, "SHOCKING")); add(2, \(kind)(2, "Fine already"));
        await until(() => text(1) !== "SHOCKING");
        await sleep(300);
        const labels = [...item(1).querySelectorAll("[aria-label]")].map((e) => e.getAttribute("aria-label")).join();
        return [text(1), String(item(1).querySelector("[title=SHOCKING]") !== null), String(labels.includes("SHOCKING")),
          text(2), String(item(2).querySelector(".text").children.length), JSON.stringify(asked.flat())];
        """)
        #expect(result == ["Calm $& one", "true", "false", "Fine already", "0", #"["video000001","video000002"]"#])
    }

    @Test("A title from strangers is only text")
    func hostileTitle() async throws {
        let webView = try await page()
        try await start(in: webView)
        let result: [String] = try await js(webView, #"""
        const hostile = '"><img src=x onerror="window.hacked=1"><script>window.hacked=1</script><b>x</b>';
        titles = { [id(1)]: hostile, [id(2)]: { toString: () => "x" }, [id(3)]: "   " };
        add(1, lockup(1, "One")); add(2, lockup(2, "Two")); add(3, lockup(3, "Three"));
        await until(() => text(1) !== "One");
        await sleep(200);
        return [String(text(1) === hostile), String(item(1).querySelector("img, script, b") === null), String(window.hacked), text(2), text(3)];
        """#)
        #expect(result == ["true", "true", "undefined", "Two", "Three"])
    }

    @Test("An item that YouTube reuses never shows the title of the video before", arguments: [
        // In the text node, by a new text node, and the link before or after the text, also in a later step.
        ("link.href = to; text.firstChild.data = title;", true), ("text.textContent = title; link.href = to;", true),
        ("link.href = to; await sleep(50); text.textContent = title;", true), ("text.textContent = title; await sleep(50); link.href = to;", true),
        // Videos with the same original title: YouTube has nothing to write.
        ("link.href = to;", false),
    ])
    func reusedItems(change: String, writesText: Bool) async throws {
        let webView = try await page()
        try await start(in: webView)
        let result: [String] = try await js(webView, """
        titles = { [id(1)]: "Better one", [id(3)]: "Better three" };
        add(1, lockup(1, "First"));
        await until(() => text(1) === "Better one");
        const link = item(1).querySelector(".link"), text1 = item(1).querySelector(".text"), seen = [];
        for (const n of [2, 3, 1]) {
          const to = "/watch?v=" + id(n), title = \(writesText) ? "Original " + n : "First", text = text1;
          \(change)
          await sleep(0);
          if (n === 2 || n === 1) seen.push(text1.textContent);
          if (n === 3) { await until(() => text1.textContent === "Better three"); seen.push(text1.textContent, item(1).querySelector("h3").title); }
        }
        link.href = "/watch?v=" + id(4);
        await sleep(0);
        return [...seen, text1.textContent, String(item(1).querySelector("h3").getAttribute("title"))];
        """)
        let original = { (n: Int) in writesText ? "Original \(n)" : "First" }
        #expect(result == [original(2), "Better three", original(3), "Better one", original(1), "null"])
    }

    @Test("A late answer goes to the video it is for, not to the one that took its place")
    func lateAnswer() async throws {
        let webView = try await page()
        try await start(in: webView)
        let result: [String] = try await js(webView, """
        titles = { [id(1)]: "Better one" }; held = [];
        add(1, lockup(1, "First"));
        await until(() => held.length === 1);
        item(1).querySelector(".link").href = "/watch?v=" + id(2);
        item(1).querySelector(".text").textContent = "Second";
        add(3, lockup(1, "First"));
        held.shift()();
        await until(() => text(3) === "Better one");
        return [text(1), text(3), JSON.stringify(asked[0])];
        """)
        #expect(result == ["Second", "Better one", #"["video000001"]"#])
    }

    @Test("Without an answer the original titles stay, and nobody asks again", arguments: [
        "Promise.reject(new Error('gone'))", "Promise.resolve(undefined)", "Promise.resolve({ ok: false })", "Promise.resolve({ ok: true, titles: null })",
    ])
    func noAnswer(answer: String) async throws {
        let webView = try await page()
        try await start(in: webView)
        let result: [String] = try await js(webView, """
        let questions = 0;
        chrome.runtime.sendMessage = () => { questions++; return \(answer); };
        add(1, lockup(1, "First"));
        await until(() => questions > 0);
        await sleep(100);
        add(2, lockup(1, "First"));
        await sleep(500);
        return [text(1), text(2), String(questions)];
        """)
        #expect(result == ["First", "First", "1"])
    }

    @Test("Only what is near the screen is asked for, at most 20 at a time, and each video once")
    func batches() async throws {
        let webView = try await page()
        try await start(in: webView)
        let result: [Int] = try await js(webView, """
        for (let n = 1; n <= 200; n++) { titles[id(n)] = "Better " + n; add(n, lockup(n, "Original " + n), "height: 40px; overflow: hidden"); }
        await until(() => asked.flat().length >= 28); // 600 px of window and 600 px below
        await sleep(500);
        const first = asked.flat().length;
        scrollTo(0, 8000);
        await until(() => text(200) === "Better 200");
        scrollTo(0, 0);
        await sleep(500);
        const all = asked.flat();
        return [first, Math.max(...asked.map((ids) => ids.length)), all.length - new Set(all).size, all.includes(id(100)) ? 1 : 0];
        """)
        #expect((28 ... 32).contains(result[0]))
        #expect(result[1] == 20)
        #expect(result[2] == 0)
        #expect(result[3] == 0, "it was never near the screen")
    }

    @Test("Playlists, adverts and links to elsewhere keep their titles")
    func otherLinks() async throws {
        let webView = try await page()
        try await start(in: webView)
        let result: [String] = try await js(webView, """
        for (let n = 1; n <= 6; n++) titles[id(n)] = "Better " + n;
        add(1, lockup(1, "A playlist", "&list=PL1"));
        add(2, lockup(2, "A mix", "&list=RD1&start_radio=1"));
        add(3, lockup(3, "An advert")); item(3).querySelector("a").href = "https://www.googleadservices.com/watch?v=" + id(3);
        add(4, lockup(4, "A channel")); item(4).querySelector("a").href = "/@channel";
        add(5, lockup(5, "Odd")); item(5).querySelector("a").href = "/watch?v=<script>";
        add(6, lockup(6, "In a playlist", "&list=PL1&index=3"));
        await until(() => text(6) === "Better 6");
        await sleep(300);
        return [text(1), text(2), text(3), text(4), text(5), asked.flat().join()];
        """)
        #expect(result == ["A playlist", "A mix", "An advert", "A channel", "Odd", "video000006"])
    }

    @Test("A music video that links to its own mix counts as a video, the mix itself does not", arguments: [
        ("yt-lockup-view-model", "yt-lockup-metadata-view-model", "yt-thumbnail-view-model"), ("ytm-media-item", "div", "ytm-thumbnail-cover"),
    ])
    func mixes(item: String, heading: String, picture: String) async throws {
        let webView = try await page()
        try await start(in: webView)
        let result: [String] = try await js(webView, """
        const card = (n, title, picture) => `<\(item)>${picture}<\(heading)><h3><a class="link" href="/watch?v=${id(n)}&list=RD${id(n)}&start_radio=1"><span
          class="text">${title}</span></a></h3></\(heading)></\(item)>`;
        const picture = "<\(picture)></\(picture)>", stack = "<yt-collections-stack></yt-collections-stack>";
        for (const n of [1, 2, 3]) titles[id(n)] = "Better " + n;
        add(1, card(1, "A song", picture)); add(2, card(2, "Mix - A song", stack + picture)); add(3, card(3, "No picture yet", ""));
        await until(() => text(1) === "Better 1");
        await sleep(300);
        const seen = [text(1), text(2), text(3)];
        // Reused for the mix of the same song: only the picture changes, and then the text.
        item(1).querySelector("\(picture)").before(document.createElement("yt-collections-stack"));
        await until(() => text(1) === "A song");
        return [...seen, text(1), asked.flat().join()];
        """)
        #expect(result == ["Better 1", "Mix - A song", "No picture yet", "A song", "video000001"])
    }

    private nonisolated static let desktopWatch = "<ytd-watch-metadata><div id='title'><h1><yt-formatted-string class='text'>SHOCKING</yt-formatted-string></h1></div></ytd-watch-metadata>"
    private nonisolated static let phoneWatch = "<ytm-slim-video-metadata-section-renderer><h2><span class='text'>SHOCKING</span></h2></ytm-slim-video-metadata-section-renderer>"

    @Test("The title on a video's page and the name of the tab follow the address", arguments: [("www", desktopWatch), ("m", phoneWatch)])
    func watchPage(site: String, body: String) async throws {
        let webView = try await page("https://\(site).youtube.com/watch?v=video000001", body: "<div data-item='1'>\(body)</div>")
        try await js(webView, "titles = { [id(1)]: 'Calm one', [id(3)]: 'Calm three' }; document.title = '(2) SHOCKING - YouTube'; return true;", as: Bool.self)
        try await start(in: webView)
        let result: [String] = try await js(webView, """
        const seen = [], heading = document.querySelector("h1, h2");
        const note = () => seen.push(text(1), document.title, String(heading.getAttribute("title")));
        await until(() => document.title.includes("Calm one")); note();
        // The next video, without loading a page: first the texts, then the address. It has no better title.
        item(1).querySelector(".text").textContent = "Second"; document.title = "Second - YouTube"; history.pushState({}, "", "/watch?v=" + id(2));
        await until(() => text(1) === "Second"); await sleep(400); note();
        // And one where the address comes first.
        history.pushState({}, "", "/watch?v=" + id(3)); await sleep(150);
        item(1).querySelector(".text").textContent = "The  Third"; document.title = "The  Third - YouTube";
        await until(() => document.title.includes("Calm three")); note();
        // Away from the video, while its page stays in the background.
        history.pushState({}, "", "/"); add(2, lockup(2, "Second"));
        await until(() => text(1) === "The  Third"); await sleep(200); note();
        return seen;
        """)
        #expect(result == [
            "Calm one", "(2) Calm one - YouTube", "SHOCKING", "Second", "Second - YouTube", "null",
            "Calm three", "Calm three - YouTube", "The  Third", "The  Third", "The Third - YouTube", "null",
        ])
    }

    @Test("A title in several pieces changes as a whole and comes back as it was; one that is only a hashtag stays")
    func piecesOfATitle() async throws {
        let body = """
        <div data-item="1"><ytd-watch-metadata><div id="title"><h1><yt-formatted-string class="text"><a href="/hashtag/wow">#wow</a><span> You </span><span>WON'T believe</span></yt-formatted-string></h1></div></ytd-watch-metadata></div>
        """
        let webView = try await page("https://www.youtube.com/watch?v=video000001", body: body)
        try await js(webView, "titles = { [id(1)]: 'Calm one', [id(2)]: 'Calm two' }; window.before = document.querySelector('.text').innerHTML; return true;", as: Bool.self)
        try await start(in: webView)
        let result: [String] = try await js(webView, """
        const box = document.querySelector(".text");
        await until(() => text(1) === "Calm one");
        const seen = [text(1), box.querySelector("a").textContent, document.querySelector("h1").title];
        history.pushState({}, "", "/"); document.body.append(document.createElement("p"));
        await until(() => box.innerHTML === before);
        seen.push(String(box.innerHTML === before));
        box.innerHTML = '<a href="/hashtag/wow">#wow</a>'; history.pushState({}, "", "/watch?v=" + id(2)); document.body.append(document.createElement("p"));
        await until(() => asked.flat().includes(id(2))); await sleep(200);
        return [...seen, box.innerHTML];
        """)
        #expect(result == ["Calm one", "", "#wow You WON'T believe", "true", #"<a href="/hashtag/wow">#wow</a>"#])
    }

    @Test("If something else keeps writing the title back, it does not end in an endless fight")
    func noEndlessFight() async throws {
        let webView = try await page()
        try await start(in: webView)
        let result: [Int] = try await js(webView, """
        titles = { [id(1)]: "Better one" };
        add(1, lockup(1, "First"));
        let writes = 0; const box = item(1).querySelector(".text");
        new MutationObserver(() => { if (box.textContent !== "First") { writes++; box.textContent = "First"; } }).observe(box, { childList: true, characterData: true, subtree: true });
        await until(() => writes > 0); await sleep(300);
        return [writes, text(1) === "First" ? 1 : 0];
        """)
        #expect(result == [10, 1])
    }

    @Test("It leaves YouTube Music, YouTube Studio and other websites alone, and runs once", arguments: [
        ("https://www.youtube.com/", true), ("https://m.youtube.com/", true), ("https://music.youtube.com/", false),
        ("https://studio.youtube.com/", false), ("https://www.youtube-nocookie.com/", false), ("https://notyoutube.com/", false),
    ])
    func whereItRuns(address: String, runs: Bool) async throws {
        let webView = try await page(address)
        try await start(in: webView)
        try await start(in: webView)
        let questions: Int = try await js(webView, """
        add(1, lockup(1, "First"));
        if (\(runs)) await until(() => asked.length > 0);
        await sleep(400);
        return asked.length;
        """)
        #expect(questions == (runs ? 1 : 0))
    }

    @Test("It does not run in frames")
    func notInFrames() async throws {
        let webView = try await page()
        let file = WebExtensionServiceWorkerTests.resourcesURL.appendingPathComponent("addon-titles.js")
        let runs = try await webView.callAsyncJavaScript("""
        const frame = document.createElement("iframe"); document.body.append(frame);
        frame.contentWindow.eval("globalThis.chrome = parent.chrome;" + script);
        return Boolean(frame.contentWindow.__aspisShowsBetterTitles);
        """, arguments: ["script": String(contentsOf: file, encoding: .utf8)], contentWorld: .page) as? Bool
        #expect(runs == false)
    }
}
#endif
