// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
@testable import AspisCore
@testable import AspisEngine
import Foundation
import Testing

/// The programs of `Scriptlets/programs`, each as a page uses it whose own copy was blocked.
@Suite("Scriptlets: stand-ins for programs")
struct StandInProgramTests: ScriptletSuite {
    static let group: ScriptletGroup? = .standIns

    /// Loads the blocked program with a tag, as pages do.
    private static func page(_ name: String, program: RedirectRule.Program, before: String = "", script: String, expected: String) -> PageCase {
        PageCase(
            name, ["stand-in", "script", "*", program.rawValue],
            html: "<script>\(before)</script><script src='https://blocked.example/sdk.js'></script>", blocked: "blocked",
            script: script, expected: expected
        )
    }

    @Test("The page's side has every program that rules can ask for, and no other")
    func allPrograms() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: ScriptletBuild.repository.appending(path: "Scriptlets/programs").path)
        #expect(Set(files) == Set(RedirectRule.Program.allCases.map { "\($0.rawValue).js" }))
        let context = try context()
        #expect(!run(context, "stand-in", ["script", "*", "other"]))
    }

    @Test("In a page where the program is blocked", .timeLimit(.minutes(5)), arguments: [
        page(
            "Google's video ads: the ad is over at once, and the video goes on", program: .googleIMA,
            script: """
            const { ima } = google, seen = [];
            const display = new ima.AdDisplayContainer(document.body, document.createElement("video"));
            display.initialize();
            const loader = new ima.AdsLoader(display);
            loader.getSettings().setVpaidMode(ima.ImaSdkSettings.VpaidMode.ENABLED);
            const request = new ima.AdsRequest();
            request.adTagUrl = "https://ads.example/vast";
            await new Promise((done) => {
              loader.addEventListener(ima.AdErrorEvent.Type.AD_ERROR, () => done(seen.push("error")), false);
              loader.addEventListener(ima.AdsManagerLoadedEvent.Type.ADS_MANAGER_LOADED, (event) => {
                const manager = event.getAdsManager(document.createElement("video"), new ima.AdsRenderingSettings());
                const { CONTENT_PAUSE_REQUESTED, STARTED, CONTENT_RESUME_REQUESTED, ALL_ADS_COMPLETED } = ima.AdEvent.Type;
                manager.addEventListener([CONTENT_PAUSE_REQUESTED, STARTED, CONTENT_RESUME_REQUESTED, ALL_ADS_COMPLETED], (event) => {
                  seen.push(event.type, event.getAd().getAdPodInfo().getTotalAds());
                  if (event.type === ALL_ADS_COMPLETED) done();
                });
                manager.init(640, 360, ima.ViewMode.NORMAL);
                manager.start();
              }, false);
              loader.requestAds(request);
            });
            return [loader.getSettings().getVpaidMode(), ...seen].join();
            """,
            expected: "1,contentPauseRequested,1,start,1,contentResumeRequested,1,allAdsCompleted,1"
        ),
        PageCase(
            "A list can also ask for a program by its name, before the page asks for any file", ["google-ima"],
            html: "<script>window.early = typeof window.google?.ima?.AdsLoader;</script>", script: "return early;", expected: "function"
        ),
        PageCase(
            "The same for a fingerprint", ["fingerprint2"],
            html: "<script>window.early = typeof window.Fingerprint2;</script>", script: "return early;", expected: "function"
        ),
        PageCase(
            "The program is there for the script right after its tag, and runs once",
            ["stand-in", "script", "/sdk\\.js/", "google-ima"],
            html: """
            <script>window.before = typeof google;</script><script src="https://blocked.example/other.js"></script><script>window.other = typeof google;</script>
            <script src="https://blocked.example/sdk.js" onload="window.loaded = google.ima === early"></script>
            <script>window.early = window.google?.ima;</script>
            """,
            blocked: "blocked",
            script: "return [before, other, typeof early?.AdsLoader, loaded].join();", expected: "undefined,undefined,function,true"
        ),
        page(
            "Google's video ads: a player that ends the ad hears nothing more", program: .googleIMA,
            script: """
            const seen = [], loader = new google.ima.AdsLoader();
            loader.addEventListener("adsManagerLoaded", (event) => {
              const manager = event.getAdsManager();
              manager.addEventListener(["loaded", "contentPauseRequested", "start"], (event) => { seen.push(event.type); manager.destroy(); });
              manager.start();
            });
            loader.requestAds({});
            await new Promise((done) => setTimeout(done, 200));
            return seen.join();
            """,
            expected: "loaded"
        ),
        page(
            "Google Publisher Tag: runs what waited, and says that every place stays empty", program: .googlePublisherTag,
            before: """
            window.googletag = { cmd: [] };
            googletag.cmd.push(() => {
              googletag.defineSlot("/1/top", [300, 250], "top").setTargeting("k", "v").addService(googletag.pubads());
              googletag.pubads().addEventListener("slotRenderEnded", (event) => { window.ended = [event.slot.getSlotElementId(), event.isEmpty]; });
              googletag.enableServices();
            });
            """,
            script: """
            googletag.cmd.push(() => googletag.display("top"));
            await new Promise((done) => setTimeout(done, 100));
            const [slot] = googletag.pubads().getSlots();
            return [...ended, slot.getTargeting("k"), googletag.destroySlots([slot]), googletag.pubads().getSlots().length].join();
            """,
            expected: "top,true,v,true,0"
        ),
        page(
            "Google AdSense: every place is marked as looked at", program: .googleAdSense,
            script: """
            document.body.innerHTML = "<ins class=adsbygoogle></ins><ins class=adsbygoogle></ins>";
            adsbygoogle.push({});
            return [...document.querySelectorAll("ins")].map((place) => place.dataset.adStatus ?? "none").join() + adsbygoogle.loaded;
            """,
            expected: "unfilled,nonetrue"
        ),
        page(
            "Google Analytics: what waits for a measurement goes on", program: .googleAnalytics,
            before: """
            window.seen = []; window.dataLayer = [{ eventCallback: () => seen.push("layer") }];
            window.ga = function () { (ga.q = ga.q || []).push(arguments); };
            ga("create", "UA-1", "auto"); ga("send", "event", { hitCallback: () => seen.push("queue") });
            """,
            script: """
            function gtag() { dataLayer.push(arguments); }
            gtag("event", "click", { event_callback: () => seen.push("gtag") });
            ga((tracker) => seen.push(tracker.get("name")));
            await new Promise((done) => setTimeout(done, 100));
            return seen.sort().join();
            """,
            expected: "gtag,layer,queue,t0"
        ),
        page(
            "Amazon's bidding: there are no bids", program: .amazonApstag,
            before: "window.apstag = { _Q: [['f', [{}, (bids) => { window.waited = bids.length; }]]] };",
            script: """
            const bids = await new Promise((done) => apstag.fetchBids({ slots: [] }, done));
            return [bids.length, window.waited].join();
            """,
            expected: "0,0"
        ),
        page(
            "FingerprintJS 2: another answer each time", program: .fingerprint2,
            script: """
            const get = () => new Promise((done) => new Fingerprint2().get((result) => done(result)));
            const [one, two] = [await get(), await get()];
            return [one.length, one !== two].join();
            """,
            expected: "32,true"
        ),
        page(
            "FuckAdBlock: nothing is blocked", program: .adBlockDetector,
            script: """
            const seen = [];
            fuckAdBlock.onDetected(() => seen.push("detected")).onNotDetected(() => seen.push("not detected"));
            new BlockAdBlock().on(true, () => seen.push("detected")).on(false, () => seen.push("not detected"));
            await new Promise((done) => setTimeout(done, 100));
            return seen.join();
            """,
            expected: "not detected,not detected"
        ),
        page("A script named like one for ads", program: .adsAllowed, script: "return String(canRunAds);", expected: "true")
    ])
    func inPage(_ test: PageCase) async throws {
        #expect(try await result(of: test) == test.expected)
    }
}
#endif
