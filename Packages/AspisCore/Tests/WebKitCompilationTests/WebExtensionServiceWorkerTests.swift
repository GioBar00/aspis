// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
@testable import AspisEngine
import AspisModel
import Foundation
import Testing
#if canImport(JavaScriptCore)
import AppKit
import JavaScriptCore

/// Runs the real `background.js` service worker in JavaScriptCore with a stand-in for the browser's
/// extension API (`chrome.*`), so paths that need a clock, a failing app or Safari's registration
/// state can be checked without a browser. Everything the worker decides is its own code.
@Suite("Layer 2 — service worker (background.js) in JavaScriptCore")
struct WebExtensionServiceWorkerTests {

    static let resourcesURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("WebExtension", isDirectory: true)

    /// The browser API stand-in. Every call resolves at once, so one `evaluateScript` runs a whole
    /// async flow to its end (JavaScriptCore drains microtasks before returning).
    static let browserStandIn = #"""
    globalThis.self = globalThis;
    globalThis.__now = 1000000000;
    Date.now = () => globalThis.__now;
    globalThis.URL = class {
      constructor(u) {
        const m = /^([a-z][a-z0-9+.-]*:)\/\/([^\/?#:]*)(:\d+)?([^?#]*)(\?[^#]*)?(#.*)?$/i.exec(String(u));
        if (!m) throw new TypeError("Invalid URL");
        this.protocol = m[1].toLowerCase(); this.hostname = m[2].toLowerCase();
        this.pathname = m[4] || "/"; this.search = m[5] || ""; this.href = String(u);
      }
    };
    function makeEvent() {
      const listeners = [];
      return { addListener(f) { listeners.push(f); }, _fire(...args) { return Promise.all(listeners.map((f) => f(...args))); } };
    }
    function makeArea(name) {
      const data = {};
      return {
        _data: data,
        async get(keys) {
          const list = keys == null ? Object.keys(data) : (Array.isArray(keys) ? keys : [keys]);
          const out = {};
          for (const k of list) if (k in data) out[k] = JSON.parse(JSON.stringify(data[k]));
          return out;
        },
        async set(items) {
          for (const [k, v] of Object.entries(items)) data[k] = JSON.parse(JSON.stringify(v));
          chrome.storage.onChanged._fire({}, name);
        },
        async remove(keys) { for (const k of [].concat(keys)) delete data[k]; }
      };
    }
    globalThis.__native = { calls: [], fail: false, response: null, hold: false, held: [],
      release() { const h = this.held.splice(0); h.forEach((f) => f()); } };
    globalThis.__registerFails = false;
    globalThis.__registered = new Map();
    globalThis.__executeCalls = [];
    globalThis.__dnr = [];
    globalThis.__dnrRejectListRules = false;
    globalThis.__dnrIsLocked = false;
    globalThis.__dnrTries = 0;
    globalThis.__snapshotIndex = null;
    globalThis.__tabURL = "";
    globalThis.__frames = {};
    globalThis.__openTabs = [];
    globalThis.__createdTabs = [];
    globalThis.__reloadedTabs = [];
    globalThis.__tabIcons = {};
    globalThis.chrome = {
      runtime: {
        getURL: (p) => "safari-web-extension://test/" + p,
        async sendNativeMessage(_id, msg) {
          __native.calls.push(msg);
          if (__native.fail || !__native.response) throw new Error("native app unavailable");
          // The app answers with what it has when the message arrives
          const resp = JSON.parse(JSON.stringify(__native.response));
          if (msg.currentHash && msg.currentHash === resp.hash) { resp.unchanged = true; delete resp.bundle; }
          if (__native.hold && msg.action === "getBundle") return new Promise((resolve) => __native.held.push(() => resolve(resp)));
          return resp;
        },
        onInstalled: makeEvent(), onStartup: makeEvent(), onMessage: makeEvent()
      },
      storage: { local: makeArea("local"), session: makeArea("session"), onChanged: makeEvent() },
      scripting: {
        async registerContentScripts(scripts) {
          if (__registerFails) throw new Error("Invalid match pattern");
          for (const s of scripts) {
            if (__registered.has(s.id)) throw new Error("Duplicate script ID " + s.id);
            __registered.set(s.id, JSON.parse(JSON.stringify(s)));
          }
        },
        async unregisterContentScripts({ ids }) {
          if (globalThis.__onUnregister) __onUnregister(ids);
          for (const id of ids) __registered.delete(id);
        },
        async getRegisteredContentScripts() { return [...__registered.values()]; },
        async executeScript(details) { __executeCalls.push(details); return [{ result: [] }]; }
      },
      webNavigation: { async getFrame({ tabId, frameId }) { return { url: (frameId === 0 && __tabURL) || __frames[`${tabId} ${frameId}`] || "" }; }, onCommitted: makeEvent() },
      tabs: { async query() { return __openTabs; }, async create({ url }) { __createdTabs.push(url); }, async reload(tabId) { __reloadedTabs.push(tabId); }, onRemoved: makeEvent(), onUpdated: makeEvent(), async sendMessage() { return {}; } },
      action: { async setBadgeText() {}, async setBadgeBackgroundColor() {}, async setIcon({ path, tabId }) { if (tabId === undefined) globalThis.__buttonIcon = path[48]; else __tabIcons[tabId] = path[48]; } },
      declarativeNetRequest: {
        async getDynamicRules() { return __dnr; },
        async updateDynamicRules({ removeRuleIds, addRules }) {
          __dnrTries += 1;
          if (__dnrIsLocked) throw new Error("Failed to delete rules from dynamic rules storage.");
          if (__dnrRejectListRules && addRules.some((r) => r.id >= 10000)) throw new Error("Rule rejected");
          __dnr = [...__dnr.filter((r) => !removeRuleIds.includes(r.id)), ...addRules];
        }
      }
    };
    globalThis.fetch = async (url) => ({
      ok: __snapshotIndex !== null && String(url).endsWith("snapshot/index.json"),
      async json() { return JSON.parse(JSON.stringify(__snapshotIndex)); }
    });
    function registeredMatches(id) { return __registered.get(id)?.matches || []; }
    function commit(tabId, frameId, url) { __frames[`${tabId} ${frameId}`] = url; return chrome.webNavigation.onCommitted._fire({ tabId, frameId, url }); }
    function executedFrames() { return __executeCalls.map((c) => c.target.frameIds[0]); }
    function executedNames() { return __executeCalls.flatMap((c) => c.args[0].map((i) => i.name + "(" + i.args.join(",") + ")")); }
    """#

    /// A worker plus the app-side state it talks to: a real store, compiler and native handler.
    final class Harness {
        let context: JSContext
        let store: AspisStore
        let handler: WebExtensionNativeMessageHandler
        let dir: URL

        init(customRules: String, allowlist: [String] = []) async throws {
            dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("aspis-sw-test-\(UUID().uuidString)", isDirectory: true)
            store = AspisStore(container: AppGroupContainer(baseURL: dir))
            handler = WebExtensionNativeMessageHandler(store: store, safariCoordinator: NoSafari(), buildFlavor: .personal)
            context = try #require(JSContext())
            context.exceptionHandler = { _, exception in
                Issue.record("JavaScript exception: \(exception?.toString() ?? "?")")
            }
            context.evaluateScript(WebExtensionServiceWorkerTests.browserStandIn)
            let importScripts: @convention(block) () -> Void = {
                guard let context = JSContext.current() else { return }
                for name in JSContext.currentArguments() ?? [] {
                    let file = resourcesURL.appendingPathComponent("\(name)")
                    context.evaluateScript(try? String(contentsOf: file, encoding: .utf8), withSourceURL: file)
                }
            }
            context.setObject(importScripts, forKeyedSubscript: "importScripts" as NSString)
            try await setRules(customRules, allowlist: allowlist)
        }

        deinit { try? FileManager.default.removeItem(at: dir) }

        /// Compiles the rules the way the app does and makes the result the native handler's answer.
        func setRules(_ customRules: String, allowlist: [String] = []) async throws {
            var config = AspisConfiguration(enabledListIDs: [])
            config.customRulesText = customRules
            config.allowlistedDomains = allowlist
            try await store.saveConfiguration(config)
            _ = try await SmartListUpdater(store: store).compileLocal(forceReloadAll: true)
            let response = await handler.handleMessageResponse(["action": "getBundle", "currentHash": ""])
            let json = String(decoding: try JSONSerialization.data(withJSONObject: response.dictionary), as: UTF8.self)
            context.evaluateScript("__native.response = \(json);")
        }

        /// A snapshot made from the current bundle (as the release script makes one from the lists).
        func useSnapshotOfCurrentBundle(shardCount: Int = 4) async throws {
            let bundle = try #require(await store.loadWebExtensionBundle())
            let snapshot = ScriptletSnapshot.build(from: [bundle], lists: [], generatedAt: "test", shardCount: shardCount)
            context.evaluateScript("__snapshotIndex = \(String(decoding: try snapshot.indexJSON(), as: UTF8.self));")
        }

        func loadWorker() throws {
            let source = try String(contentsOf: resourcesURL.appendingPathComponent("background.js"), encoding: .utf8)
            context.evaluateScript(source)
        }

        @discardableResult
        func js(_ script: String) -> JSValue { context.evaluateScript(script) }
        func strings(_ script: String) -> [String] { (js(script).toArray() as? [String]) ?? [] }
    }

    struct NoSafari: SafariBlockerCoordinating {
        func state(for slot: ContentBlockerSlot) async -> SlotExtensionState { .enabled }
        func allStates() async -> [ContentBlockerSlot: SlotExtensionState] { [:] }
        func webExtensionState() async -> SlotExtensionState { .enabled }
        func reload(slots: [ContentBlockerSlot]) async -> [ContentBlockerSlot: String] { [:] }
        @MainActor func openExtensionSettings(for slots: [ContentBlockerSlot]) async -> Bool { true }
        @MainActor func openWebExtensionSettings() async -> Bool { true }
    }

    // MARK: - SAF-3

    @Test("An install whose native sync fails still registers the YouTube document_start script")
    func failedInstallSyncStillRegistersYouTube() async throws {
        let h = try await Harness(customRules: "")
        h.js("__native.fail = true;")
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'update' });")
        #expect(h.js("__native.calls.length").toInt32() >= 1)
        #expect(h.strings("registeredMatches('aspis-static-youtube')") == [
            "*://*.youtube.com/*", "*://*.youtube-nocookie.com/*", "*://*.youtubekids.com/*"
        ])
    }

    @Test("Pausing youtube.com removes its host from the registration instead of relying on excludeMatches")
    func pausedYouTubeHostIsNotRegistered() async throws {
        let h = try await Harness(customRules: "", allowlist: ["youtube.com"])
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        #expect(h.strings("registeredMatches('aspis-static-youtube')") == [
            "*://*.youtube-nocookie.com/*", "*://*.youtubekids.com/*"
        ])
        #expect(h.js("__registered.get('aspis-static-youtube').excludeMatches === undefined").toBool())

        // A paused subdomain also keeps its parent out, since *.youtube.com would reach it
        try await h.setRules("", allowlist: ["music.youtube.com"])
        h.js("chrome.runtime.onInstalled._fire({ reason: 'update' });")
        #expect(!h.strings("registeredMatches('aspis-static-youtube')").contains("*://*.youtube.com/*"))
    }

    // MARK: - The add-on Skip Sponsors

    @Test("Skip Sponsors is registered only while it is on, in a world of its own, and starts in open YouTube tabs at once")
    func sponsorsScriptFollowsTheSetting() async throws {
        let h = try await Harness(customRules: "")
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        #expect(h.js("__registered.has('aspis-static-sponsors')").toBool() == false)

        h.js("""
            __openTabs = [{ id: 7, url: 'https://www.youtube.com/watch?v=a' }];
            __native.response.settings.skipsSponsors = true;
            __executeCalls.length = 0; __now += 16000;
            commit(1, 0, 'https://example.com/');
        """)
        #expect(h.js("__registered.has('aspis-static-sponsors')").toBool() == false, "other pages wait for the usual sync")
        h.js("commit(1, 0, 'https://m.youtube.com/');")
        #expect(h.strings("registeredMatches('aspis-static-sponsors')") == ["*://*.youtube.com/*", "*://*.youtube-nocookie.com/*"])
        #expect(h.js("(({ world, allFrames, js }) => JSON.stringify([world, allFrames, js]))(__registered.get('aspis-static-sponsors'))").toString()
            == #"["ISOLATED",true,["addon-sponsors.js"]]"#)
        #expect(h.js("__registered.get('aspis-static-youtube').world").toString() == "MAIN")
        #expect(h.js("JSON.stringify(__executeCalls.filter((c) => c.files).map((c) => [c.target.tabId, c.files]))").toString()
            == #"[[7,["addon-sponsors.js"]]]"#)

        // It does not depend on the scriptlets, and a paused website is left out
        h.js("__native.response.settings.enableScriptlets = false; __native.response.allowlistedDomains = ['youtube-nocookie.com']; __now += 16000; commit(1, 0, 'https://m.youtube.com/');")
        #expect(h.strings("registeredMatches('aspis-static-sponsors')") == ["*://*.youtube.com/*"])
        #expect(h.js("__registered.has('aspis-static-youtube')").toBool() == false)

        h.js("__native.response.settings.skipsSponsors = false; __now += 16000; commit(1, 0, 'https://m.youtube.com/');")
        #expect(h.js("__registered.has('aspis-static-sponsors')").toBool() == false)
    }

    @Test("Only YouTube frames on websites that are not paused get the parts to skip")
    func sponsorPartsAreForYouTubeOnly() async throws {
        let h = try await Harness(customRules: "", allowlist: ["paused.example"])
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        h.js("__native.response = { ok: true, parts: [{ start: 1, end: 9, category: 'sponsor' }], marks: [{ start: 1, end: 9, color: '#00d45a' }] };")
        func ask(frame: String, tab: String?) -> String {
            h.js("""
                __native.calls.length = 0; globalThis.__answer = null;
                chrome.runtime.onMessage._fire({ type: 'GET_SPONSOR_PARTS', videoID: 'dQw4w9WgXcQ', length: 212 },
                  { url: '\(frame)', frameId: 1\(tab.map { ", tab: { id: 1, url: '\($0)' }" } ?? "") }, (a) => { __answer = a; });
            """)
            return h.js("`${__answer.ok} ${__answer.parts?.length ?? '-'}${__answer.marks?.length ?? '-'} ${JSON.stringify(__native.calls)}`").toString()
        }
        let asked = #"[{"action":"sponsorParts","videoID":"dQw4w9WgXcQ","length":"212"}]"#
        #expect(ask(frame: "https://www.youtube.com/watch?v=dQw4w9WgXcQ", tab: "https://www.youtube.com/watch?v=dQw4w9WgXcQ") == "true 11 \(asked)")
        #expect(ask(frame: "https://www.youtube-nocookie.com/embed/dQw4w9WgXcQ", tab: "https://news.example/") == "true 11 \(asked)")
        #expect(ask(frame: "https://www.youtube.com/embed/dQw4w9WgXcQ", tab: "https://paused.example/") == "true 00 []")
        #expect(ask(frame: "https://notyoutube.com/", tab: "https://notyoutube.com/") == "false 00 []")
        #expect(ask(frame: "https://www.youtube.com/", tab: nil) == "false 00 []")
    }

    @Test("The other add-ons for YouTube run only there, each while its switch is on", arguments: [
        ("showsDislikes", "dislikes", false), ("showsBetterTitles", "titles", false), ("opensShortsAsVideos", "shorts", false), ("fixesVideoQuality", "quality", true),
        ("quietsYouTube", "quiet", false),
    ])
    func otherAddOnsFollowTheirSettings(setting: String, script: String, isInPlayersElsewhere: Bool) async throws {
        let h = try await Harness(customRules: "")
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        #expect(h.js("__registered.has('aspis-static-\(script)')").toBool() == false)
        h.js("__native.response.settings.\(setting) = true; __now += 16000; commit(1, 0, 'https://m.youtube.com/');")
        #expect(h.strings("registeredMatches('aspis-static-\(script)')")
            == ["*://*.youtube.com/*"] + (isInPlayersElsewhere ? ["*://*.youtube-nocookie.com/*"] : []))
        #expect(h.js("(({ world, allFrames, js }) => JSON.stringify([world, allFrames, js]))(__registered.get('aspis-static-\(script)'))").toString()
            == #"["ISOLATED",\#(isInPlayersElsewhere),["addon-\#(script).js"]]"#)
        h.js("__native.response.settings.\(setting) = false; __now += 16000; commit(1, 0, 'https://m.youtube.com/');")
        #expect(h.js("__registered.has('aspis-static-\(script)')").toBool() == false)
    }

    @Test("Only YouTube pages may ask about dislikes and titles, for 20 videos at most, and odd answers become none")
    func dislikesAndTitlesAreForYouTubeOnly() async throws {
        let h = try await Harness(customRules: "")
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        func ask(_ message: String, answer: String, host: String = "www.youtube.com") -> String {
            h.js("""
                __native.response = \(answer); __native.calls.length = 0; globalThis.__answer = null;
                chrome.runtime.onMessage._fire(\(message), { url: 'https://\(host)/', frameId: 0, tab: { id: 1, url: 'https://\(host)/' } }, (a) => { __answer = a; });
            """)
            return h.js("JSON.stringify([__answer, __native.calls])").toString()
        }
        let dislikes = "{ type: 'GET_DISLIKES', videoID: 'dQw4w9WgXcQ' }"
        let asked = #"[{"action":"dislikes","videoID":"dQw4w9WgXcQ"}]"#
        #expect(ask(dislikes, answer: "{ ok: true, dislikes: 12 }") == #"[{"ok":true,"dislikes":12},\#(asked)]"#)
        #expect(ask(dislikes, answer: "{ ok: true, dislikes: '<b>' }") == #"[{"ok":true,"dislikes":null},\#(asked)]"#)
        #expect(ask(dislikes, answer: "{ ok: true, dislikes: 12 }", host: "news.example") == #"[{"ok":false,"dislikes":null},[]]"#)

        let titles = "{ type: 'GET_VIDEO_TITLES', videoIDs: ['a', 'b'] }"
        #expect(ask(titles, answer: "{ ok: true, titles: { a: 'A' } }")
            == #"[{"ok":true,"titles":{"a":"A"}},[{"action":"videoTitles","videoIDs":"a,b"}]]"#)
        #expect(ask(titles, answer: "{ ok: true, titles: { a: 'A' } }", host: "news.example") == #"[{"ok":false,"titles":{}},[]]"#)
        _ = ask("{ type: 'GET_VIDEO_TITLES', videoIDs: Array.from({ length: 50 }, (_, i) => String(i)) }", answer: "{ ok: true, titles: {} }")
        #expect(h.js("__native.calls[0].videoIDs.split(',').length").toInt32() == 20)
    }

    @Test("Every YouTube frame gets the lists' request rules and their markers, other sites do not")
    func youtubeFramesGetRequestRules() async throws {
        let h = try await Harness(customRules: #"""
        www.youtube.com##+js(trusted-edit-inbound-object, JSON.stringify, 0, [?.a][?.context.client.userAgent*="zz99"]+={"params":"new"})
        www.youtube.com##+js(trusted-edit-inbound-object, JSON.stringify, 0, [?.b][?.context.client.userAgent*="zz99"]+={"params":"new"})
        www.youtube.com##+js(trusted-edit-inbound-object, JSON.stringify, 0, [?.a][?.context.client.userAgent=/zz99/].r=1)
        www.youtube.com##+js(trusted-edit-inbound-object, JSON.stringify, 0, .unmarked)
        """#)
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        for (url, rules) in [("https://www.youtube.com/watch?v=a", 4), ("https://m.youtube.com/watch?v=a", 3), ("https://example.com/", 0)] {
            h.js("__executeCalls.length = 0; commit(1, 0, '\(url)');")
            #expect(h.js("JSON.stringify(__executeCalls.filter((c) => c.func !== __aspisExecuteScriptlets).map((c) => c.args))").toString()
                == (rules == 0 ? "[]" : #"[[["zz99"]]]"#), "\(url)")
            let injected = h.strings("""
                __executeCalls.filter((c) => c.func === __aspisExecuteScriptlets).flatMap((c) => c.args[0])
                  .filter((i) => i.name === 'trusted-edit-inbound-object').map((i) => i.args[2])
            """)
            #expect(injected.count == rules, "\(url): \(injected)")
        }
    }

    @Test("Lists that are due are updated on the app's side, and the new rules fetched")
    func dueListsAreUpdated() async throws {
        let h = try await Harness(customRules: "")
        try h.loadWorker()
        h.js("__native.response.listsAreDue = true; chrome.runtime.onInstalled._fire({ reason: 'install' });")
        #expect(h.js("__native.calls.filter((c) => c.action === 'updateLists').length").toInt32() == 1)
        h.js("__native.response.listsAreDue = false; __native.calls.length = 0; chrome.runtime.onInstalled._fire({ reason: 'update' });")
        #expect(h.js("__native.calls.some((c) => c.action === 'updateLists')").toBool() == false)
    }

    @Test("The native handler updates due lists where it may, and says when they are due")
    func nativeHandlerUpdatesLists() async throws {
        struct OneList: HTTPFetching {
            func fetch(url: URL, etag: String?, lastModified: String?, networks: AllowedNetworks) async throws -> HTTPFetchResult {
                HTTPFetchResult(statusCode: 200, data: Data("! Title: Mine\n||fresh.example^\n".utf8))
            }
        }
        let h = try await Harness(customRules: "")
        try await h.store.mutateConfiguration {
            $0.customSubscriptions = [CustomSubscription(name: "Mine", urlString: "https://lists.example.com/l.txt", slot: .ads, isEnabled: true)]
        }
        func handler(updatesLists: Bool) -> WebExtensionNativeMessageHandler {
            WebExtensionNativeMessageHandler(store: h.store, safariCoordinator: NoSafari(), httpClient: OneList(), updatesLists: updatesLists)
        }
        func isDue(_ handler: WebExtensionNativeMessageHandler) async -> Bool? {
            await handler.handleMessageResponse(["action": "getBundle"]).dictionary["listsAreDue"] as? Bool
        }
        let phone = handler(updatesLists: false), mac = handler(updatesLists: true)
        #expect(await isDue(phone) == false)
        #expect(await phone.handleMessageResponse(["action": "updateLists"]).dictionary["updated"] as? Bool == false)
        #expect(await isDue(mac) == true)
        #expect(await mac.handleMessageResponse(["action": "updateLists"]).dictionary["updated"] as? Bool == true)
        #expect(await h.store.loadDNSBlocklist().contains("fresh.example"))
        #expect(await isDue(mac) == false)
    }

    // MARK: - webext-1 registration plan

    @Test("Snapshot hosts register at document_start only while the compiled rules still contain them")
    func snapshotRegistrationFollowsCurrentRules() async throws {
        let rules = """
        static.test##+js(set-constant, adGate, false)
        www.static.test##+js(set-constant, otherGate, false)
        kept.test##+js(set-constant, keptGate, false)
        """
        let h = try await Harness(customRules: rules)
        try await h.useSnapshotOfCurrentBundle()
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")

        func registered() -> Set<String> {
            Set(h.strings("[...__registered.values()].filter((s) => s.id.includes('shard')).flatMap((s) => s.matches)"))
        }
        #expect(registered().isSuperset(of: ["*://*.static.test/*", "*://*.www.static.test/*", "*://*.kept.test/*"]))
        #expect(h.js("[...__registered.values()].every((s) => s.runAt === 'document_start' && s.world === 'MAIN' && s.persistAcrossSessions)").toBool())

        // Covered invocations are not injected again; nothing else is left to inject
        h.js("__executeCalls.length = 0; commit(1, 0, 'http://www.static.test/page');")
        #expect(h.js("__executeCalls.length").toInt32() == 0)

        // A rule the lists dropped stops at once: its whole group leaves the registration
        try await h.setRules("""
        www.static.test##+js(set-constant, otherGate, false)
        kept.test##+js(set-constant, keptGate, false)
        """)
        h.js("chrome.runtime.onMessage._fire({ type: 'FORCE_SYNC' }, { url: 'safari-web-extension://test/popup.html' }, () => {});")
        #expect(!registered().contains("*://*.static.test/*"))
        #expect(!registered().contains("*://*.www.static.test/*"))
        #expect(registered().contains("*://*.kept.test/*"))
        // ...and the rule that is still there runs late instead
        h.js("__executeCalls.length = 0; commit(1, 0, 'http://www.static.test/page');")
        #expect(h.strings("executedNames()") == ["set-constant(otherGate,false)"])
    }

    @Test("Pausing a site drops its group from the registration; rules newer than the snapshot run late")
    func pausedSiteAndNewRules() async throws {
        let h = try await Harness(customRules: """
        static.test##+js(set-constant, adGate, false)
        kept.test##+js(set-constant, keptGate, false)
        """)
        try await h.useSnapshotOfCurrentBundle()
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")

        // A rule added to the lists after the snapshot was made
        try await h.setRules("""
        static.test##+js(set-constant, adGate, false)
        kept.test##+js(set-constant, keptGate, false)
        kept.test##+js(set-constant, newerGate, 1)
        """, allowlist: ["sub.static.test"])
        h.js("chrome.runtime.onMessage._fire({ type: 'FORCE_SYNC' }, { url: 'safari-web-extension://test/popup.html' }, () => {});")
        let registered = Set(h.strings("[...__registered.values()].flatMap((s) => s.matches)"))
        #expect(!registered.contains("*://*.static.test/*"), "a parent of a paused site would reach it")
        #expect(registered.contains("*://*.kept.test/*"))

        h.js("__executeCalls.length = 0; commit(2, 0, 'http://kept.test/');")
        #expect(h.strings("executedNames()") == ["set-constant(newerGate,1)"])
        h.js("__executeCalls.length = 0; commit(3, 0, 'http://sub.static.test/');")
        #expect(h.js("__executeCalls.length").toInt32() == 0)
        h.js("__executeCalls.length = 0; commit(4, 0, 'http://static.test/');")
        #expect(h.strings("executedNames()") == ["set-constant(adGate,false)"])
    }

    @Test("A host that lost one of its snapshot rules leaves the registration and runs the rest late")
    func partiallyRemovedHostLeavesRegistration() async throws {
        let h = try await Harness(customRules: """
        two.test##+js(set-constant, firstGate, false)
        two.test##+js(set-constant, secondGate, false)
        other.test##+js(set-constant, otherGate, false)
        """)
        try await h.useSnapshotOfCurrentBundle()
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        #expect(h.strings("[...__registered.values()].flatMap((s) => s.matches)").contains("*://*.two.test/*"))

        try await h.setRules("""
        two.test##+js(set-constant, secondGate, false)
        other.test##+js(set-constant, otherGate, false)
        """)
        h.js("chrome.runtime.onMessage._fire({ type: 'FORCE_SYNC' }, { url: 'safari-web-extension://test/popup.html' }, () => {});")
        let registered = Set(h.strings("[...__registered.values()].flatMap((s) => s.matches)"))
        #expect(!registered.contains("*://*.two.test/*"), "the shard would still run the removed rule")
        #expect(registered.contains("*://*.other.test/*"))
        h.js("__executeCalls.length = 0; commit(1, 0, 'http://two.test/');")
        #expect(h.strings("executedNames()") == ["set-constant(secondGate,false)"])
    }

    // MARK: - Review findings

    @Test("If Safari refuses a shard, its rules are injected late instead of being lost")
    func refusedRegistrationFallsBackToLateInjection() async throws {
        let h = try await Harness(customRules: "refused.test##+js(set-constant, gate, false)")
        try await h.useSnapshotOfCurrentBundle()
        h.js("__registerFails = true;")
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        #expect(h.js("__registered.size").toInt32() == 0)
        h.js("commit(1, 0, 'http://refused.test/');")
        #expect(h.strings("executedNames()") == ["set-constant(gate,false)"])
    }

    @Test("Pausing a site while a sync is in flight still takes the site out of the registration")
    func pauseDuringInFlightSync() async throws {
        let h = try await Harness(customRules: "busy.test##+js(set-constant, gate, false)")
        try await h.useSnapshotOfCurrentBundle()
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        #expect(h.strings("[...__registered.values()].flatMap((s) => s.matches)").contains("*://*.busy.test/*"))

        // A navigation starts a sync; the app has not answered when the user pauses the site
        h.js("__native.hold = true; __now += 6 * 60 * 1000; commit(1, 0, 'http://other.test/');")
        try await h.setRules("busy.test##+js(set-constant, gate, false)", allowlist: ["busy.test"])
        h.js("chrome.runtime.onMessage._fire({ type: 'TOGGLE_ALLOWLIST', domain: 'busy.test' }, { url: 'safari-web-extension://test/popup.html' }, () => {});")
        h.js("__native.hold = false; __native.release();")
        #expect(!h.strings("[...__registered.values()].flatMap((s) => s.matches)").contains("*://*.busy.test/*"))
    }

    @Test("Before a shard is replaced, its hosts stop counting as covered, so no page misses a rule")
    func shardChangeUnmarksFirst() async throws {
        // `a.test` and `b.test` share a shard (one shard in this snapshot)
        let h = try await Harness(customRules: """
        a.test##+js(set-constant, aGate, false)
        b.test##+js(set-constant, bGate, false)
        """)
        try await h.useSnapshotOfCurrentBundle(shardCount: 1)
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        h.js("""
            globalThis.__marksAtUnregister = null;
            globalThis.__onUnregister = () => {
              const stored = chrome.storage.local._data.aspisBundle;
              __marksAtUnregister = String(Boolean(stored.scriptletsByDomain["b.test"][0].atDocumentStart));
            };
        """)
        // `a.test` loses its rule: the shard's matches change, while `b.test` keeps its rule
        try await h.setRules("b.test##+js(set-constant, bGate, false)")
        h.js("chrome.runtime.onMessage._fire({ type: 'FORCE_SYNC' }, { url: 'safari-web-extension://test/popup.html' }, () => {});")
        #expect(h.js("__marksAtUnregister").toString() == "false")
        #expect(h.js("chrome.storage.local._data.aspisBundle.scriptletsByDomain['b.test'][0].atDocumentStart === true").toBool())
    }

    @Test("A browser start during a sync still re-registers the scripts Safari dropped")
    func startupDuringInFlightSync() async throws {
        let h = try await Harness(customRules: "restart.test##+js(set-constant, gate, false)")
        try await h.useSnapshotOfCurrentBundle()
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        h.js("__native.hold = true; __now += 6 * 60 * 1000; commit(1, 0, 'http://restored-tab.test/');")
        h.js("__registered.clear(); chrome.runtime.onStartup._fire();")
        h.js("__native.hold = false; __native.release();")
        #expect(h.strings("[...__registered.values()].flatMap((s) => s.matches)").contains("*://*.restart.test/*"))
        #expect(h.strings("registeredMatches('aspis-static-youtube')").count == 3)
    }

    @Test("Shards run in top-level frames only; frames get their rules late, and none on a paused page")
    func framesUseTheLatePath() async throws {
        let h = try await Harness(customRules: "widget.test##+js(set-constant, gate, false)", allowlist: ["news.test"])
        try await h.useSnapshotOfCurrentBundle()
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        #expect(h.js("[...__registered.values()].filter((s) => s.id.includes('shard')).every((s) => s.allFrames === false)").toBool())
        #expect(h.js("__registered.get('aspis-static-youtube').allFrames === true").toBool())

        h.js("__tabURL = 'http://blog.test/'; commit(1, 4, 'http://widget.test/embed');")
        #expect(h.strings("executedNames()") == ["set-constant(gate,false)"])
        #expect(h.js("executedFrames()[0]").toInt32() == 4)
        h.js("__executeCalls.length = 0; __tabURL = 'http://news.test/'; commit(2, 4, 'http://widget.test/embed');")
        #expect(h.js("__executeCalls.length").toInt32() == 0)
    }

    @Test("An invocation a shard runs is not injected again from another rule for a subdomain")
    func coveredInvocationIsNotRunTwice() async throws {
        let h = try await Harness(customRules: "dup.test##+js(set-constant, gate, false)")
        try await h.useSnapshotOfCurrentBundle()
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        try await h.setRules("""
        dup.test##+js(set-constant, gate, false)
        www.dup.test##+js(set-constant, gate, false)
        www.dup.test##+js(set-constant, other, 1)
        """)
        h.js("chrome.runtime.onMessage._fire({ type: 'FORCE_SYNC' }, { url: 'safari-web-extension://test/popup.html' }, () => {});")
        #expect(h.strings("[...__registered.values()].flatMap((s) => s.matches)").contains("*://*.dup.test/*"))
        h.js("__executeCalls.length = 0; commit(1, 0, 'http://www.dup.test/');")
        #expect(h.strings("executedNames()") == ["set-constant(other,1)"])
    }

    // MARK: - webext-9 / webext-10

    @Test("Resuming a paused site brings its scriptlets back without a recompile")
    func resumingRestoresScriptlets() async throws {
        let h = try await Harness(customRules: "resume.test##+js(set-constant, gate, false)", allowlist: ["resume.test"])
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        h.js("commit(1, 0, 'http://resume.test/');")
        #expect(h.js("__executeCalls.length").toInt32() == 0)

        // Only the pause list changes: the same compiled bundle hash, no recompile
        let hashBefore = h.js("__native.response.hash").toString()
        var config = await h.store.loadConfiguration()
        config.allowlistedDomains = []
        try await h.store.saveConfiguration(config)
        let response = await h.handler.handleMessageResponse(["action": "getBundle", "currentHash": ""])
        let json = String(decoding: try JSONSerialization.data(withJSONObject: response.dictionary), as: UTF8.self)
        h.js("__native.response = \(json);")
        #expect(h.js("__native.response.hash").toString() == hashBefore)

        h.js("chrome.runtime.onMessage._fire({ type: 'FORCE_SYNC' }, { url: 'safari-web-extension://test/popup.html' }, () => {});")
        h.js("commit(1, 0, 'http://resume.test/');")
        #expect(h.strings("executedNames()") == ["set-constant(gate,false)"])
    }

    @Test("YouTube list rules are injected unless a registered script already runs that exact invocation")
    func youtubeRulesAreNotSkippedByFirstArgument() async throws {
        // The old worker skipped any `json-prune-fetch-response` whose first path was `adPlacements`,
        // although the static YouTube file only covers the player endpoints.
        let h = try await Harness(customRules: "www.youtube.com##+js(json-prune-fetch-response, adPlacements adSlots, , propsToMatch, url:/youtubei/v1/browse)")
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        h.js("commit(1, 0, 'https://www.youtube.com/watch?v=1');")
        #expect(h.strings("executedNames()").contains("json-prune-fetch-response(adPlacements adSlots,,propsToMatch,url:/youtubei/v1/browse)"))
    }

    // MARK: - webext-3

    @Test("A navigation after a few minutes without a sync asks the app for changes, without waiting for it")
    func staleNavigationTriggersSync() async throws {
        let h = try await Harness(customRules: "stale.test##+js(set-constant, gate, false)")
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        let afterInstall = h.js("__native.calls.length").toInt32()

        h.js("__now += 60 * 1000; commit(1, 0, 'http://stale.test/');")
        #expect(h.js("__native.calls.length").toInt32() == afterInstall)

        h.js("__now += 6 * 60 * 1000; commit(1, 0, 'http://stale.test/');")
        #expect(h.js("__native.calls.length").toInt32() == afterInstall + 1)
        #expect(h.js("__native.calls[__native.calls.length - 1].action").toString() == "getBundle")
        #expect(h.js("__native.calls[__native.calls.length - 1].currentHash === __native.response.hash").toBool())
        // Subframes do not trigger it
        h.js("__now += 6 * 60 * 1000; commit(1, 3, 'http://stale.test/frame');")
        #expect(h.js("__native.calls.length").toInt32() == afterInstall + 1)
    }

    @Test("The first page after the end of a pause asks the app at once, which ends it")
    func pauseEndTriggersSync() async throws {
        let h = try await Harness(customRules: "")
        try h.loadWorker()
        h.js("__native.response.nextPauseEnd = __now + 30000; chrome.runtime.onInstalled._fire({ reason: 'install' });")
        let afterInstall = h.js("__native.calls.length").toInt32()
        h.js("__now += 29000; commit(1, 0, 'http://shop.test/');")
        #expect(h.js("__native.calls.length").toInt32() == afterInstall)
        h.js("__native.response.nextPauseEnd = null; __now += 1000; commit(1, 0, 'http://shop.test/');")
        #expect(h.js("__native.calls.length").toInt32() == afterInstall + 1)
        h.js("__now += 1000; commit(1, 0, 'http://shop.test/');")
        #expect(h.js("__native.calls.length").toInt32() == afterInstall + 1)
    }

    @Test("The popup hears when Safari kept the old rules after a pause or a saved rule")
    func failedReloadReachesThePopup() async throws {
        let h = try await Harness(customRules: "")
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        for (type, failed) in [("TOGGLE_ALLOWLIST", true), ("TOGGLE_ALLOWLIST", false), ("ADD_CUSTOM_RULE", true), ("ADD_CUSTOM_RULE", false)] {
            h.js("""
                __native.response = { ok: true, isAllowlisted: true, reloadFailed: \(failed) };
                globalThis.__answer = null;
                chrome.runtime.onMessage._fire(
                  { type: '\(type)', domain: 'a.test', rule: 'a.test##.ad' },
                  { url: 'safari-web-extension://test/popup.html' },
                  (r) => { __answer = r; });
                """)
            #expect(h.js("__answer.ok").toBool(), "\(type)")
            #expect(h.js("__answer.reloadFailed === \(failed)").toBool(), "\(type)")
        }
    }

    @Test("After a change, the website loads again without the popup, unless Safari has the old rules or someone has left it", arguments: [
        (#"{ ok: true }"#, "https://shop.test/", true), (#"{ ok: true }"#, "https://other.test/", false),
        (#"{ ok: true, reloadFailed: true }"#, "https://shop.test/", false), (#"{ ok: false }"#, "https://shop.test/", false)
    ])
    func reloadAfterChange(answer: String, address: String, reloads: Bool) async throws {
        let h = try await Harness(customRules: "")
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        func ask(_ message: String) {
            h.js("chrome.runtime.onMessage._fire(\(message), { url: 'safari-web-extension://test/popup.html' }, (answer) => { __answer = answer; });")
        }
        // Safari takes its time, and the popup is opened again meanwhile.
        h.js("""
            __tabURL = 'https://shop.test/';
            const send = chrome.runtime.sendNativeMessage;
            chrome.runtime.sendNativeMessage = (id, message) =>
              message.action === 'toggleAllowlist' ? new Promise((resolve) => { __finish = () => resolve(\(answer)); }) : send(id, message);
            """)
        ask("{ type: 'TOGGLE_ALLOWLIST', domain: 'shop.test', tabToReload: 7 }")
        ask("{ type: 'GET_POPUP_STATUS', tabId: 7, tabURL: 'https://shop.test/' }")
        #expect(h.js("__answer.isChanging").toBool() && h.js("__reloadedTabs.length").toInt32() == 0)

        h.js("__tabURL = '\(address)'; __finish();")
        #expect(h.js("__reloadedTabs.join()").toString() == (reloads ? "7" : ""))
        ask("{ type: 'GET_POPUP_STATUS', tabId: 7, tabURL: 'https://shop.test/' }")
        #expect(h.js("__answer.isChanging === false").toBool())
    }

    @Test("Only the popup lists hidden parts and shows them again")
    func hiddenPartsReachThePopup() async throws {
        let h = try await Harness(customRules: "")
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        h.js("""
            __native.response.hiddenParts = [{ website: 'a.test', rule: 'a.test##.ad', selector: '.ad' }, { website: 'b.test', rule: 'b.test##.ad', selector: '.ad' }];
            globalThis.__ask = (message, url) => {
              globalThis.__answer = null;
              chrome.runtime.onMessage._fire(message, { url }, (r) => { __answer = r; });
            };
            __ask({ type: 'GET_POPUP_STATUS', tabId: 1, tabURL: 'https://www.a.test/x' }, 'safari-web-extension://test/popup.html');
            """)
        #expect(h.js("__answer.hiddenParts.map(({ rule }) => rule).join()").toString() == "a.test##.ad")
        h.js("__ask({ type: 'SHOW_HIDDEN_PART', rule: 'a.test##.ad', domain: 'a.test' }, 'safari-web-extension://test/popup.html');")
        #expect(h.js("__answer.ok").toBool())
        // Then it fetches what is hidden now, so that the popup is right the next time.
        #expect(h.js("JSON.stringify(__native.calls.at(-2))").toString()
            == #"{"action":"showHiddenPart","rule":"a.test##.ad","hostname":"a.test"}"#)
        #expect(h.js("__native.calls.at(-1).action").toString() == "getBundle")
        h.js("__ask({ type: 'SHOW_HIDDEN_PART', rule: 'a.test##.ad', domain: 'a.test' }, 'https://a.test/');")
        #expect(!h.js("__answer.ok").toBool())
    }

    @Test("The picker undoes a hidden part only on the website it runs on, and only from the page's top frame")
    func pickerUndoes() async throws {
        let h = try await Harness(customRules: "")
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        for (frame, isAllowed) in [(0, true), (3, false)] {
            h.js("""
                __native.calls.length = 0; globalThis.__answer = null;
                chrome.runtime.onMessage._fire({ type: 'UNDO_HIDDEN_PART', rule: 'a.test##.ad', domain: 'other.test' },
                  { url: 'https://a.test/x', frameId: \(frame), tab: { id: 1, url: 'https://a.test/x' } }, (r) => { __answer = r; });
                """)
            #expect(h.js("__answer.ok").toBool() == isAllowed)
            #expect(h.js("JSON.stringify(__native.calls.filter((c) => c.action === 'showHiddenPart'))").toString()
                == (isAllowed ? #"[{"action":"showHiddenPart","rule":"a.test##.ad","hostname":"a.test"}]"# : "[]"))
        }
    }

    @Test("What the picker says about a part reaches the app")
    func pickerDescribes() async throws {
        let h = try await Harness(customRules: "")
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        h.js("""
            chrome.runtime.onMessage._fire({ type: 'ADD_CUSTOM_RULE', rule: 'a.test##.ad', kind: 'image', text: 'Get our app' },
              { url: 'https://a.test/x', frameId: 0, tab: { id: 1, url: 'https://a.test/x' } }, () => {});
            """)
        #expect(h.js("JSON.stringify(__native.calls.find((c) => c.action === 'addCustomRule'))").toString()
            == #"{"action":"addCustomRule","rule":"a.test##.ad","hostname":"a.test","kind":"image","text":"Get our app"}"#)
    }

    @Test("Only the popup opens Aspis at Advanced Mode, with the link the app knows")
    func popupOpensAdvancedMode() async throws {
        let h = try await Harness(customRules: "")
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        h.js("""
            globalThis.__ask = (url) => {
              globalThis.__answer = null;
              chrome.runtime.onMessage._fire({ type: 'OPEN_ADVANCED_SETTINGS' }, { url }, (r) => { __answer = r; });
            };
            __ask('safari-web-extension://test/popup.html');
            """)
        #expect(h.js("__answer.ok").toBool())
        #expect(h.js("JSON.stringify(__native.calls.at(-1))").toString() == #"{"action":"openAdvancedSettings"}"#)
        h.js("__native.calls.length = 0; __ask('https://a.test/');")
        #expect(!h.js("Boolean(__answer?.ok)").toBool())
        #expect(!h.js("__native.calls.some((c) => c.action === 'openAdvancedSettings')").toBool())

        let popup = try String(contentsOf: Self.resourcesURL.appendingPathComponent("popup.html"), encoding: .utf8)
        #expect(popup.contains("href=\"\(AspisLink.advancedMode.absoluteString)\""))
        let info = Self.resourcesURL.deletingLastPathComponent().appendingPathComponent("Aspis/Info.plist")
        let plist = try #require(PropertyListSerialization.propertyList(from: Data(contentsOf: info), format: nil) as? [String: Any])
        let types = try #require(plist["CFBundleURLTypes"] as? [[String: Any]])
        #expect(types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] } == [AspisLink.advancedMode.scheme, "abp"])
    }

    #if os(macOS)
    @Test("An extension finds the app it is in, and nothing outside an app")
    func containingApp() {
        let app = URL(fileURLWithPath: "/Applications/Aspis.app")
        #expect(AspisLink.containingApp(of: app.appendingPathComponent("Contents/PlugIns/AspisWebExtension.appex"))?.path == app.path)
        #expect(AspisLink.containingApp(of: URL(fileURLWithPath: "/tmp/a/b/AspisWebExtension.appex")) == nil)
        #expect(AspisLink.containingApp(of: app) == nil)
    }
    #endif

    // MARK: - webext-2

    @Test("The button in Safari has the colour of the theme as soon as the popup opens", arguments: AppTheme.allCases)
    func buttonFollowsTheme(theme: AppTheme) async throws {
        let h = try await Harness(customRules: "")
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        h.js("""
        __native.response.settings.theme = '\(theme.rawValue)';
        let theme = null;
        chrome.runtime.onMessage._fire(
          { type: 'GET_POPUP_STATUS', tabId: 1, tabURL: 'https://a.test/' },
          { id: chrome.runtime.id, url: 'safari-web-extension://test/popup.html' }, (status) => { theme = status.settings.theme; });
        """)
        #expect(h.js("theme").toString() == theme.rawValue)
        let icon = try #require(h.js("__buttonIcon").toString())
        #expect(icon == "icons/\(theme.rawValue)-48.png")
        #expect(FileManager.default.fileExists(atPath: Self.resourcesURL.appendingPathComponent(icon).path))
        #expect(FileManager.default.fileExists(atPath: Self.resourcesURL.appendingPathComponent("icons/\(theme.rawValue)-96.png").path))
    }

    private static let featureSwitches: [(field: WritableKeyPath<WebExtensionSettings, Bool> & Sendable, feature: String)] = [
        (\.enableScriptlets, "set-constant"), (\.enableStandIns, "stand-in"), (\.enableHTMLFilters, "remove-html"),
        (\.enablePagePolicies, "forbid"), (\.enableProceduralCosmetics, "procedural"), (\.enableBannerClicks, "click"),
        (\.skipsTrackingPages, "skip")
    ]

    @Test("Each feature has a switch that leaves the others alone", arguments: featureSwitches)
    func switchesAreIndependent(field: WritableKeyPath<WebExtensionSettings, Bool> & Sendable, feature: String) async throws {
        let h = try await Harness(customRules: #"""
        a.test##+js(set-constant, gate, false)
        a.test##.ad:has-text(x)
        a.test##+js(trusted-click-element, .no)
        a.test##^script:has-text(ads)
        ||ads.test/x.js$script,domain=a.test,redirect-rule=noopjs
        ||a.test^$csp=worker-src 'none'
        ||t.test/go?$doc,urlskip=/url=(.+)/
        """#)
        /// What a page of a.test gets, once the extension has asked the app again.
        func running() async throws -> Set<String> {
            let response = await h.handler.handleMessageResponse(["action": "getBundle", "currentHash": ""])
            h.js("__native.response = \(String(decoding: try JSONSerialization.data(withJSONObject: response.dictionary), as: UTF8.self));")
            h.js("""
            globalThis.__rules = null; __now += 61000; __executeCalls.length = 0;
            chrome.runtime.onMessage._fire({ type: 'GET_POPUP_STATUS', tabId: 1, tabURL: 'https://a.test/' },
              { url: 'safari-web-extension://test/popup.html' }, () => {});
            """)
            h.js("commit(1, 0, 'https://a.test/');")
            h.js("chrome.runtime.onMessage._fire({ type: 'GET_SITE_RULES' }, { url: 'https://a.test/', tab: { id: 1, url: 'https://a.test/' } }, (r) => { __rules = r; });")
            h.js("globalThis.__goal = null; skippedAddress('https://t.test/go?url=https://goal.test/', '').then((address) => { __goal = address; });")
            return Set(h.strings("""
            [...__executeCalls.flatMap((c) => c.args?.[0] ?? []).map((inv) => inv.name),
             __rules.enableProceduralCosmetics && __rules.procedural.length > 0 && "procedural",
             __rules.bannerClicks.length > 0 && "click", __goal && "skip"].filter(Boolean)
            """))
        }
        let all = Set(Self.featureSwitches.map(\.feature))
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        #expect(try await running() == all)
        try await h.store.mutateConfiguration { $0.webExtensionSettings[keyPath: field] = false }
        #expect(try await running() == all.subtracting([feature]))
        try await h.store.mutateConfiguration { $0.webExtensionSettings[keyPath: field] = true }
        #expect(try await running() == all)
        try await h.store.mutateConfiguration { $0.isBlockingOn = false }
        #expect(try await running() == [])
    }

    @Test("A feature that is off also leaves the scripts that Safari runs by itself, and the rest of the website's rules come later")
    func switchReachesSnapshot() async throws {
        let h = try await Harness(customRules: """
        both.test##+js(set-constant, gate, false)
        ||both.test^$csp=worker-src 'none'
        policy.test##^script:has-text(ads)
        """)
        try await h.useSnapshotOfCurrentBundle()
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        let websites = "[...__registered.values()].filter((s) => s.id.includes('shard')).flatMap((s) => s.matches).filter((m) => m.includes('.test/')).sort()"
        #expect(h.strings(websites) == ["*://*.both.test/*", "*://*.policy.test/*"])

        h.js("__native.response.settings.enablePagePolicies = false;")
        h.js("chrome.runtime.onMessage._fire({ type: 'FORCE_SYNC' }, { url: 'safari-web-extension://test/popup.html' }, () => {});")
        #expect(h.strings(websites) == ["*://*.policy.test/*"])
        h.js("commit(1, 0, 'http://both.test/');")
        #expect(h.strings("executedNames()") == ["set-constant(gate,false)"])

        h.js("__native.response.settings.enablePagePolicies = true; __native.response.settings.enableScriptlets = false; __executeCalls.length = 0;")
        h.js("chrome.runtime.onMessage._fire({ type: 'FORCE_SYNC' }, { url: 'safari-web-extension://test/popup.html' }, () => {});")
        #expect(h.strings(websites) == ["*://*.policy.test/*"], "It has only an HTML filter, which has its own switch")
        h.js("commit(1, 0, 'http://both.test/');")
        #expect(h.strings("executedNames()") == ["forbid(workers)"])
    }

    @Test("A rule can name the ending of many websites, or leave it out")
    func endings() async throws {
        let h = try await Harness(customRules: """
        [uBlock Origin]
        pl##+js(set-constant, polish, true)
        shop.pl,~pl,example##+js(set-constant, shop, true)
        """)
        try h.loadWorker()
        for (page, scriptlets) in ["news.pl": ["set-constant(polish,true)"], "www.shop.pl": ["set-constant(polish,true)"], "a.example": ["set-constant(shop,true)"], "npl.test": []] {
            h.js("__executeCalls.length = 0; commit(1, 0, 'http://\(page)/');")
            #expect(h.strings("executedNames()") == scriptlets, "\(page)")
        }
    }

    @Test("A tracking page that a server led to is replaced, unless the switch is off", arguments: [true, false])
    func trackingPageIsReplaced(isOn: Bool) async throws {
        let h = try await Harness(customRules: #"||t.test/go?$doc,urlskip=/url=(.+)/"#)
        try await h.store.mutateConfiguration { $0.webExtensionSettings.skipsTrackingPages = isOn }
        let response = await h.handler.handleMessageResponse(["action": "getBundle", "currentHash": ""])
        h.js("__native.response = \(String(decoding: try JSONSerialization.data(withJSONObject: response.dictionary), as: UTF8.self));")
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        h.js("for (const page of ['go?url=https://goal.test/', 'other?url=https://goal.test/']) commit(1, 0, 'https://t.test/' + page); commit(1, 5, 'https://t.test/go?url=https://frame.test/');")
        #expect(h.strings("__executeCalls.flatMap((call) => call.args || []).filter((value) => typeof value === 'string')") == (isOn ? ["https://goal.test/"] : []))
    }

    @Test("With blocking switched off, nothing of it runs and the add-ons go on, until the popup turns it on again")
    func blockingSwitchedOff() async throws {
        let h = try await Harness(customRules: "a.test##+js(set-constant, gate, false)\na.test##.ad:has-text(x)\n||dnr.test^$removeparam=foo")
        func respond() async throws {
            let response = await h.handler.handleMessageResponse(["action": "getBundle", "currentHash": ""])
            h.js("__native.response = \(String(decoding: try JSONSerialization.data(withJSONObject: response.dictionary), as: UTF8.self));")
        }
        func ask(_ message: String, from url: String = "safari-web-extension://test/popup.html") {
            h.js("globalThis.__answer = null; chrome.runtime.onMessage._fire(\(message), { url: '\(url)' }, (r) => { __answer = r; });")
        }
        try await h.store.mutateConfiguration { $0.addOns[.skipSponsors] = true }
        try await respond()
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        #expect(!h.strings("registeredMatches('aspis-static-youtube')").isEmpty && h.js("__dnr.length > 0").toBool())

        try await h.store.mutateConfiguration { $0.isBlockingOn = false }
        try await respond()
        ask("{ type: 'GET_POPUP_STATUS', tabId: 1, tabURL: 'https://a.test/' }")
        #expect(h.js("__answer.settings.isBlockingOn === false").toBool())
        #expect(h.js("__buttonIcon").toString() == "icons/icon-48.png")
        #expect(h.strings("[...__registered.keys()]") == ["aspis-static-sponsors"])
        #expect(h.js("__dnr.length").toInt32() == 0)
        h.js("__executeCalls.length = 0; commit(1, 0, 'https://a.test/');")
        #expect(h.js("__executeCalls.length").toInt32() == 0)
        ask("{ type: 'GET_SITE_RULES', hostname: 'a.test' }", from: "https://a.test/")
        #expect(h.js("__answer.enableProceduralCosmetics === false").toBool())

        ask("{ type: 'TURN_BLOCKING_ON' }", from: "https://a.test/")
        #expect(!h.js("__answer.ok").toBool()) // Not from a page.
        #expect(await h.handler.handleMessageResponse(["action": "turnBlockingOn"]).dictionary["ok"] as? Bool == true)
        #expect(await h.store.loadConfiguration().isBlockingOn)
        try await respond()
        ask("{ type: 'TURN_BLOCKING_ON' }")
        #expect(h.js("__answer.ok").toBool())
        #expect(h.js("__native.calls.some((c) => c.action === 'turnBlockingOn')").toBool())
        #expect(!h.strings("registeredMatches('aspis-static-youtube')").isEmpty && h.js("__dnr.length > 0").toBool())
        #expect(h.js("__buttonIcon").toString() == "icons/teal-48.png")
    }

    @Test("The popup names the add-ons that run on a website and can switch them off")
    func addOnsInPopup() async throws {
        let h = try await Harness(customRules: "")
        func respond() async throws {
            let response = await h.handler.handleMessageResponse(["action": "getBundle", "currentHash": ""])
            h.js("__native.response = \(String(decoding: try JSONSerialization.data(withJSONObject: response.dictionary), as: UTF8.self));")
        }
        func ask(_ message: String, from url: String = "safari-web-extension://test/popup.html") {
            h.js("globalThis.__answer = null; chrome.runtime.onMessage._fire(\(message), { url: '\(url)' }, (r) => { __answer = r; });")
        }
        func addOns(on url: String) -> [String] {
            ask("{ type: 'GET_POPUP_STATUS', tabId: 1, tabURL: '\(url)' }")
            return h.strings("__answer.addons")
        }
        try await h.store.mutateConfiguration {
            $0.addOns[.skipSponsors] = true
            $0.addOns[.showDislikes] = true
        }
        try await respond()
        try h.loadWorker()
        #expect(addOns(on: "https://www.youtube.com/watch?v=1") == ["skipsSponsors", "showsDislikes"])
        #expect(addOns(on: "https://www.youtube-nocookie.com/embed/1") == ["skipsSponsors"])
        #expect(addOns(on: "https://a.test/").isEmpty)
        #expect(addOns(on: "").isEmpty)

        ask("{ type: 'SET_ADDON', setting: 'skipsSponsors', isOn: false }", from: "https://www.youtube.com/")
        #expect(!h.js("__answer.ok").toBool()) // Not from a page.
        ask("{ type: 'SET_ADDON', setting: 'skipsSponsors', isOn: false }")
        #expect(h.js("__native.calls.some((c) => c.action === 'setAddOn' && c.setting === 'skipsSponsors' && c.isOn === 'false')").toBool())

        // The app's side. It knows only the add-ons of its build.
        func set(_ setting: String, _ isOn: String) async -> Bool {
            await h.handler.handleMessageResponse(["action": "setAddOn", "setting": setting, "isOn": isOn]).dictionary["ok"] as? Bool == true
        }
        #expect(await set("skipsSponsors", "false"))
        #expect(await h.store.loadConfiguration().addOns == AddOnSettings([.showDislikes]))
        #expect(await set("skipsSponsors", "true"))
        #expect(await h.store.loadConfiguration().addOns[.skipSponsors])
        #expect(await !set("isBlockingOn", "false"))
        let store = h.store
        let limited = WebExtensionNativeMessageHandler(store: store, features: [.skipSponsors])
        #expect(await limited.handleMessageResponse(["action": "setAddOn", "setting": "showsBetterTitles", "isOn": "true"]).dictionary["ok"] as? Bool == false)
    }

    @Test("After Safari restarts, the button has its colour before the app answers")
    func buttonRemembersTheme() async throws {
        let h = try await Harness(customRules: "")
        h.js("chrome.storage.local._data.aspisSettings = { theme: 'crimson' };")
        try h.loadWorker()
        #expect(h.js("__buttonIcon").toString() == "icons/crimson-48.png")
    }

    @Test("The button is grey in a tab with a paused website, and only there")
    func buttonOfPausedWebsite() async throws {
        let h = try await Harness(customRules: "")
        func icon(_ tab: Int) -> String { h.js("(__tabIcons[\(tab)] ?? __buttonIcon).replace(/^icons\\/|-48.png$/g, '')").toString() }
        func sync(theme: String, paused: [String]) {
            h.js("__native.response.settings.theme = '\(theme)'; __native.response.allowlistedDomains = \(paused); __now += 61000; syncFromNativeApp(false);")
        }
        // Safari would ask the person about every website that is open.
        h.js("chrome.tabs.query = async () => { throw new Error('asked for all tabs'); };")
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")

        sync(theme: "bronze", paused: ["shop.test"])
        h.js("commit(1, 0, 'https://www.shop.test/'); commit(2, 0, 'https://news.test/'); commit(2, 5, 'https://shop.test/frame');")
        #expect((1...2).map(icon) == ["icon", "bronze"])
        sync(theme: "indigo", paused: ["shop.test"])
        #expect((1...2).map(icon) == ["icon", "indigo"])

        // The popup loads the page again after it paused a website or went on there.
        sync(theme: "indigo", paused: [])
        h.js("commit(1, 0, 'https://www.shop.test/');")
        #expect((1...2).map(icon) == ["indigo", "indigo"])
        #expect(h.js("Object.keys(chrome.storage.session._data).some((key) => key.startsWith('greyTab'))").toBool() == false)
    }

    @Test("The grey button has enough colour, or Safari paints it blue", arguments: ["icon-48", "icon-96"])
    func greyButtonKeepsItsColour(name: String) throws {
        let data = try Data(contentsOf: Self.resourcesURL.appending(path: "icons/\(name).png"))
        let picture = try #require(NSBitmapImageRep(data: data))
        let centre = picture.pixelsWide / 2 // The bar on the shield.
        let colour = try #require(picture.colorAt(x: centre, y: centre)?.usingColorSpace(.sRGB))
        let parts = [colour.redComponent, colour.greenComponent, colour.blueComponent]
        // Tried in Safari on iPadOS 27: 0.08 is painted blue, 0.11 is not.
        #expect(try #require(parts.max()) - #require(parts.min()) > 0.12)
    }

    @Test("A script does not go into a tab that shows another website by now")
    func tabThatMovedOn() async throws {
        let h = try await Harness(customRules: "a.test##+js(set-constant, gate, 1)")
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        func scripts(shown: String) -> Int32 {
            h.js("__executeCalls.length = 0; __tabURL = '\(shown)'; commit(1, 0, 'https://a.test/');")
            return h.js("__executeCalls.length").toInt32()
        }
        #expect(scripts(shown: "https://a.test/other") == 1)
        #expect(scripts(shown: "https://b.test/") == 0)
    }

    @Test("If Safari rejects the list DNR rules, the built-in tracking rules are still installed")
    func dnrFallbackKeepsBaselineRule() async throws {
        let h = try await Harness(customRules: "||dnr.test^$removeparam=foo")
        h.js("__dnrRejectListRules = true;")
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        let builtIn = Int32(WebExtensionCompiler.baselineTrackingParams.count)
        #expect(h.js("__dnr.length").toInt32() == builtIn)
        #expect(h.js("__dnr.every((r) => r.id < \(WebExtensionCompiler.firstListDNRRuleID))").toBool())

        h.js("__dnrRejectListRules = false; chrome.runtime.onMessage._fire({ type: 'FORCE_SYNC' }, { url: 'safari-web-extension://test/popup.html' }, () => {});")
        #expect(h.js("__dnr.length").toInt32() == builtIn + 1)
        #expect(h.js("new Set(__dnr.map((r) => r.priority)).size").toInt32() == 1)
    }

    @Test("Rules that Safari did not take, because its storage was locked, get in with the next sync, and nothing is tried without end")
    func lockedRuleStorage() async throws {
        let h = try await Harness(customRules: "||dnr.test^$removeparam=foo")
        h.js("__dnrIsLocked = true; __native.response.settings.asksNotToSell = true;")
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'update' });")
        #expect(h.js("__dnr.length").toInt32() == 0)

        let sync = "__now += 61000; commit(1, 0, 'https://example.com/');"
        h.js("__dnrIsLocked = false; \(sync)")
        #expect(h.js("__dnr.length").toInt32() == Int32(WebExtensionCompiler.baselineTrackingParams.count) + 2)
        h.js("__dnrTries = 0; \(sync)")
        #expect(h.js("__dnrTries").toInt32() == 0, "Safari has them all")

        // It refuses for good: a few more tries, then none until there are other rules.
        h.js("__dnrIsLocked = true; __native.response.settings.enableTrackingParamStripping = false; \(sync)")
        h.js("__native.response.settings.enableTrackingParamStripping = true;")
        for _ in 1...8 { h.js(sync) }
        h.js("__dnrTries = 0; \(sync)")
        #expect(h.js("__dnrTries").toInt32() == 0)
    }

    @Test("Every text the popup, the picker and the add-ons show exists in every language")
    func textsAreTranslated() throws {
        func file(_ path: String) throws -> Data {
            try Data(contentsOf: Self.resourcesURL.appendingPathComponent(path))
        }
        let sources = try ["popup.html", "popup.js", "picker.js", "addon-sponsors.js", "addon-dislikes.js", "addon-titles.js"].map { try String(decoding: file($0), as: UTF8.self) }.joined()
        let used = Set(sources.matches(of: /(?:\bt\(|data-i18n=)"([a-z_]+)"/).map { String($0.1) })
        #expect(used.contains("picker_choose") && used.contains("sync") && used.contains("sponsor_skipped"))
        for language in ["de", "en", "es", "fr", "it", "ja", "pt_BR"] {
            let messages = try #require(JSONSerialization.jsonObject(with: file("_locales/\(language)/messages.json")) as? [String: Any])
            #expect(used.subtracting(messages.keys) == [])
            let rules = try #require((messages["rules"] as? [String: String])?["message"])
            #expect(rules.contains("$1") && rules.contains("$2"))
            let description = try #require((messages["extension_description"] as? [String: String])?["message"])
            #expect(description.count <= 112, "App Store Connect refuses a longer one")
            #expect(messages.keys.filter { !sources.contains("\"\($0)\"") }.sorted() == ["extension_description", "extension_name"])
        }
    }
}
#endif
