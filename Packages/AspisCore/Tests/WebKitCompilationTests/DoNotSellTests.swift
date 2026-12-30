// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
@testable import AspisCore
import Foundation
import Testing
import WebKit

@Suite("Add-ons: Do Not Sell My Data")
@MainActor
struct DoNotSellTests {
    @Test("The add-ons for all websites have the names in Aspis: Extra that the app saves for single websites")
    func names() async throws {
        let h = try await WebExtensionServiceWorkerTests.Harness(customRules: "")
        try h.loadWorker()
        let expected = AddOn.allCases.compactMap { addOn in addOn.websitePart.map { "\(addOn.extensionSetting) \($0.rawValue)" } }
        #expect(h.js("PAGE_ADDONS.map(({ setting, part }) => `${setting} ${part}`).join()").toString() == expected.joined(separator: ","))
    }

    @Test("Its rule comes and goes with its switch, and leaves the rules for links alone")
    func rule() async throws {
        let h = try await WebExtensionServiceWorkerTests.Harness(customRules: "")
        try h.loadWorker()
        h.js("chrome.runtime.onInstalled._fire({ reason: 'install' });")
        let forLinks = h.js("__dnr.length").toInt32()
        #expect(forLinks > 0)
        func rules(after change: String) -> String {
            h.js("\(change); __now += 61000; commit(1, 0, 'https://example.com/');")
            return h.js("JSON.stringify([__dnr.length, __dnr.find((r) => r.action.type === 'modifyHeaders')?.condition.excludedRequestDomains])").toString()
        }
        #expect(rules(after: "__native.response.settings.asksNotToSell = true") == "[\(forLinks + 1),null]")
        #expect(rules(after: "__native.response.allowlistedDomains = ['paused.test']") == "[\(forLinks + 1),[\"paused.test\"]]")
        // An exception for this website alone, beside a pause. One for another part changes nothing.
        #expect(rules(after: "__native.response.partsOff = { doNotSell: ['shop.test'], ads: ['news.test'] }") == "[\(forLinks + 1),[\"paused.test\",\"shop.test\"]]")
        #expect(rules(after: "__native.response.partsOff = {}") == "[\(forLinks + 1),[\"paused.test\"]]")
        #expect(rules(after: "__native.response.settings.enableTrackingParamStripping = false") == "[1,[\"paused.test\"]]")
        #expect(rules(after: "__native.response.settings.asksNotToSell = false") == "[0,null]")
    }
}

extension InTheBrowser {
    @Suite("Do Not Sell My Data")
    @MainActor
    struct DoNotSell {
        @Test("Every request has the signal, also to others and beside the rules for links, but none on or to a website without it")
        func signal() async throws {
            guard #available(macOS 15.4, *) else { return }
            let page = "<html><body><script>answered = fetch('http://other.test/data').catch(() => {})</script></body></html>"
            let browser = try await ExtensionBrowser(
                snapshotRules: "", liveRules: "", pages: ["news.test": page, "paused.test": page, "shop.test": page, "links.test": page]
            ) {
                $0.addOns[.doNotSell] = true
                $0.setPaused(true, on: "paused.test")
                $0.set(.doNotSell, isOn: false, on: "shop.test")
                $0.set(.links, isOn: false, on: "links.test")
            }
            // `?` is what is left of the address without its tracking parameter: the rules for links go on.
            try await browser.eventually("the signal in the page and to both websites") {
                _ = try await browser.load("http://news.test/?utm_source=mail")
                _ = try await browser.js("await answered") // Or its last request would count as one of the paused website.
                let isInPage = try await browser.js("navigator.globalPrivacyControl === true") == "1"
                return isInPage && Set(["GET news.test/?", "GET other.test/data"]).isSubset(of: browser.proxy.requests(with: "sec-gpc: 1")) ? () : nil
            }
            // Where only the links are left alone, the signal goes on.
            _ = try await browser.load("http://links.test/?utm_source=mail")
            _ = try await browser.js("await answered")
            #expect(browser.proxy.requests(with: "sec-gpc: 1").contains("GET links.test/?utm_source=mail"))

            let before = browser.proxy.requests(with: "sec-gpc: 1").count
            for website in ["paused.test", "shop.test"] {
                _ = try await browser.load("http://\(website)/")
                _ = try await browser.js("await answered")
                #expect(browser.proxy.requests().suffix(2) == ["GET \(website)/", "GET other.test/data"])
                #expect(browser.proxy.requests(with: "sec-gpc: 1").count == before)
                #expect(try await browser.js("String(navigator.globalPrivacyControl)") != "true")
            }
            browser.close()
        }
    }
}
#endif
