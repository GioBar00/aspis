// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisEngine
import Testing

/// The engine writes the rules, and Aspis: Extra picks those for a page. Here both work together.
@Suite("Aspis: Extra finds the engine's rules for a website")
struct RuleLookupTests {
    @Test("Compiler indexes audited scriptlets, honors global/parent/subdomain #@#+js() exceptions, and skips unknown scriptlets")
    func scriptletCompilationAndExceptions() {
        let raw = """
        youtube.com##+js(set, ytInitialPlayerResponse.adPlacements, undefined)
        youtube.com##+js(json-prune, adPlacements playerAds)
        example.com##+js(aopr, adBlockDetected)
        example.com##+js(arbitrary-unknown-scriptlet, foo)
        disabled.example.com##+js(aopr, foo)
        disabled.example.com#@#+js()
        specific.example.com##+js(set, x, false)
        specific.example.com#@#+js(set, x, false)
        sub.parentoff.example##+js(set, y, 1)
        parentoff.example#@#+js()
        globaloff.example##+js(noeval-if, evil)
        #@#+js(noeval-if, evil)
        docallow.example##+js(aopr, trap)
        @@||docallow.example^$document
        """
        let parsed = FilterParser().parse(raw, listID: "ubo", slot: .ads)
        let bundle = WebExtensionCompiler().compile(
            parsedLists: [parsed],
            enableBaselineTrackingCleanup: false
        )

        #expect(bundle.unsupportedScriptletCount == 1)
        let yt = bundle.rules(forHostname: "m.youtube.com")
        #expect(yt.scriptlets.count == 2)
        #expect(yt.scriptlets.contains { $0.name == "set-constant" && $0.args == ["ytInitialPlayerResponse.adPlacements", "undefined"] })
        #expect(yt.scriptlets.contains { $0.name == "json-prune" })

        #expect(bundle.rules(forHostname: "disabled.example.com").scriptlets.isEmpty)

        // Parent exception `parentoff.example#@#+js()` suppresses `sub.parentoff.example##+js(...)`
        #expect(bundle.rules(forHostname: "sub.parentoff.example").scriptlets.isEmpty)

        // Global exception `#@#+js(noeval-if, evil)` suppresses matching scriptlet everywhere
        #expect(bundle.rules(forHostname: "globaloff.example").scriptlets.isEmpty)

        // Page-wide `@@||docallow.example^$document` disables scriptlets on `docallow.example`
        #expect(bundle.rules(forHostname: "sub.docallow.example").scriptlets.isEmpty)

        // Specific exception on `specific.example.com` suppresses `set-constant` while still inheriting `aopr` from `example.com`
        let specificRules = bundle.rules(forHostname: "specific.example.com").scriptlets
        #expect(!specificRules.contains { $0.name == "set-constant" })
        #expect(specificRules.contains { $0.name == "abort-on-property-read" })
    }

    @Test("Procedural chain parser handles :matches-path, trailing combinators, and rejects blank-page / malformed chains")
    func proceduralChainCompilationAndSafety() throws {
        let raw = """
        news.example.com##article.card:has-text(Sponsored):upward(2):remove()
        news.example.com##div.banner:matches-attr(data-promo="1"):style(opacity: 0 !important)
        news.example.com##:matches-path(/article) .paywall
        news.example.com##:matches-path(/blank-only)
        news.example.com##article:has-text(Sponsored) > .ad-badge
        news.example.com##div:not(:has-text(Keep))
        news.example.com##div.a, div.b:has-text(Ad)
        google.*##div:has-text(Sponsored)
        exempt.example.com##article.card:has-text(Sponsored):upward(2):remove()
        exempt.example.com#@#article.card:has-text(Sponsored):upward(2):remove()
        sub.parentexempt.example##div.ad:has-text(Promo)
        parentexempt.example#@#div.ad:has-text(Promo)
        """
        let parsed = FilterParser().parse(raw, listID: "proc", slot: .annoyances)
        let bundle = WebExtensionCompiler().compile(
            parsedLists: [parsed],
            enableBaselineTrackingCleanup: false
        )

        // Entity domain rule MUST NOT become a global procedural rule
        #expect(bundle.globalProcedural.isEmpty)

        let news = bundle.rules(forHostname: "sub.news.example.com")
        // All but the bare `:matches-path(/blank-only)`, which would hide the whole page
        #expect(news.procedural.map(\.baseSelector) == ["article.card", "div.banner", ".paywall", "article", "div", "div.a, div.b"])

        let sponsoredRule = try #require(news.procedural.first { $0.baseSelector == "article.card" })
        #expect(sponsoredRule.steps.map { [$0.op, $0.arg] } == [
            ["has-text", "Sponsored"],
            ["upward", "2"],
            ["remove", ""]
        ])

        // `:matches-path(/article) .paywall` keeps `.paywall` as baseSelector (NEVER empty `""`!)
        let paywallRule = try #require(news.procedural.first { $0.baseSelector == ".paywall" })
        #expect(paywallRule.steps.map { [$0.op, $0.arg] } == [["matches-path", "/article"]])

        // `article:has-text(Sponsored) > .ad-badge` preserves trailing combinator via `select` step
        let badgeRule = try #require(news.procedural.first { $0.baseSelector == "article" })
        #expect(badgeRule.steps.map { [$0.op, $0.arg] } == [
            ["has-text", "Sponsored"],
            ["select", "> .ad-badge"]
        ])

        // No rule ever emits empty `baseSelector` unless root `:xpath(...)`
        #expect(news.procedural.allSatisfy { !$0.baseSelector.isEmpty })

        // Exact and parent-domain exceptions both suppress procedural rules
        #expect(bundle.rules(forHostname: "exempt.example.com").procedural.isEmpty)
        #expect(bundle.rules(forHostname: "sub.parentexempt.example").procedural.isEmpty)
    }

    @Test("Rules for websites with a changing name, and for the frames inside pages of a website")
    func patternsAndFrames() {
        let raw = #"""
        /^manga\d{1,3}\.(com|net)$/,other.com##+js(set-constant, a, 1)
        /manga/##.ad:has-text(Ad)
        /(broken/##.broken:has-text(Ad)
        video.com>>,video.*>>##+js(set-constant, b, 1)
        ~/manga/##+js(set-constant, c, 1)
        """#
        let bundle = WebExtensionCompiler().compile(
            parsedLists: [FilterParser().parse(raw, listID: "x", slot: .ads)], enableBaselineTrackingCleanup: false
        )
        func run(_ host: String, in page: String? = nil) -> [String] {
            let found = bundle.rules(forHostname: host, inPageOf: page)
            return found.scriptlets.map { $0.args[0] } + found.procedural.map(\.baseSelector)
        }
        #expect(run("manga12.net") == ["a", ".ad"])
        #expect(run("www.manga12.net") == [".ad"])
        #expect(run("m.other.com") == ["a"])
        #expect(run("player.io", in: "www.video.com") == ["b"])
        #expect(run("player.io", in: "video.de") == ["b"])
        #expect(run("www.video.com").isEmpty)
        #expect(bundle.globalProcedural.isEmpty)
    }

    @Test("Entity rules are kept under `name.*`, and exceptions reach across domains and entities")
    func entityRules() {
        let raw = """
        google.*##+js(set-constant, a, 1)
        google.de#@#+js(set-constant, a, 1)
        maps.google.*#@#+js(set-constant, a, 1)
        www.shop.com,shop.*##+js(set-constant, b, 1)
        shop.*#@#+js(set-constant, b, 1)
        example.com##+js(set-constant, c, 1)
        m.example.*#@#+js()
        google.*,~google.fr##.r:has-text(Ad)
        ##.g:has-text(Ad)
        google.*#@#.g:has-text(Ad)
        site.com,~bad.*,/regex/##+js(set-constant, d, 1)
        """
        let bundle = WebExtensionCompiler().compile(
            parsedLists: [FilterParser().parse(raw, listID: "entity", slot: .ads)], enableBaselineTrackingCleanup: false
        )
        func run(_ host: String) -> [String] {
            let found = bundle.rules(forHostname: host)
            return found.scriptlets.map { $0.args[0] } + found.procedural.map(\.baseSelector)
        }
        #expect(run("www.google.com") == ["a", ".r"])
        #expect(run("google.co.uk") == ["a", ".r"])
        #expect(run("google.de") == [".r"])
        #expect(run("maps.google.it") == [".r"])
        #expect(run("google.fr") == ["a"])
        #expect(run("notgoogle.com") == [".g"])
        #expect(run("google.example.net") == [".g"])
        #expect(run("www.shop.com") == [".g"])
        #expect(run("example.com") == ["c", ".g"])
        #expect(run("m.example.com") == [".g"])
        #expect(run("site.com") == ["d", ".g"])

        // Document-start shards know only domains.
        let excludesEntity = WebExtensionCompiler().compile(parsedLists: [FilterParser().parse(
            "one.com,~m.one.*,two.*##+js(set-constant, a, 1)\nthree.com##+js(set-constant, a, 1)", listID: "s", slot: .ads
        )])
        let snapshot = ScriptletSnapshot.build(from: [excludesEntity], lists: [], generatedAt: "test")
        #expect(Array(snapshot.keys.keys) == ["three.com"])
    }
}
