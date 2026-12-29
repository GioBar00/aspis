// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import AspisModel
import Foundation
import Testing

/// The Layer 1 compiler fixes of the second review (engine-2, -3, -4, -5, -9), at the level of the rules
/// it emits. `ContentBlockerPageTests` checks the same behaviour on pages in WebKit.
@Suite("AspisEngine — filter compiler: pages, frames, entities and hide exceptions")
struct FilterCompilerTests {

    private func rules(_ text: String, slot: ContentBlockerSlot = .ads, extra: [(String, ContentBlockerSlot)] = []) throws
        -> (rules: [SafariContentBlockerRule], output: CompilationOutput)
    {
        let parser = FilterParser()
        let lists = [parser.parse(text, listID: "main", slot: slot)]
            + extra.enumerated().map { parser.parse($1.0, listID: "extra-\($0)", slot: $1.1) }
        let output = SafariRuleCompiler().compile(parsedLists: lists)
        let decoded = try JSONDecoder().decode([SafariContentBlockerRule].self, from: try #require(output.payloads[slot]).jsonData)
        return (decoded, output)
    }

    @Test("A list of selectors is only split at commas between them", arguments: [
        (".a, .b", [".a", ".b"]),
        (":is(.a, .b), .c", [":is(.a, .b)", ".c"]),
        ("[title=\"a, b\"], .c", ["[title=\"a, b\"]", ".c"]),
        ("[title='it, \\' too'], .c", ["[title='it, \\' too']", ".c"]),
        (".a\\,b, .c", [".a\\,b", ".c"]),
        (".a, , .b,", [".a", ".b"]),
        ("", [])
    ])
    func selectorListIsSplit(list: String, parts: [String]) {
        #expect(CSSSelectorValidator.splitList(list) == parts)
    }

    @Test("A consent page the lists hide while a scriptlet answers it stays visible, because Aspis: Extra may be off")
    func consentPagesStayVisible() throws {
        let compiled = try rules("""
        consent.search.*##+js(trusted-click-element, form button)
        consent.search.*##[data-p]:has(button)
        consent.video.example##+js(trusted-click-element, form button)
        consent.video.example##body.modern
        shop.example##+js(trusted-click-element, .reject)
        shop.example##.cookie-banner
        """)
        #expect(compiled.rules.map(\.action.selector) == [".cookie-banner"])
    }

    @Test("A list may not hide a part only by its place in the page, but someone's own rule may", arguments: [
        ("body > div:nth-of-type(2)", false), ("html>body>div:first-child", false), ("body > center:last-of-type", false),
        ("body > div.ad:nth-of-type(2)", true), ("body > div:nth-of-type(2) > .ad", true), (".wrapper > div:nth-of-type(7)", true)
    ])
    func positionInBody(selector: String, isKept: Bool) {
        func isHiding(_ id: String) -> Bool { !FilterParser().parse("a.example##\(selector)", listID: id, slot: .ads).cosmeticRules.isEmpty }
        #expect(isHiding("some-list") == isKept)
        #expect(isHiding(ParsedFilterList.ownRulesID))
    }

    // MARK: $to=, $denyallow=

    @Test("$denyallow and $to=~host give a block and its own exceptions, before every other block")
    func requestHostExclusions() throws {
        let compiled = try rules("""
        ||plain.example^
        ##.ad
        *$script,3p,denyallow=cdn.example|fonts.example,domain=site.example
        ||brand-login.example^$doc,to=~real.brand-login.example|~edu
        """)
        let host = { (name: String) in "^[^:]+://+([^:/?#]+\\.)?" + name.replacingOccurrences(of: ".", with: "\\.") + "[:/?#]" }
        #expect(compiled.rules.map(\.trigger.urlFilter) == [
            // Rules for pages come before the generic hides, which their exceptions would lift.
            host("brand-login.example"), host("real.brand-login.example"), host("edu"),
            ".*",
            ".*", host("cdn.example"), host("fonts.example"),
            host("plain.example")
        ])
        #expect(compiled.rules.map(\.action.type) == [
            .block, .ignorePreviousRules, .ignorePreviousRules, .cssDisplayNone,
            .block, .ignorePreviousRules, .ignorePreviousRules, .block
        ])
        for rule in compiled.rules[4...6] {
            #expect(rule.trigger.ifDomain == ["*site.example"])
            #expect(rule.trigger.resourceType == ["script"])
            #expect(rule.trigger.loadType == ["third-party"])
        }
        // Not blocked in DNS, which cannot make the exception.
        #expect(compiled.output.dnsDomains == ["plain.example"])
        #expect(compiled.output.report.skippedRuleCounts.isEmpty)
    }

    @Test("$to= is written into the address filter")
    func requestHostInclusions() throws {
        func filters(_ rule: String) throws -> [String] { try rules(rule).rules.map(\.trigger.urlFilter) }
        #expect(try filters("*$image,to=a.example|b.example") == [
            #"^[^:]+://+([^:/?#]+\.)?a\.example[:/?#]"#, #"^[^:]+://+([^:/?#]+\.)?b\.example[:/?#]"#
        ])
        #expect(try filters("/pop/x.js$script,to=a.example") == [
            #"^[^:]+://+([^:/?#]+\.)?a\.example/pop/x\.js"#, #"^[^:]+://+([^:/?#]+\.)?a\.example[:/].*/pop/x\.js"#
        ])
        #expect(try filters("||b.a.example/x$script,to=a.example") == filters("||b.a.example/x$script"))
        // A part of a file name can stand anywhere behind the host.
        #expect(try filters(".gif$image,to=a.example") == [#"^[^:]+://+([^:/?#]+\.)?a\.example[:/].*\.gif"#])
        // The host is in the expression already; the alternative that `$to=` does not name is left out.
        #expect(try filters(#"/^https:\/\/[a-z]+\.(?:top|xyz)\/x/$script,to=xyz"#) == [#"^https:\/\/[a-z]+\.xyz\/x"#])
    }

    @Test("A $to= or $denyallow rule Aspis cannot express blocks nothing", arguments: [
        "*$script,denyallow=google.*,domain=a.example", "*$script,to=~google.*", "*$script,to=/x/", "*$script,denyallow=~a.example",
        "*$script,to=a.example,header=x", "@@*$script,denyallow=a.example,domain=b.example", "||b.example^$script,to=a.example",
        #"/^https:\/\/[a-z.]+\/x/$script,to=a.example"#, #"/^https:\/\/[a-z]+\.example\/x/$script,to=a.example"#,
        #"/^https:\/\/.+\.example\/x/$script,to=example"#, #"/\.example\/x/$script,to=example"#, #"/^https:\/\/[a-z]+\.xyz\/x/$script,to=top"#
    ])
    func inexpressibleRequestHosts(rule: String) throws {
        let compiled = try rules(rule)
        #expect(compiled.rules == [.inertSentinel])
        #expect(compiled.output.report.skippedRuleCounts == [.unsupportedModifier: 1])
    }

    @Test("$badfilter cancels a $denyallow rule only with the same hosts, and a full blocker drops it as a whole")
    func requestHostEdges() throws {
        let rule = "*$script,denyallow=a.example,domain=b.example"
        #expect(try rules(rule + "\n" + rule + ",badfilter").rules == [.inertSentinel])
        #expect(try rules(rule + "\n*$script,denyallow=c.example,domain=b.example,badfilter").rules.count == 2)

        let parsed = FilterParser().parse(rule + "\n||x.example^", listID: "t", slot: .ads)
        let output = SafariRuleCompiler(maxRulesPerSlot: 1).compile(parsedLists: [parsed])
        #expect(output.payloads.values.allSatisfy { !String(decoding: $0.jsonData, as: UTF8.self).contains("b.example") })
        #expect(output.report.skippedRuleCounts[.slotRuleLimitExceeded] != nil)
    }

    @Test("A block for a site without one of its subdomains gives a block and an exception")
    func siteWithoutSubdomain() throws {
        let compiled = try rules("||ads.example^$domain=a.example|~b.a.example")
        #expect(compiled.rules.map(\.trigger.ifDomain) == [["*a.example"], ["*b.a.example"]])
        #expect(compiled.rules.map(\.action.type) == [.block, .ignorePreviousRules])
    }

    // MARK: engine-2

    @Test("Selectors WebKit rejects are invalid: nested :has(), uBO's :shadow(), pseudo-elements in :has(), bad An+B")
    func selectorsWebKitRejects() {
        // Verbatim from the default lists on 2026-12-17; each made WebKit drop a whole chunk of 250 selectors.
        let fromLists = [
            #"*:has(> div:first-child:has(> div:first-child > a > img[src^="https://v.wpimg.pl/"]):not([alt], [id], [width], [data-src]) + div:empty)"#,
            #"[id^="outbrain_widget_"].OUTBRAIN[data-src]:has(:shadow(.ob-widget > .ob-widget-items-container > .ob-dynamic-rec-container > a[data-adv-id][rel*="sponsored"]))"#,
            #"[style*="display: block !important;"]:shadow([id])"#,
            "article:has(header:has(.ct-sponsored))",
            "div > [style]:has([style]:has([href*=\"&utm\"]))",
            "div:has(> div:has(> .adsbygoogle))",
            "p + div:has(.responsive-post:has([href^=\"https://www.semrush.com\"]))"
        ]
        for selector in fromLists {
            #expect(!CSSSelectorValidator.isValidWebKitSelector(selector), "\(selector)")
        }
        for selector in [
            "div:has(::before)", "div:has(> p:after)", "li:nth-child(2n+)", "li:nth-child(n2)", "li:nth-of-type(2n+1 of .x)",
            "p:dir(up)", "p:hover(1)", "p:not", "div:unknown-thing", "p::nonsense", "p::before(1)",
            "div::before .x", "a::after > b", "p::before.x", "p::before:hover", "p:before span",
            "div:not(.a::before)", "p:is(::after)", "li:nth-child(2n of ::before)"
        ] {
            #expect(!CSSSelectorValidator.isValidWebKitSelector(selector), "\(selector)")
        }
        for selector in [
            "div:has(> img)", "div:not(:has(> .ad))", "li:nth-child(2n + 1)", "li:nth-child(-n+3)", "li:nth-child(odd)",
            "li:nth-last-child(2n+1 of .ad-row)", "a::before", "a:before", "p:is(.a, .b) > span", "html:dir(rtl) .x",
            "input:placeholder-shown", "div:where(.a):first-of-type"
        ] {
            #expect(CSSSelectorValidator.isValidWebKitSelector(selector), "\(selector)")
        }
    }

    @Test("Only long-standing selectors share a hiding rule; :has() and newer syntax get one each")
    func chunkSafety() throws {
        #expect(CSSSelectorValidator.isChunkSafe(".ad:not(.keep) > a:first-child"))
        #expect(CSSSelectorValidator.isChunkSafe("li:nth-child(2n+1)"))
        #expect(!CSSSelectorValidator.isChunkSafe("div:has(> img)"))
        #expect(!CSSSelectorValidator.isChunkSafe("input:placeholder-shown"))
        #expect(!CSSSelectorValidator.isChunkSafe("div:has(:shadow(x))"))

        let compiled = try rules("""
        ##.one
        ##.two
        ##div:has(> img)
        ##input:placeholder-shown
        """)
        let hides = compiled.rules.filter { $0.action.type == .cssDisplayNone }
        #expect(Set(hides.compactMap(\.action.selector)) == [".one, .two", "div:has(> img)", "input:placeholder-shown"])
    }

    // MARK: engine-3

    @Test("A block without a positive type that is not a host rule never applies to pages or popups")
    func pathBlocksSkipPages() throws {
        let compiled = try rules("""
        /ad-manager/*
        ||cdn.example/adlib/$~image
        ||strict.example^
        @@/ad-manager/allowed
        ||imp.example/x/$important
        /popup-ad/$popup
        """)
        let byFilter = Dictionary(grouping: compiled.rules, by: \.trigger.urlFilter)
        let subresources = ["fetch", "font", "image", "media", "other", "ping", "raw", "script", "style-sheet", "svg-document", "websocket"]

        let path = try #require(byFilter[#"/ad-manager/"#])
        #expect(path.count == 2)
        #expect(path.contains { $0.trigger.resourceType == subresources && $0.trigger.loadContext == nil })
        #expect(path.contains { $0.trigger.resourceType == ["document"] && $0.trigger.loadContext == ["child-frame"] })

        let negated = compiled.rules.filter { $0.trigger.urlFilter.contains("adlib") }
        #expect(negated.count == 2)
        #expect(negated.contains { $0.trigger.resourceType == subresources.filter { $0 != "image" } })
        #expect(negated.contains { $0.trigger.resourceType == ["document"] && $0.trigger.loadContext == ["child-frame"] })

        // A rule for a whole host still blocks its pages (uBO's strict blocking), and exceptions are unchanged.
        let strict = try #require(compiled.rules.first { $0.trigger.urlFilter.contains("strict") })
        #expect(strict.trigger.resourceType == nil)
        let exception = try #require(compiled.rules.first { $0.action.type == .ignorePreviousRules })
        #expect(exception.trigger.resourceType == nil)
        // `$important` blocks are split the same way; an explicit `$popup` still blocks popups.
        #expect(compiled.rules.filter { $0.trigger.urlFilter.contains("imp") }.count == 2)
        let popup = try #require(compiled.rules.first { $0.trigger.urlFilter.contains("popup") })
        #expect(popup.trigger.resourceType == ["popup"])
    }

    // MARK: engine-4 and entities

    @Test("Entities match the name under a one- or two-label suffix, and only as a whole label")
    func entityMatching() throws {
        let google = try #require(EntityDomain(token: "google.*"))
        for host in ["google.de", "www.google.co.uk", "google.com.br", "a.b.google.fr"] {
            #expect(google.matches(host: host), "\(host)")
        }
        for host in ["notgoogle.com", "google", "google.com.evil.example", "googles.com"] {
            #expect(!google.matches(host: host), "\(host)")
        }
        let www = try #require(EntityDomain(token: "www.google.*"))
        #expect(www.isCovered(by: google))
        #expect(!google.isCovered(by: www))
        #expect(EntityDomain(token: "münchen.*")?.name == "xn--mnchen-3ya")
        #expect(EntityDomain(token: "*.*") == nil)
        #expect(EntityDomain(token: "goo gle.*") == nil)
        #expect(EntityDomain(token: "google.com") == nil)
        #expect(google.expandedDomains.contains("google.co.uk"))

        // The url-filter agrees with `matches(host:)`.
        let regex = try NSRegularExpression(pattern: google.urlFilter)
        func hit(_ url: String) -> Bool {
            regex.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil
        }
        #expect(hit("https://www.google.co.uk/search?q=1"))
        #expect(hit("http://google.de/"))
        #expect(!hit("https://notgoogle.com/"))
        #expect(!hit("https://google.com.evil.example/"))
        #expect(!hit("https://example.com/?u=https://google.com/"))
    }

    @Test("`*` before `##` means every site, and never turns a scriptlet loose on all of them")
    func starDomain() {
        let parsed = FilterParser().parse("""
        *##.a
        *,~site.example##.b
        *##+js(set-constant, a, 1)
        """, listID: "star", slot: .ads)
        #expect(parsed.cosmeticRules.map(\.hasUnsupportedIncludeDomains) == [false, false])
        #expect(parsed.cosmeticRules.map(\.includeDomains) == [[], []])
        #expect(parsed.cosmeticRules.map(\.excludeDomains) == [[], ["site.example"]])
        #expect(WebExtensionCompiler().compile(parsedLists: [parsed]).scriptletsByDomain.isEmpty)
    }

    @Test("The parser keeps entity domains next to the unsupported flags")
    func parserRecordsEntities() throws {
        let parsed = FilterParser().parse("""
        google.*,~mail.google.com,/re/,..bad##.x
        ||ads.example^$domain=google.*|~amazon.*|site.example
        """, listID: "t", slot: .ads)
        let cosmetic = try #require(parsed.cosmeticRules.first)
        #expect(cosmetic.entities.include.map(\.name) == ["google"])
        #expect(cosmetic.hasUnsupportedIncludeDomains)
        #expect(cosmetic.entities.hasOtherUnsupportedInclude)
        #expect(cosmetic.excludeDomains == ["mail.google.com"])

        let network = try #require(parsed.networkRules.first)
        #expect(network.entities.include.map(\.name) == ["google"])
        #expect(network.entities.exclude.map(\.name) == ["amazon"])
        #expect(!network.entities.hasOtherUnsupportedInclude)
        #expect(!network.entities.hasOtherUnsupportedExclude)
        #expect(!network.widensInSafari)
        let regexOnly = try #require(FilterParser().parse("/re/##.x", listID: "t", slot: .ads).cosmeticRules.first)
        #expect(!regexOnly.widensInSafari && regexOnly.hasUnsafeDomainWidening)
        #expect(regexOnly.domains.patterns.map(\.source) == ["re"])
        let framesOnly = try #require(FilterParser().parse("site.example>>##.x", listID: "t", slot: .ads).cosmeticRules.first)
        #expect(framesOnly.widensInSafari && !framesOnly.widensInExtension)
    }

    @Test("A rule limited to an entity is no global rule for DNS or $badfilter")
    func entityRulesStayLocal() throws {
        let compiled = try rules("""
        ||ads.example^$domain=google.*
        ||kept.example^
        ||kept.example^$domain=google.*,badfilter
        0.0.0.0 listed.example
        ||listed.example^$domain=google.*,badfilter
        """)
        #expect(!compiled.output.dnsDomains.contains("ads.example"))
        #expect(compiled.output.dnsDomains.contains("kept.example"))
        #expect(compiled.output.dnsDomains.contains("listed.example"))
        #expect(compiled.rules.contains { $0.trigger.urlFilter.contains("kept") && $0.trigger.ifDomain == nil })
        let scoped = try #require(compiled.rules.first { $0.trigger.urlFilter.contains("ads") })
        #expect(scoped.trigger.ifDomain?.contains("*google.de") == true)
    }

    // MARK: engine-5

    @Test("$generichide turns off generic hides on every load of the site, placed before any block so it lifts none")
    func hideExceptionOrdering() throws {
        let compiled = try rules("""
        ||quiet.example/ads.js
        ||blocked.example^
        @@||doc.example^$document
        ##.generic
        site.example##.specific
        calm.example##.calm-specific
        """, extra: [("""
        @@||quiet.example^$generichide
        @@||calm.example^$elemhide
        @@||plain.example^$specifichide
        @@||blocked.example^$ghide
        @@||gone.example^$ghide
        @@||gone.example^$generichide,badfilter
        @@*$ghide,domain=listed.example|other.*
        @@||shop.*^$ghide
        @@||wild*.example^$ghide
        """, .custom)])
        let r = compiled.rules
        let generic = try #require(r.firstIndex { $0.action.selector == ".generic" })
        let ghide = try #require(r.firstIndex { $0.action.type == .ignorePreviousRules && $0.trigger.ifDomain?.contains("*quiet.example") == true })
        let firstBlock = try #require(r.firstIndex { $0.action.type == .block })
        let specific = try #require(r.firstIndex { $0.action.selector == ".specific" })
        let document = try #require(r.firstIndex { $0.trigger.ifDomain == ["*doc.example"] })
        #expect(generic < ghide && ghide < firstBlock && firstBlock < specific && specific < document)

        // One rule for all loads on the sites, in any form uBO writes them; `$ghide,badfilter` cancels `$generichide`.
        let sites = Set(r.filter { $0.action.type == .ignorePreviousRules && $0.trigger.urlFilter == ".*" && $0.trigger.ifDomain != ["*doc.example"] }
            .flatMap { $0.trigger.ifDomain ?? [] })
        #expect(sites.isSuperset(of: ["*quiet.example", "*calm.example", "*blocked.example", "*listed.example", "*other.com", "*shop.co.uk"]))
        #expect(!sites.contains("*gone.example"))
        #expect(!sites.contains("*plain.example"))
        #expect(!sites.contains { $0.contains("wild") })
        #expect((compiled.output.report.skippedRuleCounts[.unsupportedModifier] ?? 0) == 1)
        // `$elemhide` also takes the site out of its site-specific hides.
        #expect(!r.contains { $0.action.selector == ".calm-specific" })

        // Generic hides have no type, so they also reach script-written frames; site hides match the frame's document.
        #expect(r[generic].trigger.resourceType == nil)
        #expect(r[specific].trigger.resourceType == ["document"])
        // None of them unblocks requests or DNS.
        #expect(compiled.output.dnsAllowedDomains.isDisjoint(with: ["quiet.example", "calm.example", "plain.example", "blocked.example"]))
        #expect(compiled.output.dnsDomains.contains("blocked.example"))
    }

    @Test("$elemhide on an entity takes the entity's site-specific hides out, frames included")
    func entitySpecificHide() throws {
        let compiled = try rules("""
        shop.*##.x
        shop.*,other.example##.y
        @@||shop.*^$ehide
        """)
        func has(_ selector: String, _ rule: SafariContentBlockerRule) -> Bool {
            rule.action.selector?.split(separator: ",").contains { $0.trimmingCharacters(in: .whitespaces) == selector } == true
        }
        #expect(!compiled.rules.contains { has(".x", $0) })
        let y = compiled.rules.filter { has(".y", $0) }
        #expect(y.count == 1)
        #expect(y.first?.trigger.urlFilter.contains("other") == true)
    }

    @Test("When a slot overflows, generic hides are kept before site-specific ones, $generichide only with them")
    func overflowKeepsGenericHides() throws {
        let text = """
        ##.generic
        site.example##.specific
        @@||quiet.example^$ghide
        """
        let parsed = FilterParser().parse(text, listID: "t", slot: .ads)
        for limit in [2, 3] {
            let output = SafariRuleCompiler(maxRulesPerSlot: limit).compile(parsedLists: [parsed])
            let decoded = try JSONDecoder().decode([SafariContentBlockerRule].self, from: try #require(output.payloads[.ads]).jsonData)
            #expect(decoded.first?.action.selector == ".generic", "limit \(limit)")
            #expect(decoded.contains { $0.action.type == .ignorePreviousRules } == (limit >= 2), "limit \(limit)")
            #expect(decoded.contains { $0.action.selector == ".specific" } == (limit >= 3), "limit \(limit)")
        }
    }

    @Test("$specifichide takes the site out of site-specific hides, its subdomains through unless-domain")
    func specificHide() throws {
        let compiled = try rules("""
        plain.example,other.example##.a
        example.org##.b
        ##.generic
        @@||plain.example^$specifichide
        @@||shop.example.org^$shide
        """)
        let a = compiled.rules.filter { $0.action.selector == ".a" }
        #expect(a.count == 1)
        #expect(a[0].trigger.urlFilter.contains("other"))
        let b = try #require(compiled.rules.first { $0.action.selector == ".b" })
        #expect(b.trigger.unlessDomain == ["*shop.example.org"])
        let generic = try #require(compiled.rules.first { $0.action.selector == ".generic" })
        #expect(generic.trigger.unlessDomain == nil)
    }

    @Test("Layer 2 drops generic procedural rules on $generichide sites and site rules on $specifichide sites")
    func hideExceptionsInLayer2() throws {
        let parsed = FilterParser().parse("""
        ##.card:has-text(Sponsored)
        quiet.example,calm.example,plain.example##.box:has-text(Ad)
        @@||quiet.example^$generichide
        @@||calm.example^$elemhide
        @@||plain.example^$specifichide
        """, listID: "t", slot: .ads)
        let bundle = WebExtensionCompiler().compile(parsedLists: [parsed])
        let generic = try #require(bundle.globalProcedural.first)
        #expect(Set(generic.excludedDomains ?? []) == ["quiet.example", "calm.example"])
        #expect(bundle.proceduralByDomain.keys.sorted() == ["quiet.example"])
    }

    // MARK: engine-9

    @Test("Site hides match the frame's own address; exclusions below the site stay expressible")
    func siteHidesByFrame() throws {
        let compiled = try rules("""
        example.com,~app.example.com##.ad
        """)
        let ad = try #require(compiled.rules.first { $0.action.selector == ".ad" })
        #expect(ad.trigger.urlFilter == #"^[^:]+://+([^:/?#]+\.)?example\.com[:/?#]"#)
        #expect(ad.trigger.ifDomain == nil)
        #expect(ad.trigger.unlessDomain == ["*app.example.com"])
        #expect(ad.trigger.resourceType == ["document"])
    }

    // MARK: engine-3, whole hosts

    @Test("Rules for a whole host, an IP address or an entity, and $all rules, still block pages")
    func wholeHostRulesBlockPages() throws {
        let compiled = try rules("""
        ||ads.example^
        ||1.2.3.4^
        ||badware.*^$domain=~badware.site
        ||tracker.example
        /landing/*$all
        /path-only/*
        """)
        for marker in ["ads", "1\\.2\\.3\\.4", "badware", "tracker", "landing"] {
            let matching = compiled.rules.filter { $0.trigger.urlFilter.contains(marker) }
            #expect(matching.count == 1, "\(marker)")
            #expect(matching.first?.trigger.resourceType == nil, "\(marker)")
        }
        #expect(compiled.rules.filter { $0.trigger.urlFilter.contains("path-only") }.count == 2)
        #expect(SafariRuleCompiler.isWholeHostPattern("||a-b.example.co.uk^"))
        #expect(SafariRuleCompiler.isWholeHostPattern("||name.*^"))
        #expect(!SafariRuleCompiler.isWholeHostPattern("||ads*.example^"))
        #expect(!SafariRuleCompiler.isWholeHostPattern("||example.com/ads"))
        #expect(!SafariRuleCompiler.isWholeHostPattern("||.example^"))
        #expect(!SafariRuleCompiler.isWholeHostPattern("||ad-"))
        #expect(!SafariRuleCompiler.isWholeHostPattern("||ads-.example^"))
        #expect(!SafariRuleCompiler.isWholeHostPattern("||localhost^"))
    }

    @Test("$badfilter matches option aliases: $ghide cancels $generichide")
    func badFilterAliases() {
        let parser = FilterParser()
        let pairs = [
            ("@@||a.example^$generichide", "@@||a.example^$ghide,badfilter"),
            ("@@||a.example^$ehide", "@@||a.example^$elemhide,badfilter"),
            ("@@||a.example^$specifichide", "@@||a.example^$shide,badfilter")
        ]
        for (rule, badfilter) in pairs {
            let parsed = parser.parse("\(rule)\n\(badfilter)", listID: "t", slot: .ads).networkRules
            #expect(parsed.count == 2)
            #expect(parsed[0].badFilterMatchKey == parsed[1].badFilterMatchKey, "\(rule)")
        }
        let all = parser.parse("||x.example^$all\n||x.example^$badfilter", listID: "t", slot: .ads).networkRules
        #expect(all[0].badFilterMatchKey != all[1].badFilterMatchKey)
    }
}
