// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import AspisEngine
import Foundation
import Testing
#if canImport(JavaScriptCore)
import JavaScriptCore
#endif
#if canImport(WebKit)
import WebKit
#endif

private struct StubSafariCoordinator: SafariBlockerCoordinating {
    func state(for slot: ContentBlockerSlot) async -> SlotExtensionState { .enabled }
    func allStates() async -> [ContentBlockerSlot: SlotExtensionState] {
        Dictionary(uniqueKeysWithValues: ContentBlockerSlot.allCases.map { ($0, .enabled) })
    }
    func webExtensionState() async -> SlotExtensionState { .enabled }
    func reload(slots: [ContentBlockerSlot]) async -> [ContentBlockerSlot: String] { [:] }
    @MainActor func openExtensionSettings(for slots: [ContentBlockerSlot]) async -> Bool { true }
    @MainActor func openWebExtensionSettings() async -> Bool { true }
}

@Suite("Layer 2 — JavaScriptCore All-30 Scriptlets, Stealth, Security & Native Bridge Tests")
struct WebExtensionRuntimeTests {

    private var webExtensionResourcesURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // WebKitCompilationTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // AspisCore
            .deletingLastPathComponent() // Packages
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("WebExtension", isDirectory: true)
    }

    @Test("Manifest V3 JSON uses zero-CustomEvent MV3 injection, needs no alarms, and has valid icons")
    func manifestAndIconsIntegrity() throws {
        let root = webExtensionResourcesURL
        let manifestData = try Data(contentsOf: root.appendingPathComponent("manifest.json"))
        let manifest = try #require(
            try JSONSerialization.jsonObject(with: manifestData) as? [String: Any]
        )
        #expect((manifest["manifest_version"] as? Int) == 3)

        let permissions = Set((manifest["permissions"] as? [String]) ?? [])
        #expect(permissions.contains("webNavigation"))
        #expect(permissions.contains("scripting"))
        #expect(permissions.contains("unlimitedStorage"))
        #expect(!permissions.contains("alarms"))

        // Global MAIN-world page-scriptlets.js MUST NOT be statically injected on every site
        let contentScripts = (manifest["content_scripts"] as? [[String: Any]]) ?? []
        #expect(contentScripts.count == 1)
        let jsFiles = (contentScripts.first?["js"] as? [String]) ?? []
        #expect(!jsFiles.contains("page-scriptlets.js"))
        #expect(contentScripts.first?["world"] == nil)
        #expect((contentScripts.first?["match_about_blank"] as? Bool) == true)

        // Verify CustomEvent bridge is completely eradicated from content.js and page-scriptlets.js
        let contentSrc = try String(contentsOf: root.appendingPathComponent("content.js"), encoding: .utf8)
        let scriptletsSrc = try String(contentsOf: root.appendingPathComponent("page-scriptlets.js"), encoding: .utf8)
        #expect(!contentSrc.contains("aspis:apply-scriptlets"))
        #expect(!contentSrc.contains("aspis:scriptlets-applied"))
        #expect(!scriptletsSrc.contains("aspis:apply-scriptlets"))
        #expect(!scriptletsSrc.contains("WebRTC disabled by Aspis"))
        #expect(!scriptletsSrc.contains("__aspisAbortSilencerInstalled"))

        // Verify _locales/en/messages.json parses cleanly
        let messagesData = try Data(contentsOf: root.appendingPathComponent("_locales/en/messages.json"))
        _ = try JSONSerialization.jsonObject(with: messagesData)

        // Verify all referenced icons exist on disk
        let icons = try #require(manifest["icons"] as? [String: String], "Without them, Safari's settings show the app's icon")
        for (_, relPath) in icons {
            let iconURL = root.appendingPathComponent(relPath)
            #expect(FileManager.default.fileExists(atPath: iconURL.path), "Missing icon: \(relPath)")
        }
        if let action = manifest["action"] as? [String: Any],
           let defaultIcon = action["default_icon"] as? [String: String]
        {
            for (_, relPath) in defaultIcon {
                let iconURL = root.appendingPathComponent(relPath)
                #expect(FileManager.default.fileExists(atPath: iconURL.path), "Missing toolbar icon: \(relPath)")
            }
        }
    }

    #if canImport(JavaScriptCore)
    @Test("Every extension JS file parses cleanly in JavaScriptCore with zero syntax errors")
    func allExtensionJSFilesParseCleanly() throws {
        let root = webExtensionResourcesURL
        let files = try #require(FileManager.default.subpaths(atPath: root.path))
        let jsFiles = files.filter { $0.hasSuffix(".js") }
        #expect(jsFiles.contains("background.js") && jsFiles.contains("background/sync.js"))

        let context = try #require(JSContext())
        for name in jsFiles {
            let source = try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
            context.exception = nil
            context.setObject(source, forKeyedSubscript: "__src" as NSString)
            _ = context.evaluateScript("new Function(__src);")
            #expect(context.exception == nil, "Syntax error in \(name): \(context.exception?.toString() ?? "")")
        }
    }

    @Test("All audited scriptlets execute cleanly and leave zero Aspis fingerprints")
    func allThirtyScriptletsRuntimeVerification() throws {
        let root = webExtensionResourcesURL
        let source = try String(contentsOf: root.appendingPathComponent("page-scriptlets.js"), encoding: .utf8)

        func makeFreshContext() throws -> JSContext {
            let ctx = try #require(JSContext())
            ctx.exception = nil
            // Load page-scriptlets.js BEFORE defining mock `document` so headless test harness exports
            ctx.evaluateScript(source)
            #expect(ctx.exception == nil, "Load error: \(ctx.exception?.toString() ?? "")")

            // Install realistic browser Web API mocks for executing all 30 scriptlets
            ctx.evaluateScript("""
                globalThis.Event = function(type) { this.type = type; };
                globalThis.DOMException = function(msg, name) { this.message = msg; this.name = name; };
                globalThis.Response = function(body, init) {
                    this._body = String(body ?? "");
                    this.status = init?.status ?? 200;
                    this.statusText = init?.statusText ?? "OK";
                    this.headers = init?.headers ?? {};
                    this.url = init?.url ?? "";
                    this.type = "basic";
                    this.clone = () => new Response(this._body, { status: this.status, statusText: this.statusText, headers: this.headers, url: this.url });
                    this.text = () => Promise.resolve(this._body);
                };
                globalThis.location = { hostname: "sub.example.com", pathname: "/watch", href: "https://sub.example.com/watch" };
                globalThis._errorListeners = [];
                globalThis.addEventListener = function(type, fn) { if (type === "error") globalThis._errorListeners.push(fn); };

                // Storage mocks
                function makeStorage() {
                    const map = Object.create(null);
                    return {
                        getItem(k) { return Object.prototype.hasOwnProperty.call(map, k) ? map[k] : null; },
                        setItem(k, v) { map[k] = String(v); },
                        removeItem(k) { delete map[k]; }
                    };
                }
                globalThis.localStorage = makeStorage();
                globalThis.sessionStorage = makeStorage();

                // EventTarget mock
                globalThis.EventTarget = function() {};
                globalThis._addedEvents = [];
                EventTarget.prototype.addEventListener = function(type, fn) { globalThis._addedEvents.push(type); };

                // Timers & window.open mocks
                globalThis._timeouts = [];
                globalThis._timeoutCallbacks = [];
                globalThis.setTimeout = function(cb, delay) { globalThis._timeouts.push(delay); globalThis._timeoutCallbacks.push(cb); return globalThis._timeouts.length; };
                globalThis._flushTimeouts = function() { const due = globalThis._timeoutCallbacks.splice(0); for (const cb of due) { if (typeof cb === "function") cb(); } };
                globalThis._intervals = [];
                globalThis.setInterval = function(cb, delay) { globalThis._intervals.push(delay); return globalThis._intervals.length; };
                globalThis._openedURLs = [];
                globalThis.open = function(url) { globalThis._openedURLs.push(url); return { closed: false }; };

                // XHR mock with prototype getters
                globalThis.XMLHttpRequest = function() {
                    this._url = "";
                    this._raw = "";
                    this._sent = false;
                    this._events = [];
                    this.dispatchEvent = (ev) => this._events.push(ev.type);
                };
                XMLHttpRequest.prototype.open = function(m, u) { this._url = u; };
                XMLHttpRequest.prototype.send = function() { this._sent = true; };
                Object.defineProperty(XMLHttpRequest.prototype, "responseText", {
                    configurable: true,
                    get() { return this._raw; }
                });
                Object.defineProperty(XMLHttpRequest.prototype, "response", {
                    configurable: true,
                    get() { return this._raw; }
                });

                // Fetch mock
                globalThis.fetch = async function(input) {
                    const url = typeof input === "string" ? input : input.url;
                    return new Response('{"adPlacements":[1],"title":"Keep","banner":"ad"}', { status: 200, url });
                };

                // Minimal DOM mock
                globalThis._cookiesWritten = [];
                globalThis._cookieJar = "track_id=1; keep_id=2";
                globalThis._mockNodes = [];
                globalThis.document = {
                    readyState: "complete",
                    currentScript: { textContent: "var evilAdBlockCheck = 1;" },
                    get cookie() { return globalThis._cookieJar; },
                    set cookie(v) { globalThis._cookiesWritten.push(v); },
                    documentElement: {
                        style: { overflow: "hidden", setProperty(k, v) { this[k] = v; } },
                        classList: { _s: new Set(["no-scroll"]), contains(c) { return this._s.has(c); }, remove(c) { this._s.delete(c); } }
                    },
                    body: {
                        style: { overflowY: "hidden", setProperty(k, v) { this[k] = v; } },
                        classList: { _s: new Set(["noscroll"]), contains(c) { return this._s.has(c); }, remove(c) { this._s.delete(c); } }
                    },
                    querySelectorAll(sel) { return globalThis._mockNodes.filter((n) => n._match === sel || n.nodeName.toLowerCase() === sel); }
                };
            """)
            return ctx
        }

        // 2. Test abort-on-property-read, abort-on-property-write, abort-current-script + zero Aspis global leak
        let abortCtx = try makeFreshContext()
        abortCtx.evaluateScript("""
            globalThis.__aspisTestScriptlets.runScriptlet("abort-on-property-read", ["trapRead"]);
            globalThis.__aspisTestScriptlets.runScriptlet("abort-on-property-write", ["trapWrite"]);
            globalThis.acsTarget = 42;
            globalThis.HTMLScriptElement = function HTMLScriptElement(text, src) { this.textContent = text; this.src = src || ""; };
            document.currentScript = null;
            globalThis.__aspisTestScriptlets.runScriptlet("abort-current-script", ["acsTarget", "evilAdBlockCheck"]);

            var readThrew = false, readMsg = "";
            try { var r = globalThis.trapRead; } catch (e) { readThrew = e instanceof ReferenceError; readMsg = e.message; }
            var writeThrew = false;
            try { globalThis.trapWrite = 1; } catch (e) { writeThrew = e instanceof ReferenceError; }
            // uBO semantics: only reads made by a page <script> whose text matches the needle abort.
            function acsRead(script) {
                document.currentScript = script;
                try { return String(globalThis.acsTarget); } catch (e) { return e instanceof ReferenceError ? "aborted" : "other"; }
                finally { document.currentScript = null; }
            }
            var acsNoScript = acsRead(null);
            var acsOtherScript = acsRead(new HTMLScriptElement("console.log('fine')"));
            var acsThrew = acsRead(new HTMLScriptElement("if (evilAdBlockCheck()) wall()")) === "aborted";
            // An SVG <script> or any other non-HTML script element is not inspected, as in uBO
            var acsSvgScript = acsRead({ textContent: "if (evilAdBlockCheck()) wall()", text: "if (evilAdBlockCheck()) wall()", src: "" });
            globalThis.acsCtx = 7;
            globalThis.__aspisTestScriptlets.runScriptlet("abort-current-script", ["acsCtx", "", "/ads\\.js$/"]);
            var acsCtxOtherSrc = (function () { document.currentScript = new HTMLScriptElement("", "https://cdn.example/app.js"); try { return String(globalThis.acsCtx); } catch (e) { return "aborted"; } finally { document.currentScript = null; } })();
            var acsCtxAdSrc = (function () { document.currentScript = new HTMLScriptElement("", "https://cdn.example/ads.js"); try { return String(globalThis.acsCtx); } catch (e) { return "aborted"; } finally { document.currentScript = null; } })();
            var leakedBrandKey = Object.getOwnPropertyNames(globalThis).some((k) => k.toLowerCase().includes("aspis") && k !== "__aspisTestScriptlets");
        """)
        #expect(abortCtx.evaluateScript("readThrew")?.toBool() == true)
        #expect(abortCtx.evaluateScript("readMsg.toLowerCase().includes('aspis')")?.toBool() == false)
        #expect(abortCtx.evaluateScript("writeThrew")?.toBool() == true)
        #expect(abortCtx.evaluateScript("acsThrew")?.toBool() == true)
        #expect(abortCtx.evaluateScript("acsNoScript")?.toString() == "42")
        #expect(abortCtx.evaluateScript("acsOtherScript")?.toString() == "42")
        #expect(abortCtx.evaluateScript("acsSvgScript")?.toString() == "42")
        #expect(abortCtx.evaluateScript("acsCtxOtherSrc")?.toString() == "7")
        #expect(abortCtx.evaluateScript("acsCtxAdSrc")?.toString() == "aborted")
        #expect(abortCtx.evaluateScript("globalThis._errorListeners.length > 0")?.toBool() == true)
        #expect(abortCtx.evaluateScript("leakedBrandKey")?.toBool() == false)

        // 3. Test set-constant, bab-defuser, fuckadblock-defuser, noeval-if, no-webrtc (zero "Aspis" message)
        let constCtx = try makeFreshContext()
        constCtx.evaluateScript("""
            globalThis.ytInitialPlayerResponse = { playerAds: [1], videoDetails: { title: "Demo" } };
            globalThis.__aspisTestScriptlets.runScriptlet("set-constant", ["ytInitialPlayerResponse.playerAds", "undefined"]);
            globalThis.__aspisTestScriptlets.runScriptlet("bab-defuser", []);
            globalThis.__aspisTestScriptlets.runScriptlet("fuckadblock-defuser", []);
            globalThis.__aspisTestScriptlets.runScriptlet("noeval-if", ["evilPayload"]);
            globalThis.__aspisTestScriptlets.runScriptlet("no-webrtc", []);

            var rtcErr = "";
            try { new globalThis.RTCPeerConnection(); } catch (e) { rtcErr = String(e.message || e.name || ""); }
            var evalBlocked = (globalThis.eval("var evilPayload = 1; 99") === undefined);
            var evalAllowed = (globalThis.eval("1 + 2") === 3);
            var fabNotDetectedCalled = false;
            globalThis.fuckAdBlock.onNotDetected(() => { fabNotDetectedCalled = true; });
        """)
        #expect(constCtx.evaluateScript("globalThis.ytInitialPlayerResponse.playerAds === undefined")?.toBool() == true)
        #expect(constCtx.evaluateScript("rtcErr.length > 0 && !rtcErr.toLowerCase().includes('aspis')")?.toBool() == true)
        #expect(constCtx.evaluateScript("evalBlocked && evalAllowed && fabNotDetectedCalled")?.toBool() == true)

        // 4. Test addEventListener-defuser, no-setTimeout-if, no-setInterval-if, nano-set{Timeout,Interval}-booster, no-window-open-if
        let timerCtx = try makeFreshContext()
        timerCtx.evaluateScript("""
            globalThis.__aspisTestScriptlets.runScriptlet("addEventListener-defuser", ["click", "adPopup"]);
            globalThis.__aspisTestScriptlets.runScriptlet("no-setTimeout-if", ["blockMe", "500"]);
            globalThis.__aspisTestScriptlets.runScriptlet("no-setInterval-if", ["pollAd", "1000"]);
            globalThis.__aspisTestScriptlets.runScriptlet("nano-setTimeout-booster", ["countdown", "5000", "0.1"]);
            globalThis.__aspisTestScriptlets.runScriptlet("nano-setInterval-booster", ["tick", "2000", "0.1"]);
            globalThis.__aspisTestScriptlets.runScriptlet("no-window-open-if", ["popunder"]);

            var et = new EventTarget();
            et.addEventListener("click", function adPopup() {});
            et.addEventListener("click", function goodClick() {});

            var blockedST = globalThis.setTimeout(function blockMe() {}, 500);
            globalThis.setTimeout(function countdown() {}, 5000); // boosted -> 500
            globalThis.setTimeout(function countdown() {}, 100);  // delay != 5000 -> untouched 100

            var blockedSI = globalThis.setInterval(function pollAd() {}, 1000);
            globalThis.setInterval(function tick() {}, 2000); // boosted -> 200
            globalThis.setInterval(function tick() {}, 250);  // delay != 2000 -> untouched 250

            var blockedWin = globalThis.open("https://ads.example/popunder");
            var allowedWin = globalThis.open("https://safe.example/page");
        """)
        #expect(timerCtx.evaluateScript("globalThis._addedEvents.length === 1")?.toBool() == true)
        #expect(timerCtx.evaluateScript("blockedST === 0 && blockedSI === 0")?.toBool() == true)
        #expect(timerCtx.evaluateScript("globalThis._timeouts[0] === 500 && globalThis._timeouts[1] === 100")?.toBool() == true)
        #expect(timerCtx.evaluateScript("globalThis._intervals[0] === 200 && globalThis._intervals[1] === 250")?.toBool() == true)
        #expect(timerCtx.evaluateScript("blockedWin === null && allowedWin !== null")?.toBool() == true)

        // 5. Test no-xhr-if (reuse + events), no-fetch-if, json-prune, 5-arg json-prune-fetch-response (preserving url),
        //    5-arg json-prune-xhr-response, trusted-replace-xhr-response (both responseText & response), trusted-replace-fetch-response
        let netCtx = try makeFreshContext()
        netCtx.evaluateScript("""
            globalThis.__aspisTestScriptlets.runScriptlet("no-xhr-if", ["blocked.example"]);
            var x1 = new XMLHttpRequest();
            x1.open("GET", "https://blocked.example/a");
            x1.send();
            globalThis._flushTimeouts();
            var firstEvents = x1._events.join(",");
            // Reusing the SAME XHR instance for a second blocked request must not throw!
            var reuseOK = true;
            try {
                x1.open("GET", "https://blocked.example/b");
                x1.send();
            } catch { reuseOK = false; }

            globalThis.__aspisTestScriptlets.runScriptlet("json-prune", ["adPlacements"]);
            var prunedSync = JSON.parse('{"adPlacements":[1],"title":"OK"}');

            globalThis.__aspisTestScriptlets.runScriptlet("json-prune-xhr-response", ["adPlacements", "", "", "propsToMatch", "url:/youtubei/v1/player"]);
            var x2 = new XMLHttpRequest();
            x2.open("POST", "https://www.youtube.com/youtubei/v1/player?key=1");
            x2._raw = '{"adPlacements":[9],"title":"Video"}';
            var xhrPrunedText = x2.responseText;

            globalThis.__aspisTestScriptlets.runScriptlet("trusted-replace-xhr-response", ["banner", "clean", "url:/api/feed"]);
            var x3 = new XMLHttpRequest();
            x3.open("GET", "https://site.example/api/feed");
            x3._raw = '{"banner":"yes"}';
            var xhrReplacedText = x3.responseText;
            var xhrReplacedResp = x3.response;
        """)
        #expect(netCtx.evaluateScript("firstEvents === 'readystatechange,load,loadend' && reuseOK")?.toBool() == true)
        #expect(netCtx.evaluateScript("prunedSync.adPlacements === undefined && prunedSync.title === 'OK'")?.toBool() == true)
        #expect(netCtx.evaluateScript("!xhrPrunedText.includes('adPlacements') && xhrPrunedText.includes('Video')")?.toBool() == true)
        #expect(netCtx.evaluateScript("xhrReplacedText.includes('clean') && xhrReplacedResp.includes('clean')")?.toBool() == true)

        // Test async fetch scriptlets (json-prune-fetch-response 5-arg + url preservation, trusted-replace-fetch-response, no-fetch-if)
        let fetchCtx = try makeFreshContext()
        fetchCtx.evaluateScript("""
            globalThis.__aspisTestScriptlets.runScriptlet("no-fetch-if", ["block-fetch"]);
            globalThis.__aspisTestScriptlets.runScriptlet("json-prune-fetch-response", ["adPlacements", "", "", "propsToMatch", "url:/youtubei/v1/player"]);
            globalThis.__aspisTestScriptlets.runScriptlet("trusted-replace-fetch-response", ["ad", "clean", "url:/replace-me"]);

            globalThis._fetchResults = {};
            Promise.all([
                globalThis.fetch("https://site.example/block-fetch").then((r) => r.text().then((t) => { globalThis._fetchResults.noFetch = (t === "" && r.status === 200); })),
                globalThis.fetch("https://www.youtube.com/youtubei/v1/player").then((r) => r.text().then((t) => {
                    globalThis._fetchResults.pruned = !t.includes("adPlacements") && t.includes("Keep") && r.url === "https://www.youtube.com/youtubei/v1/player";
                })),
                globalThis.fetch("https://site.example/replace-me").then((r) => r.text().then((t) => {
                    globalThis._fetchResults.replaced = t.includes("clean") && r.url === "https://site.example/replace-me";
                }))
            ]);
        """)
        // Pump JSC microtask queue
        _ = fetchCtx.evaluateScript("1")
        #expect(fetchCtx.evaluateScript("globalThis._fetchResults.noFetch")?.toBool() == true)
        #expect(fetchCtx.evaluateScript("globalThis._fetchResults.pruned")?.toBool() == true)
        #expect(fetchCtx.evaluateScript("globalThis._fetchResults.replaced")?.toBool() == true)

        // 6. Test DOM, Cookie, Storage, href-sanitizer & preserve-scrolling scriptlets
        let domCtx = try makeFreshContext()
        domCtx.evaluateScript("""
            var scriptNode = { nodeName: "SCRIPT", textContent: "badAdScript()", removed: false, remove() { this.removed = true; } };
            var attrNode = {
                nodeName: "DIV", _match: "[data-ad]",
                _attrs: new Set(["data-ad"]),
                hasAttribute(a) { return this._attrs.has(a); },
                removeAttribute(a) { this._attrs.delete(a); }
            };
            var clsNode = {
                nodeName: "DIV", _match: ".ad-lock",
                classList: { _s: new Set(["ad-lock"]), contains(c) { return this._s.has(c); }, remove(c) { this._s.delete(c); } }
            };
            var linkNode = {
                nodeName: "A", _match: "a.out",
                href: "https://tracker.example/r?url=https%3A%2F%2Fdest.example%2Farticle",
                textContent: "https://dest.example/article"
            };
            globalThis._mockNodes = [scriptNode, attrNode, clsNode, linkNode];
            // remove-node-text walks the tree as uBlock Origin does
            globalThis.NodeFilter = { SHOW_ELEMENT: 1, SHOW_TEXT: 4 };
            document.documentElement = document.documentElement || { nodeName: "HTML" };
            document.createTreeWalker = () => { let i = 0; return { nextNode: () => _mockNodes[i++] ?? null }; };

            var r1 = globalThis.__aspisTestScriptlets.runScriptlet("remove-node-text", ["script", "badAdScript"]);
            var r2 = globalThis.__aspisTestScriptlets.runScriptlet("remove-attr", ["data-ad"]);
            var r3 = globalThis.__aspisTestScriptlets.runScriptlet("remove-class", ["ad-lock"]);
            var r4 = globalThis.__aspisTestScriptlets.runScriptlet("set-cookie", ["consent", "rejected"]);
            globalThis.__aspisTestScriptlets.runScriptlet("set-cookie", ["consent", "1; Domain=.evil.com"]);
            var r5 = globalThis.__aspisTestScriptlets.runScriptlet("remove-cookie", ["track_id"]);
            var r6 = globalThis.__aspisTestScriptlets.runScriptlet("set-local-storage-item", ["pref", "off"]);
            var r7 = globalThis.__aspisTestScriptlets.runScriptlet("set-session-storage-item", ["sess", "1"]);
            var r8 = globalThis.__aspisTestScriptlets.runScriptlet("href-sanitizer", ["a.out", "text"]);
            var r9 = globalThis.__aspisTestScriptlets.runScriptlet("preserve-scrolling", []);
        """)
        // Emptied, not removed, as uBlock Origin does it
        #expect(domCtx.evaluateScript("r1 && scriptNode.textContent === '' && !scriptNode.removed")?.toBool() == true)
        #expect(domCtx.evaluateScript("r2 && !attrNode.hasAttribute('data-ad')")?.toBool() == true)
        #expect(domCtx.evaluateScript("r3 && !clsNode.classList.contains('ad-lock')")?.toBool() == true)
        #expect(domCtx.evaluateScript("r4 && _cookiesWritten[0].startsWith('consent=rejected')")?.toBool() == true)
        #expect(domCtx.evaluateScript("_cookiesWritten[1].startsWith('consent=1%3B%20Domain')")?.toBool() == true, "No value adds an attribute to the cookie")
        #expect(domCtx.evaluateScript("r5 && globalThis._cookiesWritten.some((c) => c.includes('domain=.example.com'))")?.toBool() == true)
        #expect(domCtx.evaluateScript("r6 && localStorage.getItem('pref') === 'off'")?.toBool() == true)
        #expect(domCtx.evaluateScript("r7 && sessionStorage.getItem('sess') === '1'")?.toBool() == true)
        #expect(domCtx.evaluateScript("r8 && linkNode.href === 'https://dest.example/article'")?.toBool() == true)
        #expect(domCtx.evaluateScript("r9 && document.documentElement.style['overflow-y'] === 'auto' && !document.documentElement.classList.contains('no-scroll')")?.toBool() == true)
    }

    /// What scriptlets-youtube.js needs from a browser and JavaScriptCore alone does not have.
    private static let youTubeBrowserStubs = """
        globalThis.location = { hostname: "www.youtube.com", pathname: "/watch", href: "https://www.youtube.com/watch?v=v1" };
        globalThis.setInterval = () => 1;
        globalThis.URL = class {
            constructor(address, base) {
                const parts = /^([a-z]+:)(?:\\/\\/([^\\/?#]*))?([^?#]*)/.exec(/^[a-z]+:/.test(address) ? address : "https://www.youtube.com" + address);
                this.protocol = parts[1]; this.hostname = parts[2] || ""; this.pathname = parts[3];
            }
        };
        globalThis.Request = class { #url; constructor(url) { this.#url = url; } get url() { return this.#url; } };
        globalThis.Response = class { constructor(text) { this.body = text; } clone() { return this; } async text() { return this.body; } async json() { return JSON.parse(this.body); } };
        """

    @Test("scriptlets-youtube.js strips YouTube ads synchronously at document_start")
    func youtubeDocumentStartScriptlet() throws {
        let root = webExtensionResourcesURL
        let source = try String(contentsOf: root.appendingPathComponent("scriptlets-youtube.js"), encoding: .utf8)
        let ctx = try #require(JSContext())
        ctx.exception = nil
        ctx.evaluateScript(Self.youTubeBrowserStubs)
        ctx.evaluateScript(source)
        #expect(ctx.exception == nil)

        // Simulate inline YouTube <script> assigning ytInitialPlayerResponse right after document_start
        ctx.evaluateScript("""
            globalThis.ytInitialPlayerResponse = {
                adPlacements: [{ ad: 1 }],
                playerAds: [{ ad: 2 }],
                adSlots: [{ ad: 3 }],
                videoDetails: { videoId: "abc123" }
            };
        """)
        #expect(ctx.evaluateScript("globalThis.ytInitialPlayerResponse.adPlacements === undefined")?.toBool() == true)
        #expect(ctx.evaluateScript("globalThis.ytInitialPlayerResponse.playerAds === undefined")?.toBool() == true)
        #expect(ctx.evaluateScript("globalThis.ytInitialPlayerResponse.adSlots === undefined")?.toBool() == true)
        #expect(ctx.evaluateScript("globalThis.ytInitialPlayerResponse.videoDetails.videoId === 'abc123'")?.toBool() == true)
        // Outside YouTube the script leaves the page alone, even if registered too broadly
        let other = try #require(JSContext())
        other.evaluateScript("globalThis.location = { hostname: 'notyoutube.com' };")
        other.evaluateScript(source)
        other.evaluateScript("var kept = JSON.parse('{\"adPlacements\":[1]}');")
        #expect(other.exception == nil)
        #expect(other.evaluateScript("Array.isArray(kept.adPlacements)")?.toBool() == true)
    }

    @Test("YouTube's own responses lose their ads, while its samples for finding ad blockers stay whole")
    func youtubeSelfTestsSeeNoBlocker() throws {
        let script = { (name: String) in try String(contentsOf: webExtensionResourcesURL.appendingPathComponent(name), encoding: .utf8) }
        let ctx = try #require(JSContext())
        ctx.evaluateScript(Self.youTubeBrowserStubs)
        ctx.evaluateScript("""
            var body = '';
            globalThis.fetch = async () => new Response(body);
            var got = async (input, text) => { body = text; return JSON.stringify(await (await fetch(input)).json()); };
            var player = '{"adPlacements":[1],"playerAds":[2],"adSlots":[3],"videoDetails":{"videoId":"a"}}';
            var results = {}, listening = 0;
        """)
        // The lists' rules for YouTube run on the same page and must not give Aspis away either.
        ctx.evaluateScript(try script("page-scriptlets.js"))
        ctx.evaluateScript("""
            const run = (name, args) => globalThis.__aspisTestScriptlets.runScriptlet(name, args);
            run("json-prune", ["playerResponse.adPlacements adPlacements playerAds adSlots important"]);
            run("json-prune", ["entries.[-].command.reelWatchEndpoint.adClientParams.isAd"]);
            run("json-prune", ["banner"]);
            run("json-prune-fetch-response", ["adPlacements playerAds adSlots", "", "propsToMatch", "url:/youtubei/v1/player"]);
        """)
        ctx.evaluateScript(try script("scriptlets-youtube.js"))
        #expect(ctx.exception == nil)
        ctx.evaluateScript("""
            (async () => {
                const claimed = new Request("data:application/json,x");
                Object.defineProperty(claimed, "url", { value: "https://www.youtube.com/youtubei/v1/player" });
                results.parsed = JSON.stringify(JSON.parse(player)) === player;
                results.responseJSON = JSON.stringify(await new Response(player).json()) === player;
                results.claimed = await got(claimed, player) === player;
                results.otherHost = await got("https://example.com/youtubei/v1/player", player) === player;
                results.otherRule = JSON.stringify(JSON.parse('{"banner":1,"a":2}'));
                results.player = await got("/youtubei/v1/player?key=1", player);
                results.request = await got(new Request("https://www.youtube.com/youtubei/v1/player"), player);
                results.watch = await got("/youtubei/v1/get_watch", '[{"playerResponse":{"adPlacements":[1],"videoDetails":{}}},{"response":{"adSlots":[2]}}]');
                results.shorts = await got("/youtubei/v1/reel/reel_watch_sequence", '{"entries":[{"command":{"reelWatchEndpoint":{"adClientParams":{"isAd":true}}}},{"command":{}}]}');
                await Promise.resolve().then(() => { listening += "onAbnormalityDetected".length; });
                await Promise.resolve().then(() => { listening += 1; });
                results.listening = listening;
            })().catch((error) => { results.error = String(error); });
        """)
        for name in ["parsed", "responseJSON", "claimed", "otherHost"] {
            #expect(ctx.evaluateScript("results.\(name)")?.toBool() == true, "\(name)")
        }
        let stripped = #"{"videoDetails":{"videoId":"a"}}"#
        #expect(ctx.evaluateScript("results.player")?.toString() == stripped)
        #expect(ctx.evaluateScript("results.request")?.toString() == stripped)
        #expect(ctx.evaluateScript("results.watch")?.toString() == #"[{"playerResponse":{"videoDetails":{}}},{"response":{}}]"#)
        #expect(ctx.evaluateScript("results.shorts")?.toString() == #"{"entries":[{"command":{}}]}"#)
        #expect(ctx.evaluateScript("results.otherRule")?.toString() == #"{"a":2}"#)
        // The page never starts to listen for the player's suspicion; other callbacks run.
        #expect(ctx.evaluateScript("results.listening")?.toInt32() == 1)
        #expect(ctx.evaluateScript("results.error === undefined")?.toBool() == true)
    }

    @Test("scriptlets-youtube.js asks for playback without an ad slot, and gives way when YouTube refuses")
    func youtubePlayerRequestsReserveNoAdSlot() throws {
        let source = try String(contentsOf: webExtensionResourcesURL.appendingPathComponent("scriptlets-youtube.js"), encoding: .utf8)
        let ctx = try #require(JSContext())
        ctx.evaluateScript(Self.youTubeBrowserStubs)
        ctx.evaluateScript("""
            var loads = [], playing = "v1", time = 0, status = "UNPLAYABLE", stuck = false;
            globalThis.document = { hidden: false, getElementById: () => ({
                getVideoData: () => ({ video_id: playing }), getCurrentTime: () => time,
                getPlayerStateObject: () => ({ isBuffering: stuck }), getVideoLoadedFraction: () => 0,
                loadVideoById: (id, start) => loads.push([id, start])
            }) };
            var timers = new Map(), nextTimer = 1;
            globalThis.setInterval = (run) => { timers.set(nextTimer, run); return nextTimer++; };
            globalThis.clearInterval = (id) => timers.delete(id);
            globalThis.setTimeout = (run) => run();
            var tick = () => { for (const run of [...timers.values()]) run(); };
            var ads = "";
            globalThis.fetch = async () => new Response(`{"playabilityStatus":{"status":"${status}"}${ads}}`);
            var context = () => ({ client: { clientName: "WEB", userAgent: "Mozilla/5.0 (Macintosh; X) Safari" } });
            var request = (id) => JSON.stringify({ videoId: id, context: context(), attestationRequest: {}, playbackContext: { contentPlaybackContext: { referer: "r" } } });
            /// What identifies the way a request asks: its parameters, or the screen it claims to come from.
            var way = (text) => { const sent = JSON.parse(text); return sent.params ?? sent.context.client.clientScreen ?? "none"; };
            var ask = async (id) => { const sent = way(request(id)); await fetch("https://www.youtube.com/youtubei/v1/player?a=1"); return sent; };
        """)
        ctx.evaluateScript(source)
        #expect(ctx.exception == nil)

        // A page that arrives with an ad slot loads its video again from the same moment; one without does not.
        ctx.evaluateScript("ytInitialPlayerResponse = { videoDetails: { videoId: 'v1' } };")
        #expect(ctx.evaluateScript("loads.length")?.toInt32() == 0)
        ctx.evaluateScript("""
            ytInitialPlayerResponse = { adSlots: [1], videoDetails: { videoId: "v1" }, playerConfig: { playbackStartConfig: { startSeconds: 95 } } };
            tick();
        """)
        #expect(ctx.evaluateScript("JSON.stringify(loads)")?.toString() == "[[\"v1\",95]]")
        // A video that already plays, or another one, is left alone.
        ctx.evaluateScript("time = 30; ytInitialPlayerResponse = { adSlots: [1], videoDetails: { videoId: 'v1' } }; tick(); time = 0;")
        ctx.evaluateScript("ytInitialPlayerResponse = { adSlots: [1], videoDetails: { videoId: 'v2' } }; tick();")
        #expect(ctx.evaluateScript("loads.length")?.toInt32() == 1)

        // Each refusal moves on to the next way, and in the end to an unchanged request.
        ctx.evaluateScript("var asked = []; (async () => { for (let i = 0; i < 5; i++) { asked.push(await ask('v1')); await null; tick(); } })();")
        #expect(ctx.evaluateScript("asked.join()")?.toString() == "eAFgAQ,oAEBogYBLg,CHANNEL,none,none")
        #expect(ctx.evaluateScript("loads.length")?.toInt32() == 4)
        // So does an answer that has an ad slot all the same, also one that a rule of the lists renamed. Then it stays
        // with the last way, because the unchanged request brings the ad back.
        ctx.evaluateScript("""
            status = 'OK'; ads = ',"no_ads":[{"adSlotRenderer":{}}]'; playing = 'v4'; loads = []; asked = [];
            (async () => {
                for (let i = 0; i < 4; i++) { asked.push(await ask('v4')); await null; tick(); ads = ',"adSlots":[{"adSlotRenderer":{}}]'; }
            })();
        """)
        #expect(ctx.evaluateScript("asked.join() + loads.length")?.toString() == "eAFgAQ,oAEBogYBLg,CHANNEL,CHANNEL2")
        // The way that works is the first one for the next video.
        ctx.evaluateScript("ads = ''; playing = 'v1'; var other; ask('v4').then(() => ask('v2')).then((p) => { other = p; });")
        #expect(ctx.evaluateScript("other")?.toString() == "CHANNEL")
        // Other requests are not affected.
        #expect(ctx.evaluateScript("JSON.stringify({ videoId: 'v2' })")?.toString() == "{\"videoId\":\"v2\"}")
        // A preview of a video keeps its own parameters.
        #expect(ctx.evaluateScript("JSON.parse(JSON.stringify({ videoId: 'v2', params: 'own', playbackContext: { contentPlaybackContext: {} } })).params")?.toString() == "own")
        // An accepted video of which nothing arrives is asked for in the next way, but not without any.
        ctx.evaluateScript("""
            playing = 'v3'; stuck = true; loads = []; asked = [way(request('v3'))];
            ytInitialPlayerResponse = { adSlots: [1], videoDetails: { videoId: 'v3' } };
            for (let i = 0; i < 4; i++) { tick(); asked.push(way(request('v3'))); }
            stuck = false;
        """)
        #expect(ctx.evaluateScript("asked.join()")?.toString() == "CHANNEL,eAFgAQ,oAEBogYBLg,oAEBogYBLg,oAEBogYBLg")
        ctx.evaluateScript("location.pathname = '/shorts/v2';")
        #expect(ctx.evaluateScript("way(request('v2'))")?.toString() == "none")
        #expect(ctx.exception == nil)
    }

    @Test("The rules of the lists decide how YouTube is asked, whichever script comes first", arguments: [true, false])
    func youtubeRequestsFollowTheLists(rulesFirst: Bool) throws {
        let script = { (name: String) in try String(contentsOf: webExtensionResourcesURL.appendingPathComponent(name), encoding: .utf8) }
        let ctx = try #require(JSContext())
        ctx.evaluateScript(Self.youTubeBrowserStubs)
        ctx.evaluateScript(try script("page-scriptlets.js"))
        // The form of the current rules, with a new value, a new marker, and a field no version of Aspis knows
        let rules = #"""
            const rule = (query) => globalThis.__aspisTestScriptlets.runScriptlet("trusted-edit-inbound-object", ["JSON.stringify", "0", query]);
            rule('[?.attestationRequest][?.context.client.userAgent*="eafg"]+={"params":"newValue"}');
            rule('[?.attestationRequest][?.context.client.userAgent*="zz99"].playbackContext.contentPlaybackContext+={"newField":true}');
            rule('[?.attestationRequest][?.context.client.userAgent=/zz99|eafg|oaeb/].playbackContext.contentPlaybackContext.referer=repl({"regex":"$","replacement":"#mark"})');
            globalThis.__aspisTestScriptlets.runScriptlet("set-constant", ["ytInitialPlayerResponse.other", "false"]);
            """#
        if rulesFirst { ctx.evaluateScript(rules) }
        ctx.evaluateScript(try script("scriptlets-youtube.js"))
        if !rulesFirst { ctx.evaluateScript(rules) }
        ctx.evaluateScript(#"""
            var body = { videoId: "v1", context: { client: { clientName: "WEB", userAgent: "Mozilla/5.0 (Mac) Safari" } }, attestationRequest: {}, playbackContext: { contentPlaybackContext: { referer: "r" } } };
            var before = JSON.stringify({ ...body, videoId: undefined });
            """#)
        // "oaeb" only marks the referer here, so it is no way to ask.
        let marked = #""context":{"client":{"clientName":"WEB","userAgent":"Mozilla/5.0 (Mac) Safari"}},"attestationRequest":{},"playbackContext":{"contentPlaybackContext":{"referer":"r#mark""#
        #expect(ctx.evaluateScript("JSON.stringify(body)")?.toString() == #"{"videoId":"v1",\#(marked)}},"params":"newValue"}"#)
        // A marker that is new in the lists comes first. Anything but plain short text is ignored.
        ctx.evaluateScript(#"JSON.stringify({ aspisPlayerMarkers: ["eafg", "zz99", 5, "no spaces", '"'] });"#)
        #expect(ctx.evaluateScript("JSON.stringify(body)")?.toString() == #"{"videoId":"v1",\#(marked),"newField":true}}}"#)
        ctx.evaluateScript("JSON.stringify({ aspisPlayerMarkers: [{}] });")
        #expect(ctx.evaluateScript("JSON.stringify(body)")?.toString().contains("newField") == true)
        // The page's own object stays as it was, and so does a request that is not for playing a video.
        #expect(ctx.evaluateScript("JSON.stringify({ ...body, videoId: undefined }) === before")?.toBool() == true)
        // Both traps on the page's first response work: the ad goes, and the rule's value is set.
        ctx.evaluateScript("ytInitialPlayerResponse = { adSlots: [1], other: true };")
        #expect(ctx.evaluateScript("JSON.stringify(ytInitialPlayerResponse.adSlots ?? null) + ytInitialPlayerResponse.other")?.toString() == "nullfalse")
        #expect(ctx.exception == nil)
    }

    @Test("procedural.js is idempotent on :style(), leaks zero data-aspis-hidden attributes, and protects <html>")
    func proceduralRuntimeStealthIdempotencyAndRootSafety() throws {
        let root = webExtensionResourcesURL
        let source = try ["matching.js", "procedural.js"].map { try String(contentsOf: root.appendingPathComponent($0), encoding: .utf8) }.joined(separator: "\n")
        let context = try #require(JSContext())
        context.exception = nil

        context.evaluateScript("""
            var htmlEl = {
                tagName: "HTML", isConnected: true, dataset: {}, hiddenApplied: false,
                style: { setProperty: function(k, v) { if (k === "display" && v === "none") htmlEl.hiddenApplied = true; } }
            };
            var badgeEl = {
                tagName: "SPAN", isConnected: true, dataset: {}, hiddenApplied: false, styleCalls: 0,
                style: { setProperty: function(k, v) { badgeEl.styleCalls++; if (k === "display" && v === "none") badgeEl.hiddenApplied = true; } }
            };
            var bannerEl = {
                tagName: "DIV", isConnected: true, dataset: {}, styleCalls: 0,
                style: { setProperty: function(k, v) { bannerEl.styleCalls++; bannerEl._lastProp = k + ":" + v; } }
            };
            var articleEl = {
                tagName: "ARTICLE", textContent: "Sponsored post", isConnected: true, dataset: {}, hiddenApplied: false,
                style: { setProperty: function(k, v) { if (k === "display" && v === "none") articleEl.hiddenApplied = true; } },
                querySelectorAll: function(sel) { return sel === ":scope > .ad-badge" ? [badgeEl] : []; }
            };
            globalThis.location = { pathname: "/article/123", search: "" };
            globalThis.document = {
                documentElement: htmlEl,
                body: { isConnected: true, dataset: {}, style: { setProperty: function() {} } },
                querySelectorAll: function(sel) {
                    if (sel === "article") return [articleEl];
                    if (sel === ".banner") return [bannerEl];
                    return [];
                }
            };
        """)
        context.evaluateScript(source)
        #expect(context.exception == nil, "Load error: \(context.exception?.toString() ?? "")")

        // 1. Empty baseSelector + matches-path MUST NOT hide <html>
        context.evaluateScript("""
            globalThis.AspisProcedural.applyProceduralRules([
                { raw: "bad", baseSelector: "", steps: [{ op: "matches-path", arg: "/article" }] }
            ]);
        """)
        #expect(context.evaluateScript("htmlEl.hiddenApplied")?.toBool() == false)

        // 2. Trailing combinator `select` hides ONLY `.ad-badge`, leaves `<article>` untouched, AND sets ZERO dataset.aspisHidden fingerprint!
        context.evaluateScript("""
            var rules = [{
                raw: "article:has-text(Sponsored) > .ad-badge",
                baseSelector: "article",
                steps: [{ op: "has-text", arg: "Sponsored" }, { op: "select", arg: "> .ad-badge" }]
            }];
            globalThis.AspisProcedural.applyProceduralRules(rules);
            globalThis.AspisProcedural.applyProceduralRules(rules); // Second pass must be idempotent
        """)
        #expect(context.evaluateScript("badgeEl.hiddenApplied === true && badgeEl.styleCalls === 1")?.toBool() == true)
        #expect(context.evaluateScript("badgeEl.dataset.aspisHidden === undefined")?.toBool() == true)
        #expect(context.evaluateScript("articleEl.hiddenApplied === false")?.toBool() == true)

        // 3. `:style(...)` is idempotent across repeated 150ms mutation passes
        context.evaluateScript("""
            var styleRule = [{ raw: ".banner:style(opacity: 0 !important)", baseSelector: ".banner", steps: [{ op: "style", arg: "opacity: 0 !important" }] }];
            globalThis.AspisProcedural.applyProceduralRules(styleRule);
            globalThis.AspisProcedural.applyProceduralRules(styleRule);
            globalThis.AspisProcedural.applyProceduralRules(styleRule);
        """)
        #expect(context.evaluateScript("bannerEl.styleCalls === 1 && bannerEl._lastProp === 'opacity:0'")?.toBool() == true)
    }

    @Test("A procedural pattern with the flag g or y starts anew for each element")
    func proceduralPatternsKeepNoPosition() throws {
        let context = try #require(JSContext())
        context.evaluateScript("""
            const hidden = [];
            const items = ["ad 1", "ad 2", "ad 3", "text"].map((text) => ({
                textContent: text, isConnected: true, getAttributeNames: () => ["title"], getAttribute: () => text,
                style: { setProperty() { hidden.push(text); } }
            }));
            globalThis.getComputedStyle = (el) => ({ getPropertyValue: () => el.textContent });
            globalThis.document = { querySelectorAll: () => items };
        """)
        for file in ["matching.js", "procedural.js"] {
            context.evaluateScript(try String(contentsOf: webExtensionResourcesURL.appendingPathComponent(file), encoding: .utf8))
        }
        for flag in ["g", "y"] {
            for (op, arg) in [("has-text", "/ad/"), ("matches-attr", "title=/ad/"), ("matches-css", "content: /ad/")] {
                context.evaluateScript("""
                    hidden.length = 0;
                    AspisProcedural.applyProceduralRules([{ raw: "", baseSelector: "i", steps: [{ op: "\(op)", arg: "\(arg)\(flag)" }, { op: "style", arg: "\(op)-\(flag): 1" }] }]);
                """)
                #expect(context.evaluateScript("hidden.join()")?.toString() == "ad 1,ad 2,ad 3", "\(op) with \(flag)")
            }
        }
        #expect(context.exception == nil)
    }
    #endif

    @Test("A hidden part can be shown again, whether Safari's rule holds it alone or with others", arguments: [false, true])
    func hiddenPartsCanBeShownAgain(isCompiledByTheApp: Bool) async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("aspis-webext-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = AspisStore(container: AppGroupContainer(baseURL: dir))
        let handler = WebExtensionNativeMessageHandler(store: store, safariCoordinator: StubSafariCoordinator())
        func invoke(_ msg: [String: String]) async throws -> [String: Any] {
            await handler.handleMessageResponse(msg).dictionary
        }
        func parts(on website: String) async throws -> [[String: String]] {
            try #require(try await invoke(["action": "getBundle"])["hiddenParts"] as? [[String: String]]).filter { $0["website"] == website }
        }
        func rules(on website: String) async throws -> [String] { try await parts(on: website).compactMap { $0["rule"] } }
        func hiddenBySafari() async throws -> Set<String> {
            let data = try Data(contentsOf: await store.compiledSlotURL(for: .custom))
            return Set(try JSONDecoder().decode([SafariContentBlockerRule].self, from: data)
                .filter { $0.trigger.urlFilter.contains("hidden") }.compactMap(\.action.selector)
                .flatMap(CSSSelectorValidator.splitList))
        }

        _ = try await invoke(["action": "getBundle"])
        let commas = #"hidden.test##div[aria-label="a, .b, c"]"#
        let picked = ["hidden.test##.a", commas, "hidden.test##.b"]
        for rule in picked + ["other.test##.x"] {
            let added = try await invoke(["action": "addCustomRule", "rule": rule, "hostname": String(rule.prefix { $0 != "#" })])
            #expect(added["ok"] as? Bool == true, "\(rule)")
        }
        try await store.mutateConfiguration { $0.customRulesText += "\n! note\nhidden.test#@#.y\n||hidden.test/ad^" }
        if isCompiledByTheApp {
            _ = try await SmartListUpdater(store: store).compileLocal(forceReloadAll: false)
        }

        #expect(try await rules(on: "hidden.test") == picked.reversed())
        let elsewhere = try await invoke(["action": "showHiddenPart", "rule": "other.test##.x", "hostname": "hidden.test"])
        #expect(elsewhere["ok"] as? Bool == false)

        for (rule, left) in [(picked[2], [picked[1], picked[0]]), (commas, [picked[0]]), (picked[0], [])] {
            let shown = try await invoke(["action": "showHiddenPart", "rule": rule, "hostname": "hidden.test"])
            #expect(shown["ok"] as? Bool == true)
            #expect(try await rules(on: "hidden.test") == left)
            #expect(try await hiddenBySafari() == Set(left.map { String($0.dropFirst("hidden.test##".count)) }))
        }

        // The picker says what it was, and that comes back in words until the part is shown again.
        for (kind, isKnown) in [("image", true), ("nonsense", false)] {
            let message = ["action": "addCustomRule", "rule": "hidden.test##.a", "hostname": "hidden.test", "kind": kind, "text": "Get\n our app"]
            #expect(try await invoke(message)["ok"] as? Bool == true)
            let part = try #require(try await parts(on: "hidden.test").first)
            #expect(try #require(part["title"]).contains("Get our app") == isKnown && part["detail"]?.isEmpty == false)
            _ = try await invoke(["action": "showHiddenPart", "rule": "hidden.test##.a", "hostname": "hidden.test"])
            #expect(await store.loadConfiguration().hiddenPartNotes.isEmpty)
        }
        let text = await store.loadConfiguration().customRulesText
        #expect(text == "other.test##.x\n! note\nhidden.test#@#.y\n||hidden.test/ad^")
    }

    @Test("WebExtensionNativeMessageHandler enforces security boundaries, ancestor unpause, and fast incremental patching")
    func nativeMessageHandlerSecurityAndIncrementalPatching() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("aspis-webext-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = AspisStore(container: AppGroupContainer(baseURL: dir))
        let handler = WebExtensionNativeMessageHandler(
            store: store,
            safariCoordinator: StubSafariCoordinator(),
            buildFlavor: .personal
        )

        func invoke(_ msg: [String: String]) async throws -> [String: Any] {
            await handler.handleMessageResponse(msg).dictionary
        }

        // 1. Initial getBundle compiles starter lists & returns full bundle
        let initial = try await invoke(["action": "getBundle", "currentHash": ""])
        #expect((initial["ok"] as? Bool) == true)
        #expect((initial["unchanged"] as? Bool) == false)
        let hash = try #require(initial["hash"] as? String)
        #expect(!hash.isEmpty)
        #expect((initial["activeScriptletRules"] as? Int ?? 0) > 0)

        // 2. Second getBundle with matching hash hits fast config-hash path and returns unchanged = true
        let cached = try await invoke(["action": "getBundle", "currentHash": hash])
        #expect((cached["unchanged"] as? Bool) == true)
        #expect(cached["bundle"] == nil)

        // 3. toggleAllowlist adds parent `example.com` and then unpauses cleanly when toggled from `sub.example.com`!
        let paused = try await invoke(["action": "toggleAllowlist", "domain": "www.example.com"])
        #expect((paused["ok"] as? Bool) == true)
        #expect((paused["isAllowlisted"] as? Bool) == true)

        // Verify incremental patch inserted `*example.com` into slot-ads.json
        let adsURL = await store.compiledSlotURL(for: .ads)
        let adsAfterPause = try JSONDecoder().decode([SafariContentBlockerRule].self, from: try Data(contentsOf: adsURL))
        #expect(adsAfterPause.last?.trigger.ifDomain == ["*example.com"])

        // Toggling subdomain `sub.example.com` MUST unpause by removing ancestor `example.com` (never trapping user paused!)
        let resumedFromSub = try await invoke(["action": "toggleAllowlist", "domain": "sub.example.com"])
        #expect((resumedFromSub["ok"] as? Bool) == true)
        #expect((resumedFromSub["isAllowlisted"] as? Bool) == false)
        let cfgAfterResume = await store.loadConfiguration()
        #expect(!cfgAfterResume.allowlistedDomains.contains("example.com"))
        #expect(!cfgAfterResume.allowlistedDomains.contains("sub.example.com"))

        // 4. addCustomRule validates, patches `.custom` incrementally, and rejects malicious/cross-domain/scriptlet inputs
        try await store.mutateConfiguration { $0.customRulesText = "##.generic\n@@||example.com^$generichide" }
        _ = try await SmartListUpdater(store: store).compileLocal()
        let added = try await invoke(["action": "addCustomRule", "rule": "example.com##.sticky-ad", "hostname": "www.example.com"])
        #expect((added["ok"] as? Bool) == true)
        let cfg = await store.loadConfiguration()
        #expect(cfg.customRulesText.contains("example.com##.sticky-ad"))

        let customURL = await store.compiledSlotURL(for: .custom)
        let customRules = try JSONDecoder().decode([SafariContentBlockerRule].self, from: try Data(contentsOf: customURL))
        let hide = try #require(customRules.firstIndex { $0.action.selector?.contains(".sticky-ad") == true })
        let sparing = try #require(customRules.lastIndex { $0.action.type == .ignorePreviousRules && $0.trigger.ifDomain?.contains("*example.com") == true })
        #expect(sparing < hide, "`$generichide` must not show the part again")

        // Hiding a part while the own rules rest turns them on again. The extension adds only the new one, and the app the others.
        _ = try await store.mutateConfiguration { $0.usesOwnRules = false }
        _ = try await SmartListUpdater(store: store, catalog: []).compileLocal()
        #expect(try !String(contentsOf: customURL, encoding: .utf8).contains(".sticky-ad"))
        let addedWhileOff = try await invoke(["action": "addCustomRule", "rule": "example.com##.late-ad", "hostname": "example.com"])
        #expect((addedWhileOff["ok"] as? Bool) == true)
        #expect(await store.loadConfiguration().usesOwnRules)
        #expect(try String(contentsOf: customURL, encoding: .utf8).contains(".late-ad"))
        #expect(try await SmartListUpdater(store: store, catalog: []).compileIfNeeded() != nil)
        let allOwn = try String(contentsOf: customURL, encoding: .utf8)
        #expect(allOwn.contains(".sticky-ad") && allOwn.contains(".late-ad"))

        // Reject wildcards, bare tags, scriptlets, CR injection, and cross-domain rules from Web Extension
        for badMsg: [String: String] in [
            ["action": "addCustomRule", "rule": "   "],
            ["action": "addCustomRule", "rule": "*"],
            ["action": "addCustomRule", "rule": "@@*"],
            ["action": "addCustomRule", "rule": "##*"],
            ["action": "addCustomRule", "rule": "example.com##body", "hostname": "example.com"],
            ["action": "addCustomRule", "rule": "example.com##+js(set, a, 1)", "hostname": "example.com"],
            ["action": "addCustomRule", "rule": "bank.com##.login", "hostname": "evil.com"],
            ["action": "addCustomRule", "rule": "example.com##.ad\rexample.com##.x", "hostname": "example.com"]
        ] {
            let resp = try await invoke(badMsg)
            #expect((resp["ok"] as? Bool) == false, "Expected rejection for: \(badMsg)")
        }

        // 5. classifyElements filters out bare tags & <form> candidates and enforces hostname-scoped cosmetics
        let candidates: [DOMElementCandidate] = [
            DOMElementCandidate(
                selector: "#onetrust-consent-sdk",
                tagName: "div",
                idAttr: "onetrust-consent-sdk",
                classNames: ["cookie-banner"],
                textSnippet: "Accept all cookies",
                ariaRole: "dialog",
                isFixedOrSticky: true,
                zIndex: 9999,
                viewportCoveragePercent: 30
            ),
            DOMElementCandidate(
                selector: "section",
                tagName: "section",
                classNames: ["cookie-banner"],
                textSnippet: "Accept all cookies",
                ariaRole: "dialog",
                isFixedOrSticky: true,
                zIndex: 9999,
                viewportCoveragePercent: 30
            ),
            DOMElementCandidate(
                selector: "form.login-cookie",
                tagName: "form",
                classNames: ["cookie-banner"],
                textSnippet: "Password login",
                ariaRole: "form",
                isFixedOrSticky: true,
                zIndex: 9999,
                viewportCoveragePercent: 30
            ),
            DOMElementCandidate(
                selector: "article.main-post",
                tagName: "article",
                classNames: ["main-post"],
                textSnippet: "Regular article paragraph text.",
                ariaRole: "main",
                isFixedOrSticky: false,
                zIndex: 0,
                viewportCoveragePercent: 60
            )
        ]
        var aiCfg = await store.loadConfiguration()
        aiCfg.aiSettings = AISettings(isEnabled: true, preferFoundationModels: false, allowWebExtensionPageScan: true, allowHeuristicFallback: true)
        try await store.saveConfiguration(aiCfg)

        let candidatesData = try JSONEncoder().encode(candidates)
        let candidatesJSON = try #require(String(data: candidatesData, encoding: .utf8))
        let scanResp = try await invoke([
            "action": "classifyElements",
            "hostname": "news.example.com",
            "candidatesJSON": candidatesJSON
        ])
        #expect((scanResp["ok"] as? Bool) == true)
        let findings = try #require(scanResp["findings"] as? [[String: Any]])
        // Bare `section` and `<form>` were filtered out; only `#onetrust-consent-sdk` remains!
        #expect(findings.count == 1)
        #expect((findings.first?["suggestedRule"] as? String) == "news.example.com###onetrust-consent-sdk")

        // 6. Disabling allowWebExtensionPageScan blocks classifyElements cleanly
        aiCfg.aiSettings.allowWebExtensionPageScan = false
        try await store.saveConfiguration(aiCfg)
        let blockedScan = try await invoke([
            "action": "classifyElements",
            "hostname": "news.example.com",
            "candidatesJSON": candidatesJSON
        ])
        #expect((blockedScan["ok"] as? Bool) == false)
        #expect((blockedScan["disabled"] as? Bool) == true)
    }

    #if os(macOS) && canImport(WebKit)
    @Test("Every Safari Layer 1 rule authored by HeuristicLocalAIEngine compiles cleanly in real WKContentRuleListStore")
    @MainActor
    func aiAuthoredRulesCompileInRealWebKit() async throws {
        let engine = HeuristicLocalAIEngine()
        let prompts = [
            "Hide cookie banners on news.example.com",
            "Remove sticky promo banners on blog.example.com",
            "Allow scripts from js.stripe.com on shop.example.com",
            "Block third-party scripts from tracker.bad.test on news.example.com"
        ]
        let allRules = prompts
            .flatMap { engine.authorRules(for: .init(prompt: $0)).suggestions }
            .filter { $0.layer == .safariNative }
            .map(\.rule)
            .joined(separator: "\n")

        let parsed = FilterParser().parse(allRules, listID: "ai-webkit-check", slot: .custom)
        let compiled = SafariRuleCompiler().compile(parsedLists: [parsed])
        let payload = try #require(compiled.payloads[.custom])
        #expect(payload.ruleCount > 0)

        let jsonString = try #require(String(data: payload.jsonData, encoding: .utf8))
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("aspis-ai-wk-\(UUID().uuidString)", isDirectory: true)
        let wkStore = try #require(WKContentRuleListStore(url: tempDir))
        let ruleList = try await wkStore.compileContentRuleList(
            forIdentifier: "aspis-ai-webkit-check",
            encodedContentRuleList: jsonString
        )
        #expect(ruleList != nil)
    }
    #endif
}
