// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import Foundation
import Testing
#if canImport(JavaScriptCore)
import JavaScriptCore

/// The scriptlets in `page-scriptlets.js`, with the arguments the uBlock Origin lists actually use.
/// Browser objects the scriptlets wrap (timers, window.open, cookies) are simple recorders here.
@Suite("Layer 2 — scriptlet semantics match uBlock Origin")
struct ScriptletSemanticsTests {

    private func context() throws -> JSContext {
        let source = try String(
            contentsOf: WebExtensionServiceWorkerTests.resourcesURL.appendingPathComponent("page-scriptlets.js"),
            encoding: .utf8
        )
        let ctx = try #require(JSContext())
        ctx.exceptionHandler = { _, exception in
            Issue.record("JavaScript exception: \(exception?.toString() ?? "?")")
        }
        ctx.evaluateScript("""
            globalThis.__timeouts = []; globalThis.__opened = []; globalThis.__cookies = [];
            globalThis.setTimeout = function setTimeout(cb, ms) { __timeouts.push(ms); return 1; };
            globalThis.setInterval = function setInterval(cb, ms) { __timeouts.push(ms); return 1; };
            globalThis.open = function open(...args) { __opened.push(args.join(" ")); return {}; };
            globalThis.location = { hostname: "www.example.com", href: "https://www.example.com/", reload() { globalThis.__reloaded = true; } };
        """)
        ctx.evaluateScript(source)
        // After the runtime: it exports its test hook only where no `document` exists.
        ctx.evaluateScript("""
            globalThis.document = {
              get cookie() { return __cookies.map((c) => c.split(";")[0]).join("; "); },
              set cookie(v) { __cookies.push(v); }
            };
        """)
        return ctx
    }

    private func run(_ ctx: JSContext, _ name: String, _ args: [String]) -> Bool {
        let json = String(decoding: try! JSONSerialization.data(withJSONObject: args), as: UTF8.self)
        return ctx.evaluateScript("__aspisTestScriptlets.runScriptlet(\(String(reflecting: name)), \(json))")?.toBool() ?? false
    }

    // MARK: Rules that share something

    @Test("Rules that wait for the same missing object all work once the page makes it, in any order")
    func trapsOnTheSameMissingParent() throws {
        let rules = [
            ("set-constant", ["app.ads", "false"]), ("abort-on-property-read", ["app.detect"]), ("abort-on-property-write", ["app.block"])
        ]
        for order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] {
            let ctx = try context()
            for index in order { #expect(run(ctx, rules[index].0, rules[index].1)) }
            ctx.evaluateScript("""
                const attempt = (f) => { try { return String(f()); } catch (e) { return e.constructor.name; } };
                app = { ads: true, detect: 1, block: 2, other: 3 };
                const result = [() => app.ads, () => app.detect, () => { app.block = 4; }, () => app.block, () => app.other].map(attempt).join();
            """)
            #expect(ctx.evaluateScript("result")?.toString() == "false,ReferenceError,ReferenceError,2,3", "order \(order)")
        }
    }

    @Test("Two rules for the same property of a missing object never make the page fail when it makes that object")
    func trapsOnTheSameProperty() throws {
        let ctx = try context()
        #expect(run(ctx, "abort-on-property-read", ["app.detect"]))
        #expect(run(ctx, "abort-on-property-read", ["app.detect"]))
        #expect(run(ctx, "set-constant", ["app.detect.found", "false"]))
        ctx.evaluateScript("app = { detect: 1, other: 3 }; app = app || {}; let aborted = false; try { app.detect; } catch { aborted = true; }")
        #expect(ctx.evaluateScript("aborted && app.other === 3")?.toBool() == true)
    }

    @Test("A pattern with the flag g or y starts anew for each script and each cookie")
    func patternsKeepNoPosition() throws {
        for flag in ["g", "y"] {
            let ctx = try context()
            ctx.evaluateScript("""
                globalThis.HTMLScriptElement = class { constructor(text) { this.textContent = text; this.src = "ads.js"; } };
                document.currentScript = null; globalThis.target = 1;
                __cookies.push("ad_1=1", "ad_2=1", "ad_3=1", "keep=1");
            """)
            #expect(run(ctx, "abort-current-script", ["target", "/ad/\(flag)", "/ads/\(flag)"]))
            ctx.evaluateScript("""
                const aborts = ["ad();", "ad();", "ad();", "fine();"].map((text) => {
                    document.currentScript = new HTMLScriptElement(text);
                    try { target; return 0; } catch { return 1; }
                }).join("");
            """)
            #expect(ctx.evaluateScript("aborts")?.toString() == "1110")
            #expect(run(ctx, "remove-cookie", ["/ad_/\(flag)"]))
            let expired = ctx.evaluateScript("[...new Set(__cookies.filter((c) => c.includes('1970')).map((c) => c.split('=')[0]))].join()")
            #expect(expired?.toString() == "ad_1,ad_2,ad_3")
        }
    }

    // MARK: JSONPath queries of the `edit` scriptlets

    /// Edits `json` through `trusted-edit-inbound-object` (or the plain form) on `JSON.stringify`.
    private func edit(_ json: String, _ query: String, trusted: Bool = true) throws -> String? {
        let ctx = try context()
        guard run(ctx, trusted ? "trusted-edit-inbound-object" : "edit-inbound-object", ["JSON.stringify", "0", query]) else { return nil }
        return ctx.evaluateScript("JSON.stringify(\(json))")?.toString()
    }

    @Test("JSONPath queries choose, remove and change what uBlock Origin documents", arguments: [
        // Filters of the older form test the object itself, as the YouTube rules use them
        (#"{"a":1,"ua":"x; oaeb"}"#, #"[?.a][?.ua*="oaeb"]+={"params":"p"}"#, #"{"a":1,"ua":"x; oaeb","params":"p"}"#),
        (#"{"a":1,"ua":"x"}"#, #"[?.a][?.ua*="oaeb"]+={"params":"p"}"#, #"{"a":1,"ua":"x"}"#),
        (#"{"c":{"n":"WEB"}}"#, #".c[?.n=="WEB"]+={"s":"CHANNEL"}"#, #"{"c":{"n":"WEB","s":"CHANNEL"}}"#),
        (#"{"x":[{"contents":[{"ad":1},{"b":2},{"ad":3}]}]}"#, "..contents.*[?.ad]", #"{"x":[{"contents":[{"b":2}]}]}"#),
        (#"{"p":{"url":"/a?list=1"}}"#, #"[?!..url*="list="]+={"n":1}"#, #"{"p":{"url":"/a?list=1"}}"#),
        (#"{"p":{"url":"/a"}}"#, #"[?!..url*="list="]+={"n":1}"#, #"{"p":{"url":"/a"},"n":1}"#),
        (#"{"r":"https://y/"}"#, ##"[?.r=/^https/].r=repl({"regex":"(?:#mark)?$","replacement":"#mark"})"##, ##"{"r":"https://y/#mark"}"##),
        (#"{"r":"abc"}"#, #".r=repl({"pattern":"b","replacement":"-"})"#, #"{"r":"a-c"}"#),
        (#"{"r":"A1"}"#, #".r=repl({"regex":"/a/i","replacement":""})"#, #"{"r":"1"}"#),
        // RFC 9535: a filter chooses children
        (#"{"book":[{"p":5},{"p":12},{"q":1}]}"#, "v2:$..book[?@.p>10]", #"{"book":[{"p":5},{"q":1}]}"#),
        (#"{"book":[{"p":5},{"p":22}]}"#, "v2:$..book[?@.p>20].p=0", #"{"book":[{"p":5},{"p":0}]}"#),
        (#"{"a":[1,5,9]}"#, "$.a[?@>=5]", #"{"a":[1]}"#),
        (#"{"a":[{"t":"x"},{"t":"y"},{}]}"#, #"$.a[?@.t!="x"]"#, #"{"a":[{"t":"x"}]}"#),
        // Selectors
        (#"{"o":{"j j":1,"k":2}}"#, "$.o['j j']", #"{"o":{"k":2}}"#),
        (#"{"a":[1,2,3]}"#, "$.a[-1]", #"{"a":[1,2]}"#),
        (#"{"a":[1,2,3]}"#, "$.a[0]", #"{"a":[2,3]}"#),
        (#"{"a":{"x":1,"y":2,"z":3}}"#, #"$.a["x","z"]"#, #"{"a":{"y":2}}"#),
        (#"{"adv_a":1,"b":2}"#, "v2:$./^adv_/", #"{"b":2}"#),
        (#"{"a":[1,2]}"#, ".a.*", #"{"a":[]}"#),
        (#"{"a":[1,2]}"#, ".a.length", #"{"a":[1,2]}"#),
        // Only what is there is changed, and an assigned value may contain anything
        (#"{"b":1}"#, ".ads=false", #"{"b":1}"#),
        (#"{"ads":true}"#, #".ads={"x":"=;]"}"#, #"{"ads":{"x":"=;]"}}"#)
    ])
    func jsonPathEdits(object: String, query: String, expected: String) throws {
        #expect(try edit(object, query) == expected)
    }

    @Test("A query Aspis cannot run is refused when compiling and in the page alike")
    func jsonPathIsCheckedTheSameInSwiftAndJavaScript() throws {
        // The first ones are from the lists.
        let queries = [
            #"[?.attestationRequest][?.context.client.userAgent*="channel"].context.client[?.clientName=="WEB"]+={"clientScreen":"CHANNEL"}"#,
            ##"[?.attestationRequest][?.context.client.userAgent=/channel|oaeb|eafg|yaf4/].playbackContext.contentPlaybackContext.referer=repl({"regex":"(?:#reloadxhr)?$","replacement":"#reloadxhr"})"##,
            #"[?..playbackContext.contentPlaybackContext][?!.attestationRequest][?!.params^="YAHIAQ"]..client[?.clientName=="WEB"]+={"clientScreen":"CHANNEL"}"#,
            "..itemSectionRenderer.contents.*[?.adSlotRenderer]", #"..node[?.*.__typename=="SponsoredData"]"#,
            "v2:$.param_stores.*./^interstitial_/.value.shouldShow=false", #"$+={"ads_suppressed":true}"#, #".ads_mode="0""#,
            #"$.xplayerPluginSettings./^(ads|banner|bannerBottom)$/"#, ".bannerConfig..advertise.*", "$..durationInSeconds=0",
            #"$[?.operationName=="sendExperimentMeasurementReferences"].*"#, "[?.context.bidRequestId].*", ".streams.*.adUnits=[]",
            #"$.["onload","onerror"]"#, "v2:$..[/^b/]..price", "$..[?@.a]", "$[*]", ".a[?.b=/[/]x/i]", ".a-b", ".$a",
            // Refused: a function call, chains, the whole object, wrong syntax
            #"v2:$.["onload"]=call(["${obj}","removeAttribute","${key}"])"#, "=call([null,\"alert\"])", "v2:$.a;$.b", "$.a{1,}",
            "", "$", "v2:", "[?.a]", "$[?.a]", "abc", ".", "..", ".a.", ".a[", ".a[?", ".a[?]", ".a[?@]x", ".a[?.b!=1]", "v2:$.a[?.b]",
            "..[?.a]", ".a[?.b[?.c]]", ".a[?.b==]", ".a[?.b==x]", ".a[1:5]", ".a=", ".a=x", ".a+=1", ".a+=[1]", ".a~=1", ".a=repl({})",
            #".a=repl({"regex":"x"})"#, #".a=repl({"regex":"x","pattern":"x","replacement":""})"#, #".a["b""#, "$.a[?@.b>1 && @.c<2]"
        ]
        for query in queries {
            for trusted in [true, false] {
                let swift = JSONPathSyntax.accepts(query, trusted: trusted)
                let javaScript = try edit("{}", query, trusted: trusted) != nil
                #expect(javaScript == swift, "\(query), trusted: \(trusted), Swift says \(swift)")
            }
        }
        #expect(queries.prefix(21).allSatisfy { JSONPathSyntax.accepts($0, trusted: true) })
        #expect(!queries.dropFirst(21).contains { JSONPathSyntax.accepts($0, trusted: true) })
        // Without trust, a query can only remove something.
        #expect(queries.filter { JSONPathSyntax.accepts($0, trusted: false) }.allSatisfy { !$0.contains("={") && !$0.contains("=repl") })
    }

    @Test("edit-inbound-object edits a copy, at a position from the start or the end, and leaves cyclic objects alone")
    func editInboundObject() throws {
        let ctx = try context()
        ctx.evaluateScript("globalThis.api = { send(...args) { return args; } };")
        #expect(run(ctx, "edit-inbound-object", ["api.send", "-1", "..ad"]))
        #expect(!run(ctx, "edit-inbound-object", ["api.missing", "0", "..ad"]))
        #expect(!run(ctx, "edit-inbound-object", ["api.send", "", "..ad"]))
        ctx.evaluateScript("""
            const mine = { ad: 1, b: { ad: 2 } }; const got = api.send({ ad: 1 }, mine);
            const loop = { b: 1 }; loop.self = loop; const loopSent = api.send(loop)[0] === loop;
            const same = {}; const untouched = api.send(same)[0] === same;
        """)
        #expect(ctx.evaluateScript("JSON.stringify([got, mine])")?.toString() == #"[[{"ad":1},{"b":{}}],{"ad":1,"b":{"ad":2}}]"#)
        #expect(ctx.evaluateScript("loopSent && untouched")?.toBool() == true)
    }

    // MARK: webext-6

    @Test("nano boosters: omitted delay means 1000 ms, `*` any delay, boost clamped to 0.001–50")
    func nanoBoosterDefaults() throws {
        let ctx = try context()
        #expect(run(ctx, "nano-setTimeout-booster", ["countdown"]))
        ctx.evaluateScript("""
            setTimeout(function countdown() {}, 1000);
            setTimeout(function countdown() {}, 5000);
            setTimeout(function other() {}, 1000);
        """)
        #expect(ctx.evaluateScript("JSON.stringify(__timeouts)")?.toString() == "[50,5000,1000]")

        let any = try context()
        #expect(run(any, "nano-setInterval-booster", ["tick", "*", "100"]))
        any.evaluateScript("setInterval(function tick() {}, 30); setInterval(function tick() {}, 7);")
        #expect(any.evaluateScript("JSON.stringify(__timeouts)")?.toString() == "[1500,350]")

        let tiny = try context()
        #expect(run(tiny, "nano-setTimeout-booster", ["", "2000", "0"]))
        tiny.evaluateScript("setTimeout(function () {}, 2000);")
        #expect(tiny.evaluateScript("__timeouts[0]")?.toDouble() == 2)
    }

    // MARK: webext-7

    @Test("nowoif matches the URL, target and features together")
    func noWindowOpenMatchesAllArguments() throws {
        let ctx = try context()
        #expect(run(ctx, "no-window-open-if", ["_blank"]))
        ctx.evaluateScript("""
            var blocked = open("https://ads.example/", "_blank");
            var allowed = open("https://site.example/", "_self");
        """)
        #expect(ctx.evaluateScript("blocked === null && allowed !== null")?.toBool() == true)
        #expect(ctx.evaluateScript("JSON.stringify(__opened)")?.toString() == #"["https://site.example/ _self"]"#)
    }

    @Test("set-constant accepts {} and [] and refuses free strings")
    func setConstantValues() throws {
        let ctx = try context()
        #expect(run(ctx, "set-constant", ["adCfg", "{}"]))
        #expect(run(ctx, "set-constant", ["adList", "[]"]))
        #expect(run(ctx, "set-constant", ["adFn", "true", "as", "function"]))
        #expect(run(ctx, "set-constant", ["adEmpty", ""]))
        #expect(run(ctx, "set-constant", ["adCb", "1", "as", "callback"]))
        #expect(!run(ctx, "set-constant", ["free", "anything goes"]))
        #expect(!run(ctx, "set-constant", ["big", "99999"]))
        #expect(ctx.evaluateScript("typeof adCfg === 'object' && !Array.isArray(adCfg) && Array.isArray(adList) && adFn() === true")?.toBool() == true)
        #expect(ctx.evaluateScript("adEmpty === '' && adCb()() === 1")?.toBool() == true)
        #expect(ctx.evaluateScript("typeof free")?.toString() == "undefined")
    }

    @Test("Prune paths support [-], {-}, [] and {} as in uBlock Origin")
    func prunePathSegments() throws {
        let ctx = try context()
        #expect(run(ctx, "json-prune", ["items.[-].ad"]))
        #expect(run(ctx, "json-prune", ["slots.{-}.sponsor"]))
        #expect(run(ctx, "json-prune", ["list.[].tracking"]))
        #expect(run(ctx, "json-prune", ["map.{}.beacon"]))
        ctx.evaluateScript("""
            var r = JSON.parse('{"items":[{"ad":1},{"id":2},{"ad":3}],"slots":{"a":{"sponsor":1},"b":{"x":1}},"list":[{"tracking":1,"v":1}],"map":{"k":{"beacon":1,"v":2}}}');
        """)
        #expect(ctx.evaluateScript("JSON.stringify(r)")?.toString()
            == #"{"items":[{"id":2}],"slots":{"b":{"x":1}},"list":[{"v":1}],"map":{"k":{"v":2}}}"#)
    }

    @Test("Cookies: trusted-set-cookie sets an expiry; set-cookie only writes safe values")
    func cookieScriptlets() throws {
        let ctx = try context()
        #expect(run(ctx, "trusted-set-cookie", ["consent", #"{"a":1,"b":2}"#, "1year"]))
        #expect(run(ctx, "set-cookie", ["cookie_ok", "accept", "none"]))
        #expect(!run(ctx, "set-cookie", ["cookie_free", "tracking-id-123"]))
        #expect(!run(ctx, "set-cookie", ["cookie_path", "accept", "/deep"]))
        let written = (ctx.evaluateScript("__cookies")?.toArray() as? [String]) ?? []
        #expect(written.count == 2)
        #expect(written[0].hasPrefix(#"consent={"a":1,"b":2}; expires="#) && written[0].hasSuffix("; path=/"))
        #expect(written[1] == "cookie_ok=accept")

        let reload = try context()
        #expect(run(reload, "trusted-set-cookie-reload", ["seen", "1"]))
        #expect(reload.evaluateScript("globalThis.__reloaded === true")?.toBool() == true)
    }

    @Test("Cookie values follow uBlock Origin: $now$ anywhere, encoded separators, Secure, trusted-only domain")
    func cookieValueHandling() throws {
        let ctx = try context()
        ctx.evaluateScript("location.protocol = 'https:'; Date.now = () => 1700000000000;")
        #expect(run(ctx, "trusted-set-cookie", ["CONSENTMGR", "c1:0%7Cts:$now$", "", "", "domain", "example.com"]))
        #expect(run(ctx, "trusted-set-cookie", ["semi", "a;b"]))
        #expect(run(ctx, "set-cookie", ["plain", "accept", "", "domain", "example.com"]))
        #expect(run(ctx, "set-cookie", ["__Secure-consent", "declined"]))
        let written = (ctx.evaluateScript("__cookies")?.toArray() as? [String]) ?? []
        #expect(written.count == 4)
        #expect(written[0].hasPrefix("CONSENTMGR=c1:0%7Cts:1") && !written[0].contains("$now$"))
        #expect(written[0].hasSuffix("; path=/; domain=example.com; Secure"))
        #expect(written[1] == "semi=a%3Bb; path=/; Secure")
        #expect(written[2] == "plain=accept; path=/", "set-cookie ignores domain, as uBlock Origin does")
        #expect(written[3] == "__Secure-consent=declined; path=/; Secure")

        // On an http page a Secure cookie would be dropped, so a trusted cookie goes without it
        let http = try context()
        http.evaluateScript("location.protocol = 'http:';")
        #expect(run(http, "trusted-set-cookie", ["consent", "1"]))
        #expect(((http.evaluateScript("__cookies")?.toArray() as? [String]) ?? []) == ["consent=1; path=/"])
    }

    @Test("Stored items: the trusted scriptlets write any value and fill in the time")
    func trustedStorageItems() throws {
        let ctx = try context()
        ctx.evaluateScript("""
            const storage = () => ({ items: {}, setItem(k, v) { this.items[k] = v; }, removeItem(k) { delete this.items[k]; } });
            globalThis.localStorage = storage(); globalThis.sessionStorage = storage();
            localStorage.items.old = "1";
        """)
        #expect(run(ctx, "trusted-set-local-storage-item", ["consent", #"{"ads":false,"at":$now$,"on":"$currentISODate$"}"#]))
        #expect(run(ctx, "trusted-set-local-storage-item", ["old", "$remove$"]))
        #expect(run(ctx, "trusted-set-session-storage-item", ["empty", ""]))
        #expect(!run(ctx, "trusted-set-local-storage-item", ["alone"]))
        #expect(ctx.evaluateScript("""
            const saved = JSON.parse(localStorage.items.consent);
            saved.ads === false && Math.abs(Date.now() - saved.at) < 60000 && new Date(saved.at).toISOString() === saved.on
              && Object.keys(localStorage.items).join() === "consent" && sessionStorage.items.empty === ""
        """)?.toBool() == true)
    }

    @Test("Waiting for an element to click ends after 10 seconds, and the time a page loads does not count")
    func clickingGivesUp() throws {
        let ctx = try context()
        ctx.evaluateScript("""
            const later = []; let waited = 0;
            globalThis.setTimeout = (callback, ms) => { waited += ms; later.push(callback); };
            const run = (times) => { let ran = 0; while (later.length && ran < times) { later.shift()(); ran++; } return ran; };
            document.readyState = "loading"; document.querySelectorAll = () => [];
        """)
        #expect(run(ctx, "trusted-click-element", [".reject"]))
        #expect(ctx.evaluateScript("run(500)")?.toInt32() == 500)
        ctx.evaluateScript("document.readyState = 'complete'; waited = 0; run(500);")
        #expect(ctx.evaluateScript("later.length === 0 && waited > 9000 && waited <= 10000")?.toBool() == true)

        // A selector the browser refuses never gets better.
        ctx.evaluateScript("document.querySelectorAll = () => { throw new SyntaxError(); };")
        #expect(run(ctx, "trusted-click-element", [".reject"]))
        #expect(ctx.evaluateScript("later.length")?.toInt32() == 0)
    }

    @Test("no-fetch-if matches request properties such as method:HEAD")
    func fetchPropertyNeedles() throws {
        let ctx = try context()
        ctx.evaluateScript("""
            globalThis.__fetched = [];
            globalThis.Response = class { constructor(body, init) { this.body = body; this.status = init.status; } };
            globalThis.fetch = function fetch(url, init) { __fetched.push((init && init.method || "GET") + " " + url); return Promise.resolve(new Response("real", { status: 200 })); };
        """)
        #expect(run(ctx, "no-fetch-if", ["method:HEAD"]))
        ctx.evaluateScript("""
            fetch("https://www.example.com/probe", { method: "head" });
            fetch("https://www.example.com/probe");
        """)
        #expect(ctx.evaluateScript("JSON.stringify(__fetched)")?.toString() == #"["GET https://www.example.com/probe"]"#)
    }

    // MARK: webext-14

    @Test("Wrapped natives are Proxies, so their source still reads as native code")
    func wrappersKeepNativeSource() throws {
        let ctx = try context()
        ctx.evaluateScript("globalThis.setTimeout = Function.prototype.bind.call(Math.max, null);") // a native function
        #expect(run(ctx, "no-setTimeout-if", ["adblock"]))
        #expect(run(ctx, "json-prune", ["ads"]))
        #expect(ctx.evaluateScript("Function.prototype.toString.call(setTimeout).includes('[native code]')")?.toBool() == true)
        #expect(ctx.evaluateScript("Function.prototype.toString.call(JSON.parse).includes('[native code]')")?.toBool() == true)
    }
}
#endif
