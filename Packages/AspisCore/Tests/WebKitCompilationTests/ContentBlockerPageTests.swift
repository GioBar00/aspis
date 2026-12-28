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

/// Compiles filter rules with `SafariRuleCompiler`, loads every slot into WebKit as content rule lists,
/// and opens pages served by a local proxy, so the tests see what a page in Safari sees.
///
/// Pages report what they see by requesting `/report?…` from their own host: a frame on another site
/// cannot be read from the top page, but its requests reach the proxy log.
@Suite("Layer 1 — content blockers on real pages", .serialized)
@MainActor
struct ContentBlockerPageTests {

    /// A page that reports, after it loads, whether each element with `data-k` is hidden.
    static func page(_ body: String) -> String {
        """
        <html><head><title>loaded</title></head><body>\(body)
        <script>
        addEventListener("load", () => setTimeout(() => {
          for (const e of document.querySelectorAll("[data-k]"))
            fetch("/report?k=" + e.dataset.k + "&d=" + getComputedStyle(e).display);
        }, 200));
        </script></body></html>
        """
    }

    /// A frame a script writes, as ad slots often are: it has no load of its own, and reports `k=blank`.
    static let scriptWrittenFrame = #"""
        <iframe id="written"></iframe><script>
        const doc = document.getElementById("written").contentDocument;
        doc.open();
        doc.write('<div class="ad">w</div><script>setTimeout(() => parent.fetch("/report?k=blank&d=" + getComputedStyle(document.querySelector(".ad")).display), 200)<\/script>');
        doc.close();
        </script>
        """#

    @Test("A block rule for a path never stops a page whose own address contains it (engine-3)")
    func pathRulesLeavePagesAlone() async throws {
        let blocker = try await ContentBlockerPage(
            lists: [(
                """
                /ad-manager/*
                /jquery.adi.js
                ||cdn.example/adlib/$~image
                ||strict.example^
                ||badware.*^
                """, .ads
            )],
            pages: [
                "code.example": Self.page("""
                    <div data-k="page">p</div>
                    <script src="http://cdn.example/adlib/x.js"></script>
                    <script src="http://code.example/ad-manager/sdk.js"></script>
                    <iframe src="http://frames.example/ad-manager/slot"></iframe>
                    """)
            ]
        )
        // Pages whose address contains a path pattern open.
        #expect(try await blocker.load("http://code.example/ad-manager/docs"))
        try await blocker.waitForRequest("GET code.example/report")
        #expect(try await blocker.load("http://code.example/repo/jquery.adi.js"))
        #expect(try await blocker.load("http://cdn.example/adlib/readme"))
        // The rules still block scripts and frames with those addresses.
        #expect(!blocker.proxy.requests().contains { $0.hasPrefix("GET code.example/ad-manager/sdk.js") })
        #expect(!blocker.proxy.requests().contains { $0.hasPrefix("GET cdn.example/adlib/x.js") })
        #expect(!blocker.proxy.requests().contains { $0.hasPrefix("GET frames.example/ad-manager/slot") })
        // A rule for a whole host, or an entity, still blocks its pages.
        #expect(try await !blocker.load("http://strict.example/"))
        #expect(try await !blocker.load("http://www.badware.co.uk/"))
        blocker.close()
    }

    @Test("$denyallow blocks all hosts but the ones it names, and lifts no other block or hide")
    func requestHostExclusions() async throws {
        let blocker = try await ContentBlockerPage(
            lists: [(
                """
                ##.ad
                ||cdn.example/tracker.js
                *$3p,denyallow=cdn.example,domain=site.example
                """, .ads
            )],
            pages: [
                "site.example": Self.page("""
                    <div class="ad" data-k="ad">a</div>
                    <script src="http://random.example/a.js"></script>
                    <script src="http://cdn.example/lib.js"></script>
                    <script src="http://cdn.example/tracker.js"></script>
                    <iframe src="http://random.example/frame"></iframe>
                    <iframe src="http://cdn.example/frame"></iframe>
                    """),
                "other.example": Self.page(#"<div data-k="x">x</div><script src="http://random.example/b.js"></script>"#),
                "cdn.example": Self.page(#"<div class="ad" data-k="framed">a</div>"#)
            ]
        )
        #expect(try await blocker.load("http://site.example/"))
        try await blocker.waitForRequest("GET cdn.example/report?k=framed&d=none")
        try await blocker.waitForRequest("GET site.example/report?k=ad&d=none")
        #expect(try await blocker.load("http://other.example/"))
        try await blocker.waitForRequest("GET random.example/b.js")
        let requests = blocker.proxy.requests()
        #expect(requests.contains { $0.hasPrefix("GET cdn.example/lib.js") })
        #expect(!requests.contains { $0.hasPrefix("GET cdn.example/tracker.js") })
        #expect(!requests.contains { $0.hasPrefix("GET random.example/a.js") || $0.hasPrefix("GET random.example/frame") })
        blocker.close()
    }

    @Test("The list against intruders keeps websites away from devices at home, but not those devices from each other")
    func localNetwork() async throws {
        let part = #"(?:[1-9]?\d|1\d\d|2(?:[0-4]\d|5[0-5]))"#
        let atHome = "$3p,domain=~localhost|~127.0.0.1|~[::1]|~0.0.0.0|~[::]|~local"
        let devices = ["10.0.0.138", "172.16.0.1", "172.31.255.254", "192.168.1.1", "fritz.box", "nas.local", "[fd00::1]"]
        let others = ["172.32.0.1", "192.169.1.1", "10.example", "local.example"]
        let body = Self.page((devices + others).map { #"<script src="http://\#($0)/a.js"></script>"# }.joined() + #"<p data-k="done">d</p>"#)
        let blocker = try await ContentBlockerPage(
            lists: [(
                #"""
                [uBlock Origin]
                /^\w+:\/\/10\.(?:(?:\#(part))\.){2}(?:\#(part))[:/]/\#(atHome)
                /^\w+:\/\/172\.(?:1[6-9]|2\d|3[01])(?:\.\#(part)){2}[:/]/\#(atHome)
                /^\w+:\/\/192\.168(?:\.\#(part)){2}[:/]/\#(atHome)
                /^\w+:\/\/\[f(?:[cd][0-9a-f]|e[89a-f])[0-9a-f]:[0-9a-f:]+\][:/]/\#(atHome)
                ||local^\#(atHome)
                ||fritz.box^\#(atHome)
                """#, .security
            )],
            pages: ["site.example": body, "nas.local": body, "192.168.1.1": body]
        )
        func reached(from page: String) async throws -> Set<String> {
            let before = blocker.proxy.requests().count
            #expect(try await blocker.load("http://\(page)/"), "\(page)")
            try await blocker.waitForRequest("GET \(page)/report?k=done")
            let asked = blocker.proxy.requests().dropFirst(before)
            return Set((devices + others).filter { host in asked.contains { $0.hasPrefix("GET \(host)/a.js") } })
        }
        #expect(try await reached(from: "site.example") == Set(others))
        #expect(try await reached(from: "nas.local") == Set(devices + others))
        // The page of a router opens, and may load its own files.
        #expect(try await reached(from: "192.168.1.1").contains("192.168.1.1"))
        blocker.close()
    }

    @Test("A rule can name the ending of many websites, or leave it out")
    func endings() async throws {
        let body = Self.page(#"""
            <div class="ad" data-k="ad">a</div><div class="promo" data-k="promo">p</div><script src="http://cdn.example/x.js"></script>
            """#)
        let pages = ["news.pl": body, "www.shop.pl": body, "notpl.example": body, "school.edu": body]
        let blocker = try await ContentBlockerPage(
            lists: [("pl##.ad\n~edu##.promo\n||cdn.example^$domain=pl|top", .ads)], pages: pages
        )
        for (page, ad, promo) in [("news.pl", true, true), ("www.shop.pl", true, true), ("notpl.example", false, true), ("school.edu", false, false)] {
            #expect(try await blocker.load("http://\(page)/"))
            try await blocker.waitForRequest("GET \(page)/report?k=ad&d=\(ad ? "none" : "block")")
            try await blocker.waitForRequest("GET \(page)/report?k=promo&d=\(promo ? "none" : "block")")
        }
        #expect(blocker.proxy.requests().filter { $0.hasPrefix("GET cdn.example/x.js") }.count == 2)
        blocker.close()
    }

    @Test("A rule can be about websites with a changing name, or about all but the ones with a name under any ending")
    func changingNames() async throws {
        let page = Self.page("""
            <div data-k="ad" class="ad">a</div><script src="http://cdn.example/moving.js"></script><script src="http://cdn.example/elsewhere.js"></script>
            """)
        let hosts = ["manga12.test", "www.manga7.test", "manga.test", "shop.test", "www.shop.example"]
        let blocker = try await ContentBlockerPage(
            lists: [(
                """
                /^(www\\.)?manga[0-9]+\\.test$/##.ad
                ||cdn.example/moving.js$domain=/manga[0-9]+\\.(test\\|example)/
                ||cdn.example/elsewhere.js$domain=~shop.*|~manga.test
                """, .ads
            )],
            pages: Dictionary(uniqueKeysWithValues: hosts.map { ($0, page) })
        )
        for host in hosts {
            let before = blocker.proxy.requests().count
            let isMoving = host.contains("manga") && host != "manga.test"
            #expect(try await blocker.reports(from: [host]) == [host: ["ad=\(isMoving ? "none" : "block")"]])
            let loaded = blocker.proxy.requests().dropFirst(before)
            #expect(loaded.contains { $0.hasPrefix("GET cdn.example/moving.js") } == !isMoving, "\(host)")
            #expect(loaded.contains { $0.hasPrefix("GET cdn.example/elsewhere.js") } == !isMoving, "\(host)")
        }
        blocker.close()
    }

    @Test("$generichide, $specifichide and $elemhide turn off just those hides, on just those sites (engine-5)")
    func hideExceptions() async throws {
        let body = Self.page(#"<div class="ad" data-k="generic">g</div><div class="spec" data-k="specific">s</div>"#)
        let blocker = try await ContentBlockerPage(
            lists: [
                (
                    """
                    ##.ad
                    ghide.example,shide.example,ehide.example,listed.example,other.example##.spec
                    ||ghide.example/ads.js^
                    ||blocked.example^
                    """, .ads
                ),
                // Exceptions from another list still reach the hides in the ads slot.
                (
                    """
                    @@||ghide.example^$ghide
                    @@||shide.example^$specifichide
                    @@||ehide.example^$elemhide
                    @@||blocked.example^$ghide
                    @@*$ghide,domain=listed.example
                    """, .custom
                )
            ],
            pages: [
                "ghide.example": body + #"<script src="/ads.js"></script>"#,
                "shide.example": body, "ehide.example": body, "blocked.example": body,
                "listed.example": body, "other.example": body + Self.scriptWrittenFrame
            ]
        )
        let seen = try await blocker.reports(from: ["ghide.example", "shide.example", "ehide.example", "listed.example", "other.example"])
        #expect(seen["ghide.example"] == ["generic=block", "specific=none"])
        #expect(seen["shide.example"] == ["generic=none", "specific=block"])
        #expect(seen["ehide.example"] == ["generic=block", "specific=block"])
        #expect(seen["listed.example"] == ["generic=block", "specific=none"])
        // Generic hides also reach a frame the page's script writes.
        #expect(seen["other.example"] == ["blank=none", "generic=none", "specific=none"])
        // `$ghide` is no network exception, and lifts no block of the page.
        #expect(!blocker.proxy.requests().contains { $0.hasPrefix("GET ghide.example/ads.js") })
        #expect(try await !blocker.load("http://blocked.example/"))
        blocker.close()
    }

    @Test("A site's hides apply in frames that show the site, wherever they are embedded (engine-9)")
    func hidesFollowTheFrame() async throws {
        let blocker = try await ContentBlockerPage(
            lists: [(
                """
                widget.example##.spec
                news.example##.top-only
                """, .ads
            )],
            pages: [
                "news.example": Self.page(#"<div class="top-only" data-k="top"></div><iframe src="http://widget.example/embed"></iframe>"#),
                "widget.example": Self.page(#"<div class="spec" data-k="embedded"></div><div class="top-only" data-k="frame-top-only"></div>"#)
            ]
        )
        #expect(try await blocker.load("http://news.example/"))
        try await blocker.waitForRequest("GET widget.example/report?k=frame-top-only")
        let requests = blocker.proxy.requests()
        #expect(requests.contains("GET news.example/report?k=top&d=none"))
        #expect(requests.contains("GET widget.example/report?k=embedded&d=none"))
        // The top page's rules stay out of the embedded site, as in uBlock Origin.
        #expect(requests.contains("GET widget.example/report?k=frame-top-only&d=block"))
        blocker.close()
    }

    @Test("A selector WebKit cannot parse loses only itself, not the selectors chunked with it (engine-2)")
    func badSelectorStaysAlone() async throws {
        let blocker = try await ContentBlockerPage(
            lists: [(
                """
                ||never.example^
                ##.plain-ad
                ##div:has(> div:has(> .adsbygoogle))
                ##[style*="display: block"]:shadow([id])
                ##.ad-box:has(> img)
                ##p:nth-child(2n+1 of .ad-row)
                """, .ads
            )],
            pages: ["chunk.example": Self.page("""
                <div class="plain-ad" data-k="plain"></div>
                <div class="ad-box" data-k="has"><img></div>
                <div><p class="ad-row" data-k="nth"></p></div>
                """)]
        )
        #expect(try await blocker.load("http://chunk.example/"))
        try await blocker.waitForRequest("GET chunk.example/report?k=nth")
        let requests = blocker.proxy.requests()
        #expect(requests.contains("GET chunk.example/report?k=plain&d=none"))
        #expect(requests.contains("GET chunk.example/report?k=has&d=none"))
        #expect(requests.contains("GET chunk.example/report?k=nth&d=none"))
        blocker.close()
    }

    @Test("Exceptions for an entity (bigsearch.*) lift the hide or block on the entity's sites (engine-4)")
    func entityExceptions() async throws {
        let body = Self.page(#"<div class="ad" data-k="ad"></div><script src="http://cdn.example/lib.js"></script>"#)
        // An invented entity: real ones such as google.de are HSTS-preloaded, so WebKit never loads them over http.
        let blocker = try await ContentBlockerPage(
            lists: [(
                """
                ##.ad
                ||cdn.example/lib.js$script
                bigsearch.*#@#.ad
                @@||cdn.example/lib.js$script,domain=bigsearch.*
                shop.*##.ad-extra
                """, .ads
            )],
            pages: [
                "www.bigsearch.de": body,
                "www.bigsearch.co.uk": body,
                "news.example": body,
                "shop.co.jp": Self.page(#"<div class="ad-extra" data-k="entity-hide"></div>"#)
            ]
        )
        let seen = try await blocker.reports(from: ["www.bigsearch.de", "www.bigsearch.co.uk", "news.example", "shop.co.jp"])
        #expect(seen["www.bigsearch.de"] == ["ad=block"])
        #expect(seen["www.bigsearch.co.uk"] == ["ad=block"])
        #expect(seen["news.example"] == ["ad=none"])
        #expect(seen["shop.co.jp"] == ["entity-hide=none"])
        let scriptLoads = blocker.proxy.requests().filter { $0.hasPrefix("GET cdn.example/lib.js") }.count
        #expect(scriptLoads == 2)
        blocker.close()
    }

    @Test("$xhr blocks fetch and XMLHttpRequest but not beacons, and $~xhr the other way round (engine-8)")
    func xhrRules() async throws {
        let blocker = try await ContentBlockerPage(
            lists: [("||only.example^$xhr\n||not.example^$~xhr", .ads)],
            pages: ["site.example": Self.page("""
                <div data-k="done"></div><script>
                for (const host of ["only", "not", "free"]) {
                  const base = "http://" + host + ".example/";
                  fetch(base + "fetch", { mode: "no-cors" }).catch(() => {});
                  try { const x = new XMLHttpRequest(); x.open("GET", base + "xhr"); x.send(); } catch {}
                  navigator.sendBeacon(base + "beacon", "b");
                }
                </script>
                """)]
        )
        #expect(try await blocker.load("http://site.example/"))
        try await blocker.waitForRequest("GET site.example/report")
        for request in ["GET free.example/fetch", "GET free.example/xhr", "POST free.example/beacon"] {
            try await blocker.waitForRequest(request)
        }
        let seen = Set(blocker.proxy.requests().filter { $0.contains("only.example") || $0.contains("not.example") })
        #expect(seen == ["POST only.example/beacon", "GET not.example/fetch", "GET not.example/xhr"])
        blocker.close()
    }
}

// MARK: - Harness

@MainActor
final class ContentBlockerPage {
    let proxy: LocalProxy
    private let webView: WKWebView
    private let delegate = NavigationWaiter()
    private let store: WKContentRuleListStore
    private let storeURL: URL

    init(lists: [(text: String, slot: ContentBlockerSlot)], pages: [String: String]) async throws {
        let parsed = lists.enumerated().map { index, list in
            FilterParser().parse(list.text, listID: "test-\(index)", slot: list.slot)
        }
        let output = SafariRuleCompiler().compile(parsedLists: parsed)

        storeURL = FileManager.default.temporaryDirectory.appendingPathComponent("aspis-cb-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: storeURL, withIntermediateDirectories: true)
        store = try #require(WKContentRuleListStore(url: storeURL))

        proxy = try LocalProxy(pages: pages)
        let port = await proxy.start()
        let dataStore = WKWebsiteDataStore.nonPersistent()
        dataStore.proxyConfigurations = [
            ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!))
        ]
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        for slot in ContentBlockerSlot.allCases {
            let payload = try #require(output.payloads[slot])
            let json = try #require(String(data: payload.jsonData, encoding: .utf8))
            let list = try #require(try await store.compileContentRuleList(forIdentifier: slot.rawValue, encodedContentRuleList: json))
            configuration.userContentController.add(list)
        }
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        webView.navigationDelegate = delegate
    }

    func close() {
        webView.stopLoading()
        proxy.stop()
        try? FileManager.default.removeItem(at: storeURL)
    }

    /// Loads `url` in the top frame; false when the navigation failed, as it does when a rule blocks it.
    func load(_ url: String) async throws -> Bool {
        await withCheckedContinuation { continuation in
            delegate.finished = continuation
            delegate.current = webView.load(URLRequest(url: URL(string: url)!))
        }
    }

    /// Waits until the proxy has seen a request starting with `prefix`.
    func waitForRequest(_ prefix: String, timeout: Duration = .seconds(15)) async throws {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if proxy.requests().contains(where: { $0.hasPrefix(prefix) }) { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("No request starting with \(prefix); the proxy saw \(proxy.requests().suffix(8))")
        throw CancellationError()
    }

    /// Opens each host's page in turn and returns its reports as `key=display`, sorted.
    func reports(from hosts: [String]) async throws -> [String: [String]] {
        var result: [String: [String]] = [:]
        for host in hosts {
            let before = proxy.requests().count
            #expect(try await load("http://\(host)/"))
            try await waitForRequest("GET \(host)/report")
            try await Task.sleep(for: .milliseconds(300))
            result[host] = proxy.requests().dropFirst(before)
                .filter { $0.hasPrefix("GET \(host)/report?") }
                .map { line in
                    let query = line.split(separator: "?", maxSplits: 1)[1]
                    let fields = Dictionary(uniqueKeysWithValues: query.split(separator: "&").map {
                        let pair = $0.split(separator: "=", maxSplits: 1)
                        return (String(pair[0]), pair.count > 1 ? String(pair[1]) : "")
                    })
                    return "\(fields["k"] ?? "")=\(fields["d"] ?? "")"
                }
                .sorted()
        }
        return result
    }
}

@MainActor
final class NavigationWaiter: NSObject, WKNavigationDelegate {
    var finished: CheckedContinuation<Bool, Never>?
    var current: WKNavigation?

    private func finish(_ navigation: WKNavigation?, succeeded: Bool) {
        guard navigation === current else { return }
        finished?.resume(returning: succeeded)
        finished = nil
        current = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(navigation, succeeded: true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        finish(navigation, succeeded: false)
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        finish(navigation, succeeded: false)
    }
}
#endif
