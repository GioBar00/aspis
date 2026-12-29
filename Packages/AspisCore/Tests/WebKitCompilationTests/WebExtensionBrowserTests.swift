// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import AspisModel
import Foundation
import Testing
#if canImport(WebKit) && os(macOS)
import Network
import WebKit

/// Loads the real `Aspis: Extra` extension into WebKit's extension controller, answers its native
/// messages with the real `WebExtensionNativeMessageHandler`, and serves pages from a local proxy.
/// What these tests see is what a page in Safari sees, minus Safari's own UI.
@Suite("Layer 2 — the extension in WebKit", .serialized)
@MainActor
struct WebExtensionBrowserTests {

    @Test("A snapshot scriptlet runs before the page's inline script; a newer rule still runs, later")
    func documentStartBeatsInlineScripts() async throws {
        guard #available(macOS 15.4, *) else { return }
        let browser = try await ExtensionBrowser(
            snapshotRules: "static.test##+js(set-constant, adGate, false)",
            liveRules: """
            static.test##+js(set-constant, adGate, false)
            late.test##+js(set-constant, lateGate, 1)
            """,
            pages: [
                "static.test": "<html><head><script>window.leaked = '__aspisExecuteScriptlets' in window; window.adGate = true; document.title = 'inline saw ' + String(window.adGate);</script></head><body>s</body></html>",
                "late.test": "<html><head><script>document.title = 'inline saw ' + String(window.lateGate);</script></head><body>l</body></html>"
            ]
        )
        let title = try await browser.eventually("static.test page title") {
            let page = try await browser.load("http://static.test/")
            return page.title == "inline saw false" ? page.title : nil
        }
        #expect(title == "inline saw false")
        #expect(try await browser.js("String(window.leaked)") == "false", "the page can see Aspis's runtime")

        let late = try await browser.eventually("late.test lateGate") {
            _ = try await browser.load("http://late.test/")
            try await Task.sleep(for: .milliseconds(300))
            return try await browser.js("String(window.lateGate)") == "1" ? "1" : nil
        }
        #expect(late == "1")
        #expect(try await browser.js("document.title") == "inline saw undefined")
        browser.close()
    }

    @Test("The app learns when the extension may run on every website, and not before")
    func everyWebsiteIsReported() async throws {
        guard #available(macOS 15.4, *) else { return }
        let page = "<html><head><title>p</title></head><body>p</body></html>"
        let browser = try await ExtensionBrowser(
            snapshotRules: "unrelated.test##+js(set-constant, a, 1)",
            liveRules: "static.test##+js(set-constant, gate, 1)", pages: ["static.test": page],
            allowedWebsites: ["*://static.test/*"]
        )
        _ = try await browser.eventually("the extension's rules") {
            _ = try await browser.load("http://static.test/")
            // On a busy computer, a page may be read before the script has run in it.
            try await Task.sleep(for: .milliseconds(300))
            return try await browser.js("String(window.gate)") == "1" ? true : nil
        }
        #expect(await browser.store.loadConfiguration().extraRunsOnEveryWebsite == false)

        try browser.allow(["*://*/*"])
        _ = try await browser.eventually("the report") {
            _ = try await browser.load("http://static.test/")
            return await browser.store.loadConfiguration().extraRunsOnEveryWebsite ? true : nil
        }
        browser.close()
    }

    @Test("Safari never has to ask for a website because of something Aspis: Extra does by itself")
    func neverAsksForWebsites() async throws {
        guard #available(macOS 15.4, *) else { return }
        let page = "<html><body>p</body></html>"
        let browser = try await ExtensionBrowser(
            snapshotRules: "unrelated.test##+js(set-constant, a, 1)", liveRules: "static.test##+js(set-constant, gate, 1)",
            pages: ["static.test": page, "private.test": "<html><body><iframe src='http://static.test/'></iframe></body></html>"], allowedWebsites: ["*://static.test/*", "*://*.youtube.com/*"]
        )
        _ = try await browser.eventually("the script in the page") {
            _ = try await browser.load("http://static.test/")
            try await Task.sleep(for: .milliseconds(300))
            return try await browser.js("String(window.gate)") == "1" ? true : nil
        }
        _ = try await browser.load("http://private.test/")
        // While a website is open that it may not see: an add-on starts, a website is paused, and the popup opens.
        for message in [
            "{ type: 'SET_ADDON', setting: 'skipsSponsors', isOn: true }", "{ type: 'TOGGLE_ALLOWLIST', domain: 'static.test' }",
            "{ type: 'GET_POPUP_STATUS', tabURL: 'http://static.test/' }"
        ] {
            #expect(try await browser.askFromPopup(message))
        }
        let configuration = await browser.store.loadConfiguration()
        #expect(configuration.addOns[.skipSponsors] && configuration.allowlistedDomains == ["static.test"])
        // A frame of a website it may see, in one that it may not.
        _ = try await browser.load("http://private.test/")
        try await Task.sleep(for: .milliseconds(500))
        #expect(browser.websitesAskedFor.isEmpty)
        browser.close()
    }

    @Test("Scriptlets run in a frame, unless Aspis is paused on the page around it")
    func scriptletsInFrames() async throws {
        guard #available(macOS 15.4, *) else { return }
        // The frame tells the page around it what it sees.
        let around = "<html><body><script>onmessage = (event) => { window.seen = event.data }</script><iframe src='http://widget.test/'></iframe></body></html>"
        let browser = try await ExtensionBrowser(
            snapshotRules: "unrelated.test##+js(set-constant, a, 1)", liveRules: "widget.test##+js(set-constant, gate, 1)",
            pages: [
                "news.test": around, "paused.test": around,
                "widget.test": "<html><body><script>setInterval(() => parent.postMessage(String(window.gate), '*'), 50)</script></body></html>"
            ],
            choices: { $0.allowlistedDomains = ["paused.test"] }
        )
        _ = try await browser.eventually("the script in the frame") {
            _ = try await browser.load("http://news.test/")
            try await Task.sleep(for: .milliseconds(400))
            return try await browser.js("window.seen") == "1" ? true : nil
        }
        _ = try await browser.load("http://paused.test/")
        let seen = try await browser.eventually("the frame's message") {
            try await Task.sleep(for: .milliseconds(400))
            let seen = try await browser.js("window.seen ?? ''")
            return seen.isEmpty ? nil : seen
        }
        #expect(seen == "undefined")
        browser.close()
    }

    @Test("Rules for an entity (bigsearch.*) run on its sites under any country suffix, except excluded ones")
    func entityRules() async throws {
        guard #available(macOS 15.4, *) else { return }
        let page = "<html><head><title>e</title></head><body><p class=\"row\">Sponsored</p></body></html>"
        let hosts = ["www.bigsearch.de", "bigsearch.co.uk", "bigsearch.fr", "bigsearch.other.test"]
        let browser = try await ExtensionBrowser(
            snapshotRules: "unrelated.test##+js(set-constant, a, 1)",
            liveRules: """
            bigsearch.*##+js(set-constant, entityGate, 1)
            bigsearch.fr#@#+js(set-constant, entityGate, 1)
            bigsearch.*,~bigsearch.fr##p.row:has-text(Sponsored)
            other.test,~bigsearch.*##+js(set-constant, entityGate, 2)
            """,
            pages: Dictionary(uniqueKeysWithValues: hosts.map { ($0, page) })
        )
        func state(_ host: String) async throws -> String {
            _ = try await browser.load("http://\(host)/")
            try await Task.sleep(for: .milliseconds(400))
            return try await browser.js(
                "String(window.entityGate) + ' ' + getComputedStyle(document.querySelector('p.row')).display"
            )
        }
        for host in ["www.bigsearch.de", "bigsearch.co.uk"] {
            #expect(try await browser.eventually(host) { try await state(host) == "1 none" ? true : nil })
        }
        // On a busy computer, a page may be read before the script has run in it.
        let other = "bigsearch.other.test"
        #expect(try await browser.eventually(other) { try await state(other) == "2 block" ? true : nil })
        #expect(try await state("bigsearch.fr") == "undefined block")
        browser.close()
    }

    @Test("The picker hides an ad inside a frame, the page can still scroll and notices neither the press nor the click")
    func pickerSelectsFrames() async throws {
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        try await webView.show("""
        <body style="margin:0"><iframe id="ad" style="width:300px;height:200px;border:0" srcdoc="ad"></iframe><p id="text">t</p>
        <script>
        window.noticed = [];
        for (const type of ["pointerdown", "mousedown", "click"])
          document.addEventListener(type, () => noticed.push(type), true);
        </script></body>
        """, at: "http://picker.example/")
        let picker = try String(
            contentsOf: WebExtensionServiceWorkerTests.resourcesURL.appendingPathComponent("picker.js"), encoding: .utf8
        )
        let result = try await webView.callAsyncJavaScript("""
            const sent = [];
            globalThis.browser = {
              i18n: { getMessage: (key) => key },
              runtime: { sendMessage: async (message) => { sent.push(message.rule); return { ok: true }; } }
            };
            let panel;
            const attach = Element.prototype.attachShadow;
            Element.prototype.attachShadow = function (options) { return panel = attach.call(this, options); };
            (0, eval)(picker);
            const text = document.getElementById("text").getBoundingClientRect();
            const onTop = document.elementFromPoint(text.left + 1, text.top + 1).id;
            for (const type of ["pointerdown", "mousedown", "click"]) {
              document.elementFromPoint(100, 100).dispatchEvent(
                new MouseEvent(type, { bubbles: true, composed: true, cancelable: true, clientX: 100, clientY: 100 })
              );
            }
            const seenByPage = noticed.length;
            panel.querySelector("button.primary").click();
            await new Promise((resolve) => setTimeout(resolve, 700));
            return JSON.stringify([
              sent, onTop, seenByPage, getComputedStyle(document.getElementById("ad")).display, document.adoptedStyleSheets.length
            ]);
            """, arguments: ["picker": picker], contentWorld: .page) as? String
        #expect(result == #"[["picker.example###ad"],"text",0,"none",0]"#)
    }

    @Test("The picker can be used with the keyboard alone")
    func pickerKeyboard() async throws {
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        try await webView.show("""
        <body style="margin:0"><button id="before">b</button>
        <div id="box" style="height:500px"><p id="one">1</p><p id="hidden" style="display:none">h</p><p id="two">2</p></div></body>
        """, at: "http://picker.example/")
        let picker = try String(
            contentsOf: WebExtensionServiceWorkerTests.resourcesURL.appendingPathComponent("picker.js"), encoding: .utf8
        )
        let result = try await webView.callAsyncJavaScript("""
            globalThis.browser = { i18n: { getMessage: (key) => key }, runtime: { sendMessage: async () => ({ ok: true }) } };
            let panel;
            const attach = Element.prototype.attachShadow;
            Element.prototype.attachShadow = function (options) { return panel = attach.call(this, options); };
            document.getElementById("before").focus();
            (0, eval)(picker);
            const chosen = [panel.activeElement?.className];
            const press = (key) => {
              panel.activeElement.dispatchEvent(new KeyboardEvent("keydown", { key, bubbles: true, composed: true, cancelable: true }));
              chosen.push(panel.querySelector(".rule-box").textContent.split("##")[1]);
            };
            // Something to start with, then down into it, past what is not visible, back, and up again.
            for (const key of ["ArrowDown", "ArrowDown", "ArrowRight", "ArrowRight", "ArrowLeft", "ArrowUp"]) press(key);
            panel.activeElement.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true, composed: true }));
            return JSON.stringify([...chosen, document.activeElement.id]);
            """, arguments: ["picker": picker], contentWorld: .page) as? String
        #expect(result == ##"["hud","#box","#one","#two","#two","#one","#box","before"]"##)
    }

    @Test("The picker finds a rule for every part, and it matches that part alone")
    func pickerRulesMatchOnePart() async throws {
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        try await webView.show("""
        <style>* { margin: 0 } p, a, iframe { display: block; width: 300px; height: 40px; border: 0 }</style>
        <body><p>first</p><p>second</p><iframe srcdoc="ad"></iframe>
        <div class="card"><p>one</p><p>two</p></div><div class="card"><p>three</p><p>four</p></div>
        <div id="named"><section><a>link</a></section></div></body>
        """, at: "http://picker.example/")
        let picker = try String(
            contentsOf: WebExtensionServiceWorkerTests.resourcesURL.appendingPathComponent("picker.js"), encoding: .utf8
        )
        let result = try await webView.callAsyncJavaScript("""
            const sent = [];
            globalThis.browser = {
              i18n: { getMessage: (key) => key },
              storage: { local: { get: async () => ({ aspisSettings: { theme: "bronze" } }) } },
              runtime: { sendMessage: async (message) => { sent.push(message.rule); return { ok: false }; } }
            };
            let panel;
            const attach = Element.prototype.attachShadow;
            Element.prototype.attachShadow = function (options) { return panel = attach.call(this, options); };
            (0, eval)(picker);
            const parts = [...document.querySelectorAll("p, a, iframe")];
            const press = (x, y) => document.elementFromPoint(x, y).dispatchEvent(
              new MouseEvent("click", { bubbles: true, composed: true, cancelable: true, clientX: x, clientY: y })
            );
            const wrong = [];
            for (const part of parts) {
              const box = part.getBoundingClientRect();
              press(box.left + 5, box.top + 5);
              press(700, 590); // An empty spot changes nothing.
              panel.querySelector("button.primary").click();
              await new Promise((resolve) => setTimeout(resolve, 0));
              const selector = sent.at(-1)?.split("##")[1];
              const found = selector ? [...document.querySelectorAll(selector)] : [];
              if (found.length !== 1 || found[0] !== part) wrong.push(`${part.outerHTML} ${selector}`);
            }
            const accent = getComputedStyle(panel.querySelector(".hud")).getPropertyValue("--accent");
            const isThemed = accent.includes("8A4F17") || accent.includes("138, 79, 23");
            return JSON.stringify([sent.length === parts.length, wrong, isThemed, getComputedStyle(panel.host).colorScheme]);
            """, arguments: ["picker": picker], contentWorld: .page) as? String
        #expect(result == #"[true,[],true,"light dark"]"#)
    }

    @Test("Tracking parameters are stripped with the shipped manifest, the built-in and list rules together")
    func trackingParametersAreStripped() async throws {
        guard #available(macOS 15.4, *) else { return }
        let browser = try await ExtensionBrowser(
            snapshotRules: "",
            liveRules: "||dnr.test^$removeparam=foo",
            pages: ["dnr.test": "<html><body>dnr</body></html>"]
        )
        // The rules install asynchronously after the extension loads: each attempt uses a new path, and
        // passes only once the server itself receives the stripped request.
        var attempt = 0
        let query = try await browser.eventually("stripped request at the server") {
            attempt += 1
            let page = try await browser.load("http://dnr.test/page\(attempt)?utm_source=x&foo=1&id=2")
            try await Task.sleep(for: .milliseconds(100))
            return browser.proxy.requests().contains("GET dnr.test/page\(attempt)?id=2") ? page.url?.query : nil
        }
        #expect(query == "id=2")
        browser.close()
    }

    @Test("A tracking page that opens in a tab is left for the page behind it")
    func trackingPageIsSkipped() async throws {
        guard #available(macOS 15.4, *) else { return }
        let page = "<html><head><title>tracker</title></head><body></body></html>"
        let rules = "||track.test/go?$doc,urlskip=?url"
        let browser = try await ExtensionBrowser(snapshotRules: rules, liveRules: rules, pages: [
            "track.test": page, "goal.test": page.replacing("tracker", with: "goal")
        ])
        let address = try await browser.eventually("the page behind") {
            _ = try await browser.load("http://track.test/go?url=http%3A%2F%2Fgoal.test%2Fnews")
            try await Task.sleep(for: .milliseconds(500))
            return browser.webView.url?.host() == "goal.test" ? browser.webView.url : nil
        }
        #expect(address.absoluteString == "http://goal.test/news")
        #expect(try await browser.load("http://track.test/other?url=http%3A%2F%2Fgoal.test%2F").title == "tracker")
        browser.close()
    }

    @Test("Frames and pages the content blockers block stay blocked while Aspis: Extra strips parameters")
    func parameterRulesLeaveBlockedDocumentsBlocked() async throws {
        guard #available(macOS 15.4, *) else { return }
        // WebKit asks the rule lists in hash order. A redirect rule that matches first cancels the block, so
        // one list could pass by chance; with eight, some come after the extension's rules.
        let lists = 0..<8
        let frames = lists.map { "<iframe src='http://frames.test/list\($0)/f'></iframe><iframe src='http://frames.test/list\($0)/g?gclid=1&sid=2'></iframe>" }.joined()
        let browser = try await ExtensionBrowser(
            snapshotRules: "",
            liveRules: "||frames.test^$removeparam=foo\n$removeparam=sid",
            blockerRules: lists.map { "/list\($0)/*$document,subdocument" },
            pages: ["top.test": "<html><body>\(frames)<iframe src='http://frames.test/allowed'></iframe></body></html>"]
        )
        var attempt = 0
        _ = try await browser.eventually("stripped request at the server") { () -> Bool? in
            attempt += 1
            _ = try await browser.load("http://frames.test/page\(attempt)?utm_source=x&foo=1&id=2")
            return browser.proxy.requests().contains("GET frames.test/page\(attempt)?id=2") ? true : nil
        }
        _ = try await browser.load("http://top.test/")
        _ = try await browser.eventually("the allowed frame") {
            browser.proxy.requests().contains("GET frames.test/allowed") ? true : nil
        }
        for list in lists { _ = try await browser.load("http://frames.test/list\(list)/page") }
        #expect(browser.proxy.requests().filter { $0.contains("frames.test/list") } == [])
        browser.close()
    }

    @Test("Quoted cookie values with commas, trusted-set-cookie expiry and method:HEAD needles work in a page")
    func cookieAndHeadRules() async throws {
        guard #available(macOS 15.4, *) else { return }
        let rules = """
        cookie.test##+js(trusted-set-cookie, consent, '{"a":1,"b":2}', 1year)
        cookie.test##+js(no-fetch-if, method:HEAD)
        """
        let browser = try await ExtensionBrowser(
            snapshotRules: rules,
            liveRules: rules,
            pages: [
                "cookie.test": """
                <html><head><script>
                fetch("/probe" + location.search, { method: "HEAD" }).then((r) => { window.headStatus = r.status; });
                fetch("/probe2" + location.search).then((r) => { window.getStatus = r.status; });
                document.title = document.cookie;
                </script></head><body>c</body></html>
                """
            ]
        )
        // The extension registers its scripts a moment after it loads, and a page loaded before that sends
        // its HEAD request: only a script in place at document_start can stop an inline fetch. So each
        // attempt has its own probe paths, and only that attempt's requests count.
        var attempt = 0
        let cookie = try await browser.eventually("an attempt that blocks HEAD and sees the cookie") { () -> String? in
            attempt += 1
            let page = try await browser.load("http://cookie.test/?n=\(attempt)")
            // Once both fetches have settled, a HEAD request that was really sent has reached the server.
            _ = try await browser.eventually("both probes settled") { () -> Bool? in
                try await browser.js("[window.headStatus, window.getStatus].join()") == "200,200" ? true : nil
            }
            let requests = browser.proxy.requests()
            guard requests.contains("GET cookie.test/probe2?n=\(attempt)"),
                  !requests.contains("HEAD cookie.test/probe?n=\(attempt)")
            else { return nil }
            return page.title.contains("consent=") ? page.title : nil
        }
        #expect(cookie.contains(#"consent={"a":1,"b":2}"#))
        browser.close()
    }

    @Test("A cookie banner that comes late, in a shadow root, is answered, and not on another website")
    func cookieBannerIsAnswered() async throws {
        guard #available(macOS 15.4, *) else { return }
        let rules = """
        banner.test##+js(trusted-click-element, 'banner-box >>> .settings, banner-box >>> .reject', !cookie:answered, 100)
        banner.test##+js(trusted-set-local-storage-item, consent, '{"ads":false,"at":$now$}')
        """
        let page = """
        <html><body><script>
        window.clicks = []; window.stored = localStorage.getItem("consent");
        setTimeout(() => {
          const box = document.body.appendChild(document.createElement("banner-box")).attachShadow({ mode: "open" });
          const add = (name, then) => {
            const button = box.appendChild(document.createElement("button"));
            button.className = name;
            button.onclick = () => { clicks.push(name); then?.(); };
          };
          add("accept");
          add("settings", () => setTimeout(() => add("reject", () => { document.cookie = "answered=1"; }), 200));
        }, 300);
        </script></body></html>
        """
        let browser = try await ExtensionBrowser(
            snapshotRules: rules, liveRules: rules, pages: ["banner.test": page, "other.test": page]
        )
        // The extension registers its scripts a moment after it loads. A page before that gets them too late for its first
        // script, and is not the case to test; its answer is taken back.
        _ = try await browser.eventually("the stored item from the first inline script on") { () -> String? in
            _ = try await browser.load("http://banner.test/")
            guard try await browser.js("String(stored)").hasPrefix(#"{"ads":false,"at":1"#) else {
                try await Task.sleep(for: .seconds(1))
                _ = try await browser.js("(localStorage.clear(), document.cookie = 'answered=; max-age=0')")
                return nil
            }
            return "stored"
        }
        let clicks = try await browser.eventually("both clicks") {
            let clicks = try await browser.js("clicks.join()")
            return clicks == "settings,reject" ? clicks : nil
        }
        #expect(clicks == "settings,reject")
        // The condition asks for the cookie to be missing, and now it is there.
        _ = try await browser.load("http://banner.test/")
        _ = try await browser.load("http://other.test/")
        try await Task.sleep(for: .seconds(1))
        #expect(try await browser.js("[clicks.length, stored].join()") == "0,")
        browser.close()
    }

    @Test("On YouTube the lists' rules decide how a video is asked for, and an empty frame offers no way around them")
    func youTubeRules() async throws {
        guard #available(macOS 15.4, *) else { return }
        let edit = #"www.youtube.com##+js(trusted-edit-inbound-object, JSON.stringify, 0, [?.attestationRequest][?.context.client.userAgent*="eafg"]+={"params":"fromSnapshot"})"#
        let bypass = "www.youtube.com##+js(trusted-prevent-dom-bypass, Node.prototype.appendChild, fetch)"
        let trap = "www.youtube.com##+js(set, ytInitialPlayerResponse.other, false)"
        let newer = #"""
        www.youtube.com##+js(trusted-edit-inbound-object, JSON.stringify, 0, [?.attestationRequest][?.context.client.userAgent*="zz99"]+={"params":"fromNewList"})
        """#
        let page = #"""
        <html><head><script>
        window.ask = () => JSON.parse(JSON.stringify({
          videoId: "v1", attestationRequest: {}, playbackContext: { contentPlaybackContext: {} },
          context: { client: { clientName: "WEB", userAgent: "Mozilla/5.0 (Mac) Safari" } }
        })).params;
        window.inline = ask();
        window.ytInitialPlayerResponse = { adSlots: [1], other: true };
        window.first = [ytInitialPlayerResponse.adSlots, ytInitialPlayerResponse.other].join();
        </script></head><body><script>
        const frame = document.createElement("iframe");
        document.body.appendChild(frame);
        window.sameFetch = frame.contentWindow.fetch === window.fetch;
        </script></body></html>
        """#
        let browser = try await ExtensionBrowser(
            snapshotRules: [edit, bypass, trap].joined(separator: "\n"),
            liveRules: [edit, bypass, trap, newer].joined(separator: "\n"), pages: [:]
        )
        let seen = try await browser.eventually("the rules from the first inline script on") {
            _ = try await browser.load("https://www.youtube.com/watch", html: page)
            let seen = try await browser.js("[inline, first, sameFetch].join(' ')")
            return seen == "fromSnapshot ,false true" ? seen : nil
        }
        #expect(seen == "fromSnapshot ,false true")
        // A rule newer than the snapshot comes when the page commits, and is in time for the next video.
        let later = try await browser.eventually("the newer rule") {
            let later = try await browser.js("String(ask())")
            return later == "fromNewList" ? later : nil
        }
        #expect(later == "fromNewList")
        browser.close()
    }

    @Test("rmnt honours excludes and stops at interactive; aeld honours elements (as uBlock Origin)")
    func extraArgumentsInAPage() async throws {
        guard #available(macOS 15.4, *) else { return }
        let rules = #"""
        extras.test##+js(rmnt, script, adblockCheck, excludes, /^self\.__next/)
        extras.test##+js(aeld, click, , elements, #a)
        """#
        let browser = try await ExtensionBrowser(
            snapshotRules: rules,
            liveRules: rules,
            pages: [
                "extras.test": """
                <html><head>
                <script>window.ranA = true; /* adblockCheck */</script>
                <script>self.__next_f = 1; window.ranB = true; /* adblockCheck */</script>
                <script>window.ranC = true;</script>
                </head><body><button id="a">a</button><button id="b">b</button>
                <script>
                document.getElementById("a").addEventListener("click", () => { window.clickA = true; });
                document.getElementById("b").addEventListener("click", () => { window.clickB = true; });
                document.title = "loaded";
                </script></body></html>
                """
            ]
        )
        let state = try await browser.eventually("rmnt at document_start") {
            _ = try await browser.load("http://extras.test/")
            let ran = try await browser.js("[window.ranA, window.ranB, window.ranC].map(String).join()")
            return ran == "undefined,true,true" ? ran : nil
        }
        #expect(state == "undefined,true,true")
        let clicks = try await browser.js("""
            (() => { document.getElementById("a").click(); document.getElementById("b").click();
              return [window.clickA, window.clickB].map(String).join(); })()
        """)
        #expect(clicks == "undefined,true")
        // Added after the page became interactive: uBlock Origin no longer watches, so it stays
        let late = try await browser.js("""
            await new Promise((resolve) => {
              const s = document.createElement("script");
              s.type = "text/plain";
              s.textContent = "adblockCheck";
              document.head.appendChild(s);
              setTimeout(() => resolve(s.textContent), 100);
            })
        """)
        #expect(late == "adblockCheck")
        browser.close()
    }
}

// MARK: - Harness

@available(macOS 15.4, *)
@MainActor
final class ExtensionBrowser {
    let proxy: LocalProxy
    let webView: WKWebView
    let store: AspisStore
    private let controller: WKWebExtensionController
    private let extensionContext: WKWebExtensionContext
    private let delegate: ControllerDelegate
    private let loader: PageLoader
    private let root: URL

    struct Page {
        let url: URL?
        let title: String
    }

    /// `snapshotRules` become the extension's bundled snapshot (as if the lists said that at release
    /// time); `liveRules` are what the app compiles now, and `choices` what someone chose besides. `blockerRules` load beside the extension as one
    /// content rule list each, as Safari loads the five content blockers.
    init(
        snapshotRules: String, liveRules: String, blockerRules: [String] = [],
        stripsTrackingParameters: Bool = true, pages: [String: String],
        allowedWebsites: [String]? = nil, choices: @escaping @Sendable (inout AspisConfiguration) -> Void = { _ in }
    ) async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("aspis-browser-\(UUID().uuidString)", isDirectory: true)
        let resources = root.appendingPathComponent("Resources", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: WebExtensionServiceWorkerTests.resourcesURL, to: resources)

        let store = AspisStore(container: AppGroupContainer(baseURL: root.appendingPathComponent("group", isDirectory: true)))
        self.store = store
        func compile(_ rules: String) async throws -> WebExtensionRuleBundle {
            var config = AspisConfiguration(enabledListIDs: [])
            config.customRulesText = rules
            config.webExtensionSettings.enableTrackingParamStripping = stripsTrackingParameters
            try await store.saveConfiguration(config)
            _ = try await SmartListUpdater(store: store).compileLocal(forceReloadAll: true)
            return try #require(await store.loadWebExtensionBundle())
        }

        // The bundled snapshot, made from `snapshotRules` with the real runtime
        let snapshotBundle = try await compile(snapshotRules)
        let snapshot = ScriptletSnapshot.build(from: [snapshotBundle], lists: [], generatedAt: "test", shardCount: 4)
        let snapshotDir = resources.appendingPathComponent("snapshot", isDirectory: true)
        try FileManager.default.removeItem(at: snapshotDir)
        try FileManager.default.createDirectory(at: snapshotDir, withIntermediateDirectories: true)
        try snapshot.indexJSON().write(to: snapshotDir.appendingPathComponent("index.json"))
        for shard in 0..<snapshot.shardCount {
            try Data(snapshot.renderShard(shard).utf8)
                .write(to: snapshotDir.appendingPathComponent(ScriptletSnapshot.shardFileName(shard)))
        }
        _ = try await compile(liveRules)
        try await store.mutateConfiguration(choices)

        proxy = try LocalProxy(pages: pages)
        let port = try await proxy.start()

        let handler = WebExtensionNativeMessageHandler(
            store: store, safariCoordinator: WebExtensionServiceWorkerTests.NoSafari(), buildFlavor: .personal
        )
        delegate = ControllerDelegate(handler: handler)

        let webExtension = try await WKWebExtension(resourceBaseURL: resources)
        let context = WKWebExtensionContext(for: webExtension)
        for permission in webExtension.requestedPermissions { context.setPermissionStatus(.grantedExplicitly, for: permission) }
        let allowed = try allowedWebsites.map { try $0.map(WKWebExtension.MatchPattern.init(string:)) }
        for pattern in allowed ?? Array(webExtension.allRequestedMatchPatterns) {
            context.setPermissionStatus(.grantedExplicitly, for: pattern)
        }
        context.hasAccessToPrivateData = true

        let dataStore = WKWebsiteDataStore.nonPersistent()
        dataStore.proxyConfigurations = [
            ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!))
        ]
        let configuration = WKWebExtensionController.Configuration.nonPersistent()
        configuration.defaultWebsiteDataStore = dataStore
        controller = WKWebExtensionController(configuration: configuration)
        controller.delegate = delegate

        let webConfiguration = WKWebViewConfiguration()
        webConfiguration.webExtensionController = controller
        webConfiguration.websiteDataStore = dataStore
        webConfiguration.mediaTypesRequiringUserActionForPlayback = []
        if !blockerRules.isEmpty {
            let ruleStore = try #require(WKContentRuleListStore(url: root.appendingPathComponent("lists", isDirectory: true)))
            for (index, rules) in blockerRules.enumerated() {
                let parsed = FilterParser().parse(rules, listID: "blocker-\(index)", slot: .ads)
                let payload = try #require(SafariRuleCompiler().compile(parsedLists: [parsed]).payloads[.ads])
                let json = try #require(String(data: payload.jsonData, encoding: .utf8))
                let list = try #require(try await ruleStore.compileContentRuleList(
                    forIdentifier: "blocker-\(index)", encodedContentRuleList: json
                ))
                webConfiguration.userContentController.add(list)
            }
        }
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: webConfiguration)
        loader = PageLoader(webView)
        delegate.window.tabs = [ExtensionTab(webView: webView, window: delegate.window)]

        extensionContext = context
        try controller.load(context)
        controller.didOpenWindow(delegate.window)
        controller.didFocusWindow(delegate.window)
        controller.didOpenTab(delegate.window.tabs[0])
        controller.didActivateTab(delegate.window.tabs[0], previousActiveTab: nil)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    func allow(_ websites: [String]) throws {
        for website in websites {
            extensionContext.setPermissionStatus(.grantedExplicitly, for: try WKWebExtension.MatchPattern(string: website))
        }
    }

    /// The websites for which Safari would have shown its question to the person.
    var websitesAskedFor: Set<URL> { delegate.websitesAskedFor }

    /// Sends a message as the popup does, but from an empty page: the popup itself looks at the website in front, for which Safari may ask.
    /// - Returns: Whether the worker answered.
    func askFromPopup(_ message: String) async throws -> Bool {
        let popup = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 600), configuration: try #require(extensionContext.webViewConfiguration))
        let page = URLRequest(url: extensionContext.baseURL.appending(path: "popup.html"))
        _ = try await PageLoader(popup).load { $0.loadSimulatedRequest(page, responseHTML: "<body></body>") }
        let answer = try await popup.callAsyncJavaScript("return Boolean(await chrome.runtime.sendMessage(\(message)))", contentWorld: .page)
        return answer as? Bool == true
    }

    /// Unloads the extension, so its worker does not keep running beside the next test's.
    func close() {
        controller.didCloseTab(delegate.window.tabs[0], windowIsClosing: true)
        controller.didCloseWindow(delegate.window)
        try? controller.unload(extensionContext)
        webView.stopLoading()
        proxy.stop()
    }

    /// With `html`, the page is not asked for: the local proxy does not speak https, which WebKit insists on for YouTube.
    func load(_ url: String, html: String? = nil) async throws -> Page {
        let request = URLRequest(url: try #require(URL(string: url)))
        _ = try await loader.load { webView in html.map { webView.loadSimulatedRequest(request, responseHTML: $0) } ?? webView.load(request) }
        // `webView.title` follows the page a moment after `didFinish`; ask the page itself.
        let title = (try? await js("document.title")) ?? ""
        return Page(url: webView.url, title: title)
    }

    func js(_ script: String) async throws -> String {
        let value = try await webView.callAsyncJavaScript("return \(script)", contentWorld: .page)
        return String(describing: value ?? "nil")
    }

    /// The extension registers its scripts and rules asynchronously after it loads; retry until ready.
    func eventually<T: Sendable>(
        _ what: String, timeout: Duration = .seconds(60), _ attempt: @MainActor () async throws -> T?
    ) async throws -> T {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if let value = try await attempt() { return value }
            try await Task.sleep(for: .milliseconds(250))
        }
        Issue.record("Timed out waiting for \(what); the proxy saw \(proxy.requests().suffix(6))")
        throw CancellationError()
    }
}

@available(macOS 15.4, *)
@MainActor
final class ExtensionTab: NSObject, WKWebExtensionTab {
    let webView: WKWebView
    unowned let window: ExtensionWindow
    init(webView: WKWebView, window: ExtensionWindow) {
        self.webView = webView
        self.window = window
    }
    func webView(for context: WKWebExtensionContext) -> WKWebView? { webView }
    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { window }
    func url(for context: WKWebExtensionContext) -> URL? { webView.url }
    func isSelected(for context: WKWebExtensionContext) -> Bool { true }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { !webView.isLoading }
}

@available(macOS 15.4, *)
@MainActor
final class ExtensionWindow: NSObject, WKWebExtensionWindow {
    var tabs: [ExtensionTab] = []
    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { tabs }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { tabs.first }
    func windowType(for context: WKWebExtensionContext) -> WKWebExtension.WindowType { .normal }
    func isPrivate(for context: WKWebExtensionContext) -> Bool { false }
}

@available(macOS 15.4, *)
@MainActor
final class ControllerDelegate: NSObject, WKWebExtensionControllerDelegate {
    let handler: WebExtensionNativeMessageHandler
    let window = ExtensionWindow()
    private(set) var websitesAskedFor: Set<URL> = []

    init(handler: WebExtensionNativeMessageHandler) {
        self.handler = handler
    }

    func webExtensionController(_ controller: WKWebExtensionController, openWindowsFor context: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        [window]
    }

    func webExtensionController(_ controller: WKWebExtensionController, focusedWindowFor context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        window
    }

    func webExtensionController(
        _ controller: WKWebExtensionController, promptForPermissionToAccess urls: Set<URL>, in tab: (any WKWebExtensionTab)?,
        for extensionContext: WKWebExtensionContext, completionHandler: @escaping (Set<URL>, Date?) -> Void
    ) {
        websitesAskedFor.formUnion(urls)
        completionHandler([], nil)
    }

    /// Native messages go to the real handler, converted the way `SafariWebExtensionBridge` converts them.
    func webExtensionController(
        _ controller: WKWebExtensionController,
        sendMessage message: Any,
        toApplicationWithIdentifier applicationIdentifier: String?,
        for context: WKWebExtensionContext,
        replyHandler: @escaping (Any?, (any Error)?) -> Void
    ) {
        let request = SafariWebExtensionBridge.transferableMessage(message as? [String: Any] ?? [:])
        let handler = self.handler
        nonisolated(unsafe) let reply = replyHandler
        Task {
            let response = await handler.handleMessageResponse(request)
            nonisolated(unsafe) let dictionary = response.dictionary
            await MainActor.run { reply(dictionary, nil) }
        }
    }
}

/// An HTTP proxy that answers `CONNECT` and then serves the tunnelled plain-HTTP requests itself.
final class LocalProxy: @unchecked Sendable {
    private let listener: NWListener
    private let pages: [String: String]
    private let lock = NSLock()
    private var log: [(line: String, headers: [String])] = []

    init(pages: [String: String]) throws {
        self.pages = pages
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .global())
            self?.serve(connection, buffer: Data())
        }
    }

    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready: continuation.resume(returning: listener.port!.rawValue)
                case .failed(let error): continuation.resume(throwing: error)
                default: return
                }
                listener.stateUpdateHandler = nil
            }
            listener.start(queue: .global())
        }
    }

    func stop() {
        listener.cancel()
    }

    /// - Parameter header: In small letters, for only those with this header.
    func requests(with header: String? = nil) -> [String] {
        lock.withLock { log.filter { request in header.map(request.headers.contains) ?? true }.map(\.line) }
    }

    private func serve(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            while let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: buffer[..<end.lowerBound], as: UTF8.self)
                let lines = head.components(separatedBy: "\r\n")
                let requestLine = lines.first?.split(separator: " ") ?? []
                let length = lines.dropFirst()
                    .first { $0.lowercased().hasPrefix("content-length:") }
                    .flatMap { Int($0.split(separator: ":")[1].trimmingCharacters(in: .whitespaces)) } ?? 0
                guard buffer.count >= end.upperBound + length else { break }
                buffer.removeSubrange(..<(end.upperBound + length))
                guard requestLine.count >= 2 else { connection.cancel(); return }
                let method = String(requestLine[0])
                if method == "CONNECT" {
                    connection.send(content: Data("HTTP/1.1 200 Connection established\r\n\r\n".utf8), completion: .idempotent)
                    continue
                }
                let host = lines.dropFirst()
                    .first { $0.lowercased().hasPrefix("host:") }
                    .map { $0.dropFirst(5).trimmingCharacters(in: .whitespaces).replacing(/:\d+$/, with: "") } ?? ""
                lock.withLock { log.append(("\(method) \(host)\(requestLine[1])", lines.dropFirst().map { $0.lowercased() })) }
                let body = method == "HEAD" ? "" : (pages[host] ?? "ok")
                let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\n"
                    + "Content-Length: \(body.utf8.count)\r\n\r\n\(body)"
                connection.send(content: Data(response.utf8), completion: .idempotent)
            }
            if isComplete || error != nil {
                connection.cancel()
            } else {
                self.serve(connection, buffer: buffer)
            }
        }
    }
}
#endif
