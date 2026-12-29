// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import AspisModel
import Foundation
import Testing
#if canImport(JavaScriptCore)
import JavaScriptCore

@Suite("Website Not Working? — leaving out one part of Aspis on a website")
struct WebsiteFixTests {
    typealias Harness = WebExtensionServiceWorkerTests.Harness

    /// The worker with an app that really answers: `ask` sends a message and passes on what the worker asks the app for.
    final class Extension {
        let harness: Harness

        init(rules: String) async throws {
            harness = try await Harness(customRules: rules)
            try harness.loadWorker()
            harness.js("""
            chrome.runtime.onInstalled._fire({ reason: 'install' });
            globalThis.__waiting = [];
            chrome.runtime.sendNativeMessage = (_id, message) => new Promise((resolve) => __waiting.push({ message, resolve }));
            """)
            for part in [ProtectionCategory.ads, .trackers] { try await harness.store.mutateConfiguration { $0.set(part, isOn: true) } }
        }

        var config: AspisConfiguration { get async { await harness.store.loadConfiguration() } }

        /// Answers until the worker asks nothing any more.
        func settle() async throws {
            while let message = harness.js("__waiting[0]?.message").toDictionary() as? [String: String] {
                // Never the real update, which would download the lists.
                let answer = message["action"] == "updateLists" ? NativeJSONResponse(["ok": true, "updated": false]) : await harness.handler.handleMessageResponse(message)
                let json = String(decoding: try JSONSerialization.data(withJSONObject: answer.dictionary), as: UTF8.self)
                harness.js("__waiting.shift().resolve(\(json));")
            }
        }

        @discardableResult
        func ask(_ message: String, from sender: String = "safari-web-extension://test/popup.html") async throws -> [String: Any] {
            harness.js("globalThis.__answer = null; chrome.runtime.onMessage._fire(\(message), { url: '\(sender)' }, (r) => { __answer = r; });")
            try await settle()
            return harness.js("__answer").toDictionary() as? [String: Any] ?? [:]
        }

        var openedTabs: [String] { harness.js("__createdTabs").toArray() as? [String] ?? [] }

        func status() async throws -> [String: Any] { try await ask("{ type: 'GET_POPUP_STATUS', tabId: 1, tabURL: 'https://www.shop.test/' }") }
    }

    @Test("One part after another is off, until the website works. Only that one stays off")
    func finding() async throws {
        let ext = try await Extension(rules: "shop.test##.banner")
        #expect(try await ext.ask("{ type: 'START_FIX', domain: 'www.shop.test' }")["step"] as? String == "page")
        #expect(await ext.config.partsOff(on: "shop.test") == [.page])
        // Safari closed the popup in between.
        #expect(try await ext.status()["fixStep"] as? String == "page")

        #expect(try await ext.ask("{ type: 'ANSWER_FIX', domain: 'www.shop.test', works: false }")["step"] as? String == "nuisances")
        #expect(await ext.config.partsOff(on: "shop.test") == [.nuisances])
        let end = try await ext.ask("{ type: 'ANSWER_FIX', domain: 'www.shop.test', works: true }")
        #expect(end["isFixed"] as? Bool == true && end["found"] as? String == "nuisances")
        #expect(await ext.config.partsOff(on: "shop.test") == [.nuisances])
        let status = try await ext.status()
        #expect(status["fixStep"] == nil || status["fixStep"] is NSNull)
        #expect(status["partsOff"] as? [String] == ["nuisances"])
    }

    @Test("A report fills in the form on GitHub, names the website but no page, and only the popup can open it")
    func report() async throws {
        let form = try String(contentsOf: WebExtensionServiceWorkerTests.resourcesURL.deletingLastPathComponent()
            .appending(path: ".github/ISSUE_TEMPLATE/website.yml"), encoding: .utf8)
        let report = WebsiteReport(website: "shop.test", part: "ads", system: "1.3.0, iPhone, iOS 27.3.0")
        let items = try #require(report.address.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems })
        #expect(items.first == URLQueryItem(name: "template", value: "website.yml"))
        for item in items.dropFirst(2) { #expect(form.contains("    id: \(item.name)\n"), "\(item.name)") }

        let ext = try await Extension(rules: "")
        let message = "{ type: 'OPEN_REPORT', domain: 'www.shop.test', part: 'ads' }"
        #expect(try await ext.ask(message, from: "https://shop.test/")["ok"] as? Bool == false)
        #expect(ext.openedTabs.isEmpty)
        #expect(try await ext.ask(message)["ok"] as? Bool == true)
        let opened = ext.openedTabs
        #expect(opened.count == 1 && opened[0].hasPrefix("https://github.com/GioBar00/aspis/issues/new?template=website.yml&title=shop.test&"))
    }

    @Test("If even a pause does not help, everything is as it was before")
    func notAspis() async throws {
        let ext = try await Extension(rules: "shop.test##.banner")
        try await ext.ask("{ type: 'SET_PARTS_OFF', domain: 'www.shop.test', parts: ['ads'] }")
        var tried: [String] = []
        var answer = try await ext.ask("{ type: 'START_FIX', domain: 'www.shop.test' }")
        while let step = answer["step"] as? String, tried.count < 10 {
            tried.append(step)
            #expect(await ext.config.allowlistedDomains.isEmpty == (step != "everything"))
            answer = try await ext.ask("{ type: 'ANSWER_FIX', domain: 'www.shop.test', works: false }")
        }
        #expect(tried == ["page", "nuisances", "trackers", "links", "ownRules", "everything"])
        #expect(answer["isFixed"] as? Bool == false)
        #expect(await ext.config.exemptions == WebsiteExemptions(exceptions: [WebsiteException(website: "shop.test", parts: [.ads])]))
    }

    @Test("Stopping puts everything back, and a page can start none of it")
    func stopping() async throws {
        let ext = try await Extension(rules: "")
        #expect(try await ext.ask("{ type: 'START_FIX', domain: 'shop.test' }", from: "https://shop.test/")["ok"] as? Bool == false)
        try await ext.ask("{ type: 'START_FIX', domain: 'shop.test' }")
        #expect(try await ext.ask("{ type: 'STOP_FIX', domain: 'shop.test' }")["ok"] as? Bool == true)
        #expect(await ext.config.exemptions == WebsiteExemptions())
        #expect(try await ext.ask("{ type: 'ANSWER_FIX', domain: 'shop.test', works: true }")["ok"] as? Bool == false)
    }

    @Test("What is off on a website stays away there, also in frames, and the other parts and websites go on", arguments: [
        (WebsitePart?.none, ["set-constant", "procedural", "click", "skip"]), (.page, ["click", "skip"]),
        (.nuisances, ["set-constant", "procedural", "skip"]), (.links, ["set-constant", "procedural", "click"]), (.ads, ["set-constant", "procedural", "click", "skip"])
    ])
    func leavingOut(part: WebsitePart?, expected: [String]) async throws {
        let ext = try await Extension(rules: """
        shop.test,other.test##+js(set-constant, gate, false)
        shop.test,other.test##.ad:has-text(x)
        shop.test,other.test##+js(trusted-click-element, .no)
        ||t.test/go?$doc,urlskip=/url=(.+)/
        """)
        try await ext.ask("{ type: 'SET_PARTS_OFF', domain: 'shop.test', parts: ['\(part?.rawValue ?? "")'] }")
        #expect(await ext.config.partsOff(on: "shop.test") == Set([part].compactMap(\.self)))

        func running(on host: String, in page: String) async throws -> [String] {
            ext.harness.js("""
            __tabURL = 'https://\(page)/'; globalThis.__rules = null; globalThis.__goal = null; __executeCalls.length = 0;
            commit(1, \(host == page ? 0 : 5), 'https://\(host)/');
            chrome.runtime.onMessage._fire({ type: 'GET_SITE_RULES' }, { url: 'https://\(host)/', tab: { id: 1, url: __tabURL } }, (r) => { __rules = r; });
            skippedAddress('https://t.test/go?url=https://goal.test/', '\(page)').then((address) => { __goal = address; });
            """)
            try await ext.settle()
            return ext.harness.strings("""
            [...__executeCalls.flatMap((c) => c.args?.[0] ?? []).map((inv) => inv.name),
             __rules.enableProceduralCosmetics && __rules.procedural.length > 0 && "procedural",
             __rules.bannerClicks.length > 0 && "click", __goal && "skip"].filter(Boolean)
            """)
        }
        #expect(try await running(on: "www.shop.test", in: "www.shop.test") == expected)
        #expect(try await running(on: "other.test", in: "shop.test") == expected)
        #expect(try await running(on: "other.test", in: "other.test") == ["set-constant", "procedural", "click", "skip"])
    }

    @Test("Changing one website changes only the blocker it is about, and gives the same as compiling everything", arguments: WebsitePart.allCases)
    func patching(part: WebsitePart) async throws {
        let ext = try await Extension(rules: "||own.test^\nshop.test##.ad\n||x.test^$removeparam=foo")
        func files() async throws -> [ContentBlockerSlot: Data] {
            var all: [ContentBlockerSlot: Data] = [:]
            for slot in ContentBlockerSlot.allCases { all[slot] = try Data(contentsOf: await ext.harness.store.compiledSlotURL(for: slot)) }
            return all
        }
        _ = try await SmartListUpdater(store: ext.harness.store).compileLocal(forceReloadAll: true)
        let before = try await files()
        try await ext.ask("{ type: 'SET_PARTS_OFF', domain: 'shop.test', parts: ['\(part.rawValue)'] }")
        let patched = try await files()
        let hash = await ext.config.webExtensionBundleHash
        #expect(ContentBlockerSlot.allCases.filter { before[$0] != patched[$0] } == [part.slot].compactMap(\.self))

        _ = try await SmartListUpdater(store: ext.harness.store).compileLocal(forceReloadAll: true)
        #expect(try await files() == patched)
        #expect(await ext.config.webExtensionBundleHash == hash)

        try await ext.ask("{ type: 'SET_PARTS_OFF', domain: 'shop.test', parts: [] }")
        #expect(try await files() == before)
    }

    @Test("A script that Safari runs by itself also leaves the website out")
    func registration() async throws {
        let ext = try await Extension(rules: "shop.test##+js(set-constant, gate, false)\nother.test##+js(set-constant, gate, false)")
        try await ext.harness.useSnapshotOfCurrentBundle()
        try await ext.ask("{ type: 'FORCE_SYNC' }")
        func matches() -> [String] { ext.harness.strings("[...__registered.values()].flatMap((s) => s.matches).filter((m) => m.endsWith('.test/*')).sort()") }
        #expect(matches() == ["*://*.other.test/*", "*://*.shop.test/*"])
        try await ext.ask("{ type: 'SET_PARTS_OFF', domain: 'shop.test', parts: ['page'] }")
        #expect(matches() == ["*://*.other.test/*"])
        try await ext.ask("{ type: 'SET_PARTS_OFF', domain: 'shop.test', parts: [] }")
        #expect(matches() == ["*://*.other.test/*", "*://*.shop.test/*"])
    }

    @Test("The popup calls each part as the app does")
    func titles() throws {
        let source = try String(contentsOf: WebExtensionServiceWorkerTests.resourcesURL.appending(path: "popup.js"), encoding: .utf8)
        let messages = try #require(JSONSerialization.jsonObject(
            with: Data(contentsOf: WebExtensionServiceWorkerTests.resourcesURL.appending(path: "_locales/en/messages.json"))
        ) as? [String: [String: String]])
        for part in WebsitePart.allCases {
            let key = try #require(source.firstMatch(of: try Regex("\\b\(part.rawValue): t\\(\"([a-z_]+)\"\\)", as: (Substring, Substring).self))?.1)
            #expect(messages[String(key)]?["message"] == part.title)
        }
    }
}
#endif
