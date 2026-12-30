// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
import AspisWebKitTesting
import AspisCore
import Foundation
import Testing
import WebKit

@Suite("Add-on: Quiet YouTube")
@MainActor
struct QuietYouTubeTests {
    /// Built like YouTube's pages at the end of 2026: the site for computers, then the one for phones. `p` names the part, "stays" is for all others.
    private static let page = """
    <ytd-guide-entry-renderer p=stays><a title=Home>x</a></ytd-guide-entry-renderer>
    <ytd-guide-entry-renderer p=shorts><a title=ショート>x</a></ytd-guide-entry-renderer>
    <ytd-mini-guide-entry-renderer p=shorts><a href=/shorts/>x</a></ytd-mini-guide-entry-renderer>
    <ytd-browse page-subtype=home><ytd-rich-grid-renderer p=home>x</ytd-rich-grid-renderer></ytd-browse>
    <ytd-browse page-subtype=subscriptions><ytd-rich-grid-renderer p=stays>
      <ytd-rich-item-renderer p=stays><a href=/watch?v=1>x</a></ytd-rich-item-renderer>
      <ytd-rich-item-renderer p=shorts><a href=/shorts/1>x</a></ytd-rich-item-renderer>
      <ytd-rich-section-renderer p=shorts><ytm-shorts-lockup-view-model>x</ytm-shorts-lockup-view-model></ytd-rich-section-renderer>
    </ytd-rich-grid-renderer></ytd-browse>
    <yt-tab-shape p=stays tab-title=Videos>x</yt-tab-shape><yt-tab-shape p=shorts tab-title=Shorts>x</yt-tab-shape>
    <ytd-watch-flexy><div id=secondary p=stays>x<div id=related p=suggestions>x</div></div><ytd-comments p=comments>x</ytd-comments></ytd-watch-flexy>
    <grid-shelf-view-model p=shorts><ytm-shorts-lockup-view-model>x</ytm-shorts-lockup-view-model></grid-shelf-view-model>
    <grid-shelf-view-model p=stays><a href=/watch?v=1>x</a></grid-shelf-view-model>
    <ytm-pivot-bar-item-renderer p=stays><i class=pivot-w2w>x</i></ytm-pivot-bar-item-renderer>
    <ytm-pivot-bar-item-renderer p=shorts><i class=pivot-shorts>x</i></ytm-pivot-bar-item-renderer>
    <div tab-identifier=FEwhat_to_watch><ytm-rich-grid-renderer p=home>x</ytm-rich-grid-renderer></div>
    <ytm-watch><p p=stays>x</p><div class=related-items-container p=suggestions>x</div>
      <yt-video-metadata-carousel-view-model p=comments><yt-comment-teaser-carousel-item-view-model>x</yt-comment-teaser-carousel-item-view-model></yt-video-metadata-carousel-view-model>
      <yt-video-metadata-carousel-view-model p=stays>x</yt-video-metadata-carousel-view-model></ytm-watch>
    """

    /// The parts of the page that are gone, and those that can still be seen, once each.
    private func parts(settings: String) async throws -> [Set<String>] {
        let webView = WKWebView()
        try await webView.show("<body>\(Self.page)</body>", at: "http://quiet.example/")
        let found = try await webView.callAsyncJavaScript("""
        globalThis.browser = { storage: { local: { get: async () => ({ aspisSettings: \(settings) }) } } };
        await (0, eval)(script);
        const names = (isGone) => [...document.querySelectorAll("[p]")].filter((e) => (e.getClientRects().length === 0) === isGone).map((e) => e.getAttribute("p"));
        return [names(true), names(false)];
        """, arguments: ["script": try WorkerFiles.source("addon-quiet.js")], contentWorld: .page) as? [[String]]
        return try #require(found).map(Set.init)
    }

    @Test("Hides a chosen part everywhere on both sites, and nothing else", arguments: YouTubePart.allCases)
    func hidden(part: YouTubePart) async throws {
        let all = Set(YouTubePart.allCases.map(\.rawValue) + ["stays"])
        #expect(try await parts(settings: "{ quietsYouTube: true, hiddenOnYouTube: ['\(part.rawValue)'] }") == [[part.rawValue], all.subtracting([part.rawValue])])
    }

    @Test("Hides nothing while it is off or nothing is chosen, and passes over a part it does not know", arguments: [
        "{ quietsYouTube: false, hiddenOnYouTube: ['shorts'] }", "{ quietsYouTube: true, hiddenOnYouTube: [] }", "{ quietsYouTube: true }",
        "{ quietsYouTube: true, hiddenOnYouTube: ['stories'] }", "undefined",
    ])
    func nothing(settings: String) async throws {
        #expect(try await parts(settings: settings).first?.isEmpty == true)
    }
}
#endif
