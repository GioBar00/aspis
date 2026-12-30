// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisEngine
import Foundation
import Testing

@Suite("AspisEngine — Layer 2 Web Extension Compiler (Scriptlets, Procedural, DNR)")
struct WebExtensionCompilerTests {

    @Test("AuditedScriptlet resolves official uBO short aliases and rejects unknown names")
    func scriptletAliasResolution() {
        #expect(AuditedScriptlet.resolve("aopr")?.name == "abort-on-property-read")
        #expect(AuditedScriptlet.resolve("aopr.js")?.name == "abort-on-property-read")
        #expect(AuditedScriptlet.resolve("acs")?.name == "abort-current-script")
        #expect(AuditedScriptlet.resolve("set")?.name == "set-constant")
        #expect(AuditedScriptlet.resolve("aeld")?.name == "addEventListener-defuser")
        #expect(AuditedScriptlet.resolve("nostif")?.name == "no-setTimeout-if")
        #expect(AuditedScriptlet.resolve("trusted-rpfr")?.name == "trusted-replace-fetch-response")
        #expect(AuditedScriptlet.resolve("rmnt")?.name == "remove-node-text")
        #expect(AuditedScriptlet.resolve("unknown-evil-eval") == nil)
    }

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
        #expect(sponsoredRule.steps == [
            CompiledProceduralStep(op: "has-text", arg: "Sponsored"),
            CompiledProceduralStep(op: "upward", arg: "2"),
            CompiledProceduralStep(op: "remove", arg: "")
        ])

        // `:matches-path(/article) .paywall` keeps `.paywall` as baseSelector (NEVER empty `""`!)
        let paywallRule = try #require(news.procedural.first { $0.baseSelector == ".paywall" })
        #expect(paywallRule.steps == [CompiledProceduralStep(op: "matches-path", arg: "/article")])

        // `article:has-text(Sponsored) > .ad-badge` preserves trailing combinator via `select` step
        let badgeRule = try #require(news.procedural.first { $0.baseSelector == "article" })
        #expect(badgeRule.steps == [
            CompiledProceduralStep(op: "has-text", arg: "Sponsored"),
            CompiledProceduralStep(op: "select", arg: "> .ad-badge")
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

        #expect(EntityDomain.keys(ofHost: "www.google.co.uk") == ["www.google.co.*", "google.co.*", "co.*", "www.google.*", "google.*"])
        #expect(EntityDomain.keys(ofHost: "a.example.com") == ["a.example.*", "example.*"])

        // Document-start shards know only domains.
        let excludesEntity = WebExtensionCompiler().compile(parsedLists: [FilterParser().parse(
            "one.com,~m.one.*,two.*##+js(set-constant, a, 1)\nthree.com##+js(set-constant, a, 1)", listID: "s", slot: .ads
        )])
        let snapshot = ScriptletSnapshot.build(from: [excludesEntity], lists: [], generatedAt: "test")
        #expect(Array(snapshot.keys.keys) == ["three.com"])
    }

    @Test("A list that is off by default adds only hosts to the snapshot that have nothing to do with those there")
    func optionalListsInSnapshot() {
        func bundles(_ rules: String) -> [WebExtensionRuleBundle] {
            [WebExtensionCompiler().compile(parsedLists: [FilterParser().parse(rules, listID: "s", slot: .ads)])]
        }
        let snapshot = ScriptletSnapshot.build(
            from: bundles("both.com,www.child.com,parent.com##+js(set-constant, a, 1)"),
            optional: [
                bundles("both.com,child.com,www.parent.com,own.com##+js(set-constant, b, 1)"),
                bundles("own.com,www.own.com,other.com##+js(set-constant, c, 1)"),
            ],
            lists: [], generatedAt: "test"
        )
        let rules = snapshot.keys.mapValues { $0.invocations.map { snapshot.invocations[$0].args[0] } }
        #expect(rules == ["both.com": ["a"], "www.child.com": ["a"], "parent.com": ["a"], "own.com": ["b"], "other.com": ["c"]])
    }

    @Test("$removeparam only for the hosts in $to=, or for all others")
    func removeParamHosts() {
        func conditions(_ rule: String) -> [DNRRule.Condition] {
            let list = FilterParser().parse(rule, listID: "x", slot: .privacy)
            return WebExtensionCompiler().compile(parsedLists: [list], enableBaselineTrackingCleanup: false).dnrRemoveParamRules.map(\.condition)
        }
        #expect(conditions("$removeparam=ref,to=a.example|shop.*").map(\.urlFilter) == ["||a.example^*^ref=", "||shop.*^*^ref=", "||shop.*^ref="])
        let others = conditions("$removeparam=ref,to=~a.example")
        #expect(others.map(\.urlFilter) == ["^ref="] && others.map(\.excludedRequestDomains) == [["a.example"]])
        #expect(others.allSatisfy { $0.excludedInitiatorDomains == nil && $0.resourceTypes == ["main_frame"] })
        #expect(conditions("/x/$removeparam=ref,to=a.example").isEmpty)
        #expect(conditions("$removeparam=ref,to=a.example,header=x").isEmpty)
    }

    @Test("The rules for links never name so many websites that Safari's compiler runs out of memory")
    func removeParamWebsites() {
        let others = (1...100).map { "~w\($0).example" }.joined(separator: "|")
        let rules = (1...1_000).map { "||shop\($0).example^$removeparam=ref,domain=\(others)" } + ["||zoo.example^$removeparam=ref"]
        let list = FilterParser().parse(rules.joined(separator: "\n"), listID: "x", slot: .privacy)
        let compiled = WebExtensionCompiler().compile(parsedLists: [list]).dnrRemoveParamRules
        let websites = compiled.reduce(0) { $0 + ($1.condition.excludedInitiatorDomains?.count ?? 0) }
        #expect(websites == WebExtensionCompiler.maxDNRWebsites)
        #expect(compiled.contains { $0.condition.urlFilter?.hasPrefix("||zoo.example^") == true }, "A rule that names none always has room")
    }

    @Test("DNR $removeparam honors $badfilter, @@ exceptions, excludeDomains, loadType, resourceTypes, and deterministic ordering")
    func removeParamDNRCompilation() throws {
        let raw = """
        ||tracker.example.com^$removeparam=ref_id
        ||tracker.example.com^$removeparam=click_token
        ||cancelled.example.com^$removeparam=dead_id
        ||cancelled.example.com^$removeparam=dead_id,badfilter
        ||exempted.example.com^$removeparam=keep_me
        @@||exempted.example.com^$removeparam=keep_me
        ||xhr-api.example.com^$removeparam=trace_id,xhr,3p,domain=~internal.example.com
        ||regex-only.example.com^$removeparam=/^utm_/
        ||order.example.com^$removeparam=p1,domain=a.example|bc.example
        ||order.example.com^$removeparam=p2,domain=ab.example|c.example
        """
        let parsed = FilterParser().parse(raw, listID: "privacy", slot: .privacy)
        let bundle = WebExtensionCompiler().compile(
            parsedLists: [parsed],
            allowlistedDomains: ["trusted.example.ch"],
            enableBaselineTrackingCleanup: true
        )

        // Built-in rules + 2 tracker + xhr-api + 2 domain-ordered rules (cancelled & exempted & regex dropped)
        #expect(bundle.dnrRuleCount == WebExtensionCompiler.baselineTrackingParams.count + 5)

        let baseline = try #require(bundle.dnrRemoveParamRules.first { $0.condition.urlFilter == "^utm_source=" })
        #expect(baseline.action.redirect?.transform.queryTransform.removeParams == ["utm_source"])
        // The website to leave alone is in rules of its own, before all others, and in none of them.
        let sparing = bundle.dnrRemoveParamRules.prefix(2)
        #expect(sparing.map(\.condition.requestDomains) == [["trusted.example.ch"], nil])
        #expect(sparing.map(\.condition.initiatorDomains) == [nil, ["trusted.example.ch"]])
        #expect(sparing.allSatisfy { $0.action.type == "allow" && $0.priority > baseline.priority })
        #expect(baseline.condition.excludedRequestDomains == nil && baseline.condition.excludedInitiatorDomains == nil)

        for param in ["click_token", "ref_id"] {
            let rule = try #require(bundle.dnrRemoveParamRules.first { $0.condition.urlFilter == "||tracker.example.com^*^\(param)=" })
            #expect(rule.action.redirect?.transform.queryTransform.removeParams == [param])
        }

        // `$badfilter` and `@@...$removeparam` cancelled their targets
        #expect(!bundle.dnrRemoveParamRules.contains { $0.condition.urlFilter?.hasPrefix("||cancelled.example.com^") == true })
        #expect(!bundle.dnrRemoveParamRules.contains { $0.condition.urlFilter?.hasPrefix("||exempted.example.com^") == true })

        // `$xhr,3p,domain=~internal.example.com` maps all condition fields accurately
        let xhrRule = try #require(bundle.dnrRemoveParamRules.first { $0.condition.urlFilter == "||xhr-api.example.com^*^trace_id=" })
        #expect(xhrRule.condition.resourceTypes == ["xmlhttprequest"])
        #expect(xhrRule.condition.domainType == "thirdParty")
        #expect(xhrRule.condition.excludedInitiatorDomains == ["internal.example.com"])

        // Deterministic hash across repeated compilations (verifies lexicographicallyPrecedes ordering)
        let bundle2 = WebExtensionCompiler().compile(
            parsedLists: [parsed],
            allowlistedDomains: ["trusted.example.ch"],
            enableBaselineTrackingCleanup: true
        )
        #expect(bundle.sha256 == bundle2.sha256)
    }

    @Test("A $removeparam rule without an address applies to every page, but not to frames or in Safari's blockers")
    func removeParamWithoutAddress() throws {
        let raw = """
        $removeparam=srsltid
        $doc,removeparam=s_cid
        $removeparam=gclid
        $removeparam=ref,domain=shop.example
        $removeparam=kept
        @@$removeparam=kept
        $removeparam=cancelled
        $removeparam=cancelled,badfilter
        $script
        """
        let parsed = FilterParser().parse(raw, listID: "privacy", slot: .privacy)
        #expect(parsed.skippedRules.map(\.raw) == ["$script"])
        let rules = WebExtensionCompiler().compile(parsedLists: [parsed]).dnrRemoveParamRules
        let own = rules.filter { $0.id >= WebExtensionCompiler.firstListDNRRuleID }
        // The built-in rules already have `gclid`.
        #expect(own.compactMap(\.condition.urlFilter) == ["^ref=", "^s_cid=", "^srsltid="])
        #expect(own.map(\.condition.resourceTypes) == [["main_frame", "sub_frame"], ["main_frame"], ["main_frame"]])
        #expect(rules.filter { $0.condition.urlFilter == "^gclid=" }.map(\.condition.resourceTypes) == [["main_frame"]])

        let blockers = SafariRuleCompiler().compile(parsedLists: [parsed])
        #expect(blockers.payloads.values.allSatisfy { $0.ruleCount <= 1 && !String(decoding: $0.jsonData, as: UTF8.self).contains("removeparam") })
    }

    @Test("Security boundary: untrusted remote lists CANNOT invoke trusted-* scriptlets, while trusted lists can")
    func trustedScriptletsRestrictedToTrustedLists() {
        let untrustedRaw = """
        bank.example.com##+js(trusted-replace-fetch-response, /balance/, "0", /api/)
        bank.example.com##+js(trusted-replace-xhr-response, /balance/, "0", /api/)
        bank.example.com##+js(trusted-set-cookie, session, hijacked)
        bank.example.com##+js(set-constant, harmlessFlag, false)
        """
        let trustedRaw = """
        video.example.com##+js(trusted-replace-fetch-response, /adBreak/, "", /player/)
        """

        let untrustedParsed = FilterParser().parse(untrustedRaw, listID: "custom-untrusted-remote", slot: .ads)
        let trustedParsed = FilterParser().parse(trustedRaw, listID: "ublock-filters", slot: .ads)

        let bundle = WebExtensionCompiler().compile(
            parsedLists: [untrustedParsed, trustedParsed],
            enableBaselineTrackingCleanup: false
        )

        // All 3 trusted-* invocations from the untrusted list MUST be rejected; only non-trusted `set-constant` remains
        let bankScriptlets = bundle.rules(forHostname: "bank.example.com").scriptlets
        #expect(bankScriptlets.count == 1)
        #expect(bankScriptlets[0].name == "set-constant")
        #expect(bundle.unsupportedScriptletCount == 3)

        // Trusted list (`ublock-filters`) IS permitted to emit `trusted-replace-fetch-response`
        let videoScriptlets = bundle.rules(forHostname: "video.example.com").scriptlets
        #expect(videoScriptlets.count == 1)
        #expect(videoScriptlets[0].name == "trusted-replace-fetch-response")
    }
}
