// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import Foundation
import Testing

@Suite("AspisEngine — uBO Preprocessor, Parser & Compiler")
struct AspisEngineTests {

    @Test("Preprocessor evaluates !#if / !#else / !#endif for Safari environments without AdGuard tokens")
    func preprocessorConditionals() {
        let raw = """
        ! Title: Test List
        ! Version: 2026.12.13
        ! Expires: 5 days
        ! Homepage: https://example.com
        !#if env_safari
        ||safari-only-ad.example^
        !#else
        ||non-safari-ad.example^
        !#endif
        !#if\tenv_safari && env_mobile
        ||ios-only-ad.example^
        !#endif
        !#if !cap_html_filtering
        ||fallback-ad.example^
        !#endif
        !#if adguard_app_safari || adguard_app_ios || adguard_app_mac
        ||adguard-only-rule.example^$cookie=foo
        !#endif
        """

        let iosResult = FilterPreprocessor(environment: .safari(isMobile: true)).process(raw)
        #expect(iosResult.lines.contains("||safari-only-ad.example^"))
        #expect(!iosResult.lines.contains("||non-safari-ad.example^"))
        #expect(iosResult.lines.contains("||ios-only-ad.example^"))
        #expect(iosResult.lines.contains("||fallback-ad.example^"))
        #expect(!iosResult.lines.contains("||adguard-only-rule.example^$cookie=foo"))

        let macResult = FilterPreprocessor(environment: .safari(isMobile: false)).process(raw)
        #expect(macResult.lines.contains("||safari-only-ad.example^"))
        #expect(!macResult.lines.contains("||ios-only-ad.example^"))

        // Header-only metadata extraction without scanning the body
        let fastMeta = FilterPreprocessor.extractMetadata(from: raw)
        #expect(fastMeta.title == "Test List")
        #expect(fastMeta.version == "2026.12.13")
        #expect(fastMeta.expiresSeconds == TimeInterval(5 * 86_400))
        #expect(FilterListMetadata.parseExpires("nan") == nil)
        #expect(FilterListMetadata.parseExpires("-5 days") == nil)
    }

    @Test("Aspis is an uBlock Origin that can only declare its rules, as many lists ask in one of two ways", arguments: ["ext_ublock", "ext_ubol"])
    func isUBlock(token: String) {
        let lines = FilterPreprocessor(environment: .safari(isMobile: true)).process("!#if \(token)\n||a.example^\n!#else\n||b.example^\n!#endif").lines
        #expect(lines.contains("||a.example^") && !lines.contains("||b.example^"))
    }

    @Test("Parser classifies network, cosmetic, ID selector, procedural, scriptlet, and multi-host rules")
    func parserClassifiesUBOTaxonomy() {
        let raw = """
        ! Comment line
        # Hosts comment line
        0.0.0.0 tracker.example.com second.tracker.example.com # inline comment
        127.0.0.1 localhost
        adserver.example.net
        ||ads.example.org^$script,3p,domain=news.example.com|~safe.example.com
        @@||ads.example.org/ok.js$script
        ||evil.example.org^$important
        ||broken.example.org^$badfilter
        example.com##.ad-banner
        ###onetrust-consent-sdk
        example.com#@#.ad-banner
        youtube.com##div:has-text(Sponsored):remove()
        youtube.com##+js(json-prune, playerResponse.adPlacements)
        example.com##^script:has-text(adblock)
        example.com#%#//scriptlet('set-constant', 'x', '1')
        example.com$$script[tag-content="ad"]
        example.com#$#.ad { height: 0; }
        """

        let parsed = FilterParser(environment: .safari(isMobile: false))
            .parse(raw, listID: "test", slot: .ads)

        #expect(parsed.hostRules.map(\.domain) == ["tracker.example.com", "second.tracker.example.com", "adserver.example.net"])
        #expect(parsed.networkRules.count == 4)
        #expect(parsed.cosmeticRules.count == 3)
        #expect(parsed.cosmeticRules.contains { $0.selector == "#onetrust-consent-sdk" && !$0.isException })
        #expect(parsed.proceduralRules.map(\.selector) == ["div:has-text(Sponsored):remove()", ".ad:style(height: 0;)"])
        #expect(parsed.scriptletRules.map(\.name) == ["json-prune", "remove-html"])
        #expect(parsed.scriptletRules[0].arguments == ["playerResponse.adPlacements"])
        #expect(parsed.skippedRules.filter { $0.reason == .htmlFilter }.count == 1)
        #expect(parsed.skippedRules.filter { $0.reason == .unsupportedExtendedSyntax }.count == 1)
    }

    @Test("DomainNormalizer enforces RFC 3492 Punycode and rejects malformed hosts and filename filters")
    func domainNormalizerAndPlainDomainSafety() {
        #expect(DomainNormalizer.punycodeEncodeLabel("münchen") == "xn--mnchen-3ya")
        #expect(DomainNormalizer.normalizeDomain("München.DE.") == "xn--mnchen-3ya.de")
        #expect(DomainNormalizer.normalizeWebKitDomain("https://sub.example.com/path") == "*sub.example.com")
        #expect(DomainNormalizer.normalizeWebKitDomain("**example.com") == nil)
        #expect(DomainNormalizer.normalizeWebKitDomain("foo*bar.com") == nil)
        #expect(DomainNormalizer.normalizeWebKitDomain("example.com:8080") == nil)
        #expect(DomainNormalizer.normalizeWebKitDomain("google.*") == nil)
        // Only a rule may name an ending or an address of this device.
        for (name, scope) in ["PL": "pl", "localhost": "localhost", "рф": "xn--p1ai", "[::1]": "[::1]", "127.0.0.1": "127.0.0.1", "a.example.com": "a.example.com"] {
            #expect(DomainNormalizer.ruleScope(name) == scope)
        }
        for name in ["", "a", "12", "-pl", "p l", "pl:80", "*", "[ad]x", "[a.*]", "[::1", "https://a.example"] {
            #expect(DomainNormalizer.ruleScope(name) == nil, "\(name)")
        }
        #expect(SafariContentBlockerRule.pausing(on: ["com"]) == nil, "A person who pauses `com` means no website")

        // Plain domain heuristic rejects web asset filenames & IPv4 addresses
        #expect(DomainNormalizer.normalizePlainDomainLine("ad.js") == nil)
        #expect(DomainNormalizer.normalizePlainDomainLine("analytics.js") == nil)
        #expect(DomainNormalizer.normalizePlainDomainLine("pixel.png") == nil)
        #expect(DomainNormalizer.normalizePlainDomainLine("banner.gif") == nil)
        #expect(DomainNormalizer.normalizePlainDomainLine("1.2.3.4") == nil)
        #expect(DomainNormalizer.normalizePlainDomainLine("tracker.example.net") == "tracker.example.net")

        // Inside [Adblock Plus 2.0] lists, bare lines are ABP URL filters, never HostRules
        let abpList = """
        [Adblock Plus 2.0]
        ad.js
        analytics.js
        pixel.png
        1.2.3.4
        """
        let parsed = FilterParser().parse(abpList, listID: "easylist", slot: .ads)
        #expect(parsed.hostRules.isEmpty)
        #expect(parsed.networkRules.count == 4)
        let compiled = SafariRuleCompiler().compile(parsedLists: [parsed])
        #expect(compiled.dnsDomains.isEmpty)
    }

    @Test("Entity domains apply to the entity's sites; patterns and blocks excluding an entity never widen to every site")
    func entityAndRegexDomainsNeverWidenToGlobal() throws {
        let raw = """
        *$script,3p,domain=blogspot.*
        google.*##.sidebar
        amazon.*##main > div:first-child
        google.*,~mail.google.com##.promo
        ||tracker.example.com^$domain=~google.*
        /^foo\\./##.banner
        ~google.*##.everywhere-else
        """
        let parsed = FilterParser().parse(raw, listID: "entities", slot: .ads)
        let output = SafariRuleCompiler().compile(parsedLists: [parsed])
        let rules = try JSONDecoder().decode([SafariContentBlockerRule].self, from: try #require(output.payloads[.ads]).jsonData)

        // Nothing became a rule for every site
        #expect(!rules.contains { $0.trigger.urlFilter == ".*" && $0.trigger.ifDomain == nil && $0.trigger.unlessDomain == nil })
        // The hide for names by a pattern is only for their own addresses, and the block looks at the page's
        let banner = try #require(rules.first { $0.action.selector == ".banner" })
        #expect(banner.trigger.urlFilter.hasPrefix(#"^https?:\/\/(foo\.)"#))
        let tracker = try #require(rules.first { $0.trigger.urlFilter.contains("tracker") })
        #expect(tracker.trigger.unlessTopURL == [try #require(EntityDomain(token: "google.*")).urlFilter])
        #expect(output.report.skippedRuleCounts[.unsupportedDomainConstraint] == nil)

        // `google.*##` hides in frames showing a Google site, by the frame's own address
        let sidebar = try #require(rules.first { $0.action.selector == ".sidebar" })
        #expect(sidebar.trigger.urlFilter == #"^[^:]+://+([^:/?#]+\.)?google\.[^:/?#.]+(\.[^:/?#.]+)?[:/?#]"#)
        let promo = try #require(rules.first { $0.action.selector == ".promo" })
        #expect(promo.trigger.unlessDomain == ["*mail.google.com"])
        // An excluded entity in a generic hide becomes the entity's common domains
        let elsewhere = try #require(rules.first { $0.action.selector == ".everywhere-else" })
        #expect(elsewhere.trigger.urlFilter == ".*")
        #expect(elsewhere.trigger.unlessDomain?.contains("*google.com") == true)
        #expect(elsewhere.trigger.unlessDomain?.contains("*google.co.uk") == true)
        // A network rule limited to an entity gets the entity's common domains
        let script = try #require(rules.first { $0.trigger.resourceType == ["script"] })
        #expect(script.trigger.ifDomain?.contains("*blogspot.com") == true)
        #expect(script.trigger.loadType == ["third-party"])
    }

    @Test("Layer 1 enforces deny-by-default modifiers, load-context, negated types, and $reason URL parsing")
    func denyByDefaultModifiersAndLoadContext() throws {
        let raw = """
        ||strict.example.com^$strict3p
        ||cookie.example.com^$cookie=session
        ||unknown.example.com^$somefuturemodifier
        ||conflict.example.com^$1p,3p
        ||iframe-only.example.com^$subdocument
        ||top-only.example.com^$document
        ||no-top-doc.example.com^$~document
        ||script-and-frame.example.com^$script,subdocument
        ||third-party-neg.example.com^$~1p
        ||reason-url.example.com^$reason=https://github.com/uBlockOrigin/uAssets/issues/1,script
        """
        let parsed = FilterParser().parse(raw, listID: "mods", slot: .ads)
        let output = SafariRuleCompiler().compile(parsedLists: [parsed])
        let rules = try JSONDecoder().decode([SafariContentBlockerRule].self, from: try #require(output.payloads[.ads]).jsonData)

        // Unsupported / conflicting modifiers are strictly dropped
        #expect(!rules.contains { $0.trigger.urlFilter.contains("strict\\.example") })
        #expect(!rules.contains { $0.trigger.urlFilter.contains("cookie\\.example") })
        #expect(!rules.contains { $0.trigger.urlFilter.contains("unknown\\.example") })
        #expect(!rules.contains { $0.trigger.urlFilter.contains("conflict\\.example") })

        // `$subdocument` uses `load-context: ["child-frame"]`
        let subdoc = try #require(rules.first { $0.trigger.urlFilter.contains("iframe-only") })
        #expect(subdoc.trigger.resourceType == ["document"])
        #expect(subdoc.trigger.loadContext == ["child-frame"])

        // `$document` block uses `load-context: ["top-frame"]`
        let topDoc = try #require(rules.first { $0.trigger.urlFilter.contains("top-only") })
        #expect(topDoc.trigger.resourceType == ["document"])
        #expect(topDoc.trigger.loadContext == ["top-frame"])

        // `$~document` spares top-frame document while blocking subresources and child frames
        let noTopRules = rules.filter { $0.trigger.urlFilter.contains("no-top-doc") }
        #expect(noTopRules.count == 2)
        #expect(noTopRules.contains { $0.trigger.resourceType?.contains("document") == false && $0.trigger.loadContext == nil })
        #expect(noTopRules.contains { $0.trigger.resourceType == ["document"] && $0.trigger.loadContext == ["child-frame"] })

        // `$script,subdocument` splits so `script` is NOT restricted to child frames
        let splitRules = rules.filter { $0.trigger.urlFilter.contains("script-and-frame") }
        #expect(splitRules.count == 2)
        #expect(splitRules.contains { $0.trigger.resourceType == ["script"] && $0.trigger.loadContext == nil })
        #expect(splitRules.contains { $0.trigger.resourceType == ["document"] && $0.trigger.loadContext == ["child-frame"] })

        // `$~1p` maps to third-party
        let neg1p = try #require(rules.first { $0.trigger.urlFilter.contains("third-party-neg") })
        #expect(neg1p.trigger.loadType == ["third-party"])

        // `$reason=https://.../1,script` preserves `,script`
        let reasonRule = try #require(rules.first { $0.trigger.urlFilter.contains("reason-url") })
        #expect(reasonRule.trigger.resourceType == ["script"])
    }

    @Test("Parser handles regex patterns with trailing $ inside regex")
    func parserRegexWithDollar() {
        let raw = """
        /^https?:\\/\\/ads\\d+\\.example\\.com\\/banner$/$image,3p
        """
        let parsed = FilterParser().parse(raw, listID: "regex", slot: .ads)
        #expect(parsed.networkRules.count == 1)
        let rule = parsed.networkRules[0]
        #expect(rule.isRegex)
        #expect(rule.pattern == #"/^https?:\/\/ads\d+\.example\.com\/banner$/"#)
        #expect(rule.resourceTypes == [.image])
        #expect(rule.loadType == .thirdParty)

        let translated = WebKitRegexTranslator.translate(pattern: rule.pattern, isRegex: true)
        #expect(translated == .regex(#"^https?:\/\/ads[0-9]+\.example\.com\/banner$"#))
    }

    @Test("WebKitRegexTranslator enforces strict WebKit grammar, Punycode IDN, and trailing ^ EOS matching")
    func regexSanitizationAndTrailingCaret() throws {
        // Unsupported raw regex constructs rejected by strict positive grammar
        #expect(WebKitRegexTranslator.translate(pattern: "/foo(?=bar)/", isRegex: true) == .unsupported(.unsupportedRegex))
        #expect(WebKitRegexTranslator.translate(pattern: "/a++/", isRegex: true) == .unsupported(.unsupportedRegex))
        #expect(WebKitRegexTranslator.translate(pattern: "/a**/", isRegex: true) == .unsupported(.unsupportedRegex))
        #expect(WebKitRegexTranslator.translate(pattern: "/*foo/", isRegex: true) == .unsupported(.unsupportedRegex))
        #expect(WebKitRegexTranslator.translate(pattern: "/^*/", isRegex: true) == .unsupported(.unsupportedRegex))
        #expect(WebKitRegexTranslator.translate(pattern: "/[z-a]/", isRegex: true) == .unsupported(.unsupportedRegex))
        #expect(WebKitRegexTranslator.translate(pattern: #"/[a-\d]/"#, isRegex: true) == .unsupported(.unsupportedRegex))
        #expect(WebKitRegexTranslator.translate(pattern: "/[]/", isRegex: true) == .unsupported(.unsupportedRegex))
        #expect(WebKitRegexTranslator.translate(pattern: "/()/", isRegex: true) == .unsupported(.unsupportedRegex))

        // Valid lowerings
        #expect(WebKitRegexTranslator.translate(pattern: "/(?:banner)_ad/", isRegex: true) == .regex("(banner)_ad"))
        #expect(WebKitRegexTranslator.translate(pattern: #"/foo\sbar/"#, isRegex: true) == .regex("foo[ ]bar"))

        // IDN hostnames Punycode cleanly; non-ASCII path segments reject cleanly
        #expect(
            WebKitRegexTranslator.translate(pattern: "||münchen.example^", isRegex: false)
                == .regex(#"^[^:]+://+([^:/?#]+\.)?xn--mnchen-3ya\.example[:/?#]"#)
        )
        #expect(
            WebKitRegexTranslator.translate(pattern: "||example.com/ümlaut^", isRegex: false)
                == .unsupported(.nonASCIIDomainOrPattern)
        )

        // Trailing `^` on path URLs matches BOTH end-of-URL and query/separator, without matching `.json`
        guard case .regexes(let pathExpressions) = WebKitRegexTranslator.translate(pattern: "||example.com/ads.js^", isRegex: false),
              let pathRegexStr = pathExpressions.first
        else {
            Issue.record("Expected valid regex for ||example.com/ads.js^")
            return
        }
        let pathRegex = try NSRegularExpression(pattern: pathRegexStr)
        func matches(_ url: String, _ rx: NSRegularExpression) -> Bool {
            let range = NSRange(url.startIndex..<url.endIndex, in: url)
            return rx.firstMatch(in: url, range: range) != nil
        }
        #expect(matches("https://example.com/ads.js", pathRegex))
        #expect(matches("https://cdn.example.com/ads.js?v=1", pathRegex))
        #expect(matches("https://example.com/ads.js/extra", pathRegex))
        #expect(!matches("https://example.com/ads.json", pathRegex))
        #expect(!matches("https://evil.com/?x=.example.com/ads.js", pathRegex))
    }

    @Test("Cross-slot @@ propagation, cosmetic ordering after network @@, and $document exceptions")
    func crossSlotExceptionsAndRuleOrdering() throws {
        let adsList = FilterParser().parse(
            """
            ||cancelled.example.com^$script
            ||normal-ad.example.com^
            ||stripe-blocked.example.com^$script
            ||must-block.example.com^$important
            example.com##.promo
            """,
            listID: "ads",
            slot: .ads
        )
        let unbreakList = FilterParser().parse(
            """
            ||cancelled.example.com^$script,badfilter
            ||normal-ad.example.com^$removeparam=utm_source,badfilter
            @@||normal-ad.example.com^
            @@||stripe-blocked.example.com^$script
            @@||checkout.example.com^$document
            """,
            listID: "unbreak",
            slot: .custom
        )

        let output = SafariRuleCompiler().compile(
            parsedLists: [adsList, unbreakList],
            exemptions: WebsiteExemptions(paused: ["trusted.example.org", "**poison.invalid", "bad.example:8080"])
        )

        // `$removeparam=...,badfilter` did NOT cancel `||normal-ad.example.com^`; only `$script,badfilter` cancelled `cancelled.example.com`
        #expect(output.report.badFilterCancellations == 1)

        // Unqualified `@@||normal-ad.example.com^` removes it from Layer 3 DNS, while `$important` remains
        #expect(!output.dnsDomains.contains("normal-ad.example.com"))
        #expect(output.dnsAllowedDomains.contains("normal-ad.example.com"))
        #expect(output.dnsDomains.contains("must-block.example.com"))

        let adsPayload = try #require(output.payloads[.ads])
        let adsRules = try JSONDecoder().decode([SafariContentBlockerRule].self, from: adsPayload.jsonData)

        // Cancelled rule must not appear
        #expect(!adsRules.contains { $0.trigger.urlFilter.contains("cancelled") })

        // Cross-slot `@@||stripe-blocked.example.com^$script` from `.custom` was mirrored into `.ads`!
        let stripeBlockIdx = try #require(adsRules.firstIndex { $0.trigger.urlFilter.contains("stripe-blocked") && $0.action.type == .block })
        let stripeExcIdx = try #require(adsRules.firstIndex { $0.trigger.urlFilter.contains("stripe-blocked") && $0.action.type == .ignorePreviousRules })
        #expect(stripeBlockIdx < stripeExcIdx)

        // Exact precedence order:
        // networkBlocks < networkExceptions < importantBlocks < cosmeticRules < documentExceptions < allowlistRule
        let normalBlockIdx = try #require(adsRules.firstIndex { $0.trigger.urlFilter.contains("normal-ad") && $0.action.type == .block })
        let exceptionIdx = try #require(adsRules.firstIndex { $0.trigger.urlFilter.contains("normal-ad") && $0.action.type == .ignorePreviousRules })
        let importantIdx = try #require(adsRules.firstIndex { $0.trigger.urlFilter.contains("must-block") && $0.action.type == .block })
        let cosmeticIdx = try #require(adsRules.firstIndex { $0.action.type == .cssDisplayNone })
        let docExcIdx = try #require(adsRules.firstIndex { $0.trigger.ifDomain == ["*checkout.example.com"] && $0.action.type == .ignorePreviousRules })
        let allowlistIdx = try #require(adsRules.firstIndex { $0.trigger.ifDomain == ["*trusted.example.org"] && $0.action.type == .ignorePreviousRules })

        #expect(normalBlockIdx < exceptionIdx)
        #expect(exceptionIdx < importantIdx)
        #expect(importantIdx < cosmeticIdx)
        #expect(cosmeticIdx < docExcIdx)
        #expect(docExcIdx < allowlistIdx)
    }

    @Test("Strict CSS validation, #@#/subdomain scoping, and deterministic cosmetic chunking")
    func cssValidationScopingAndChunking() throws {
        // 1. Strict CSS validator rejects WebKit-poisoning selectors & routes inline `{...}` to procedural
        let badCSS = """
        example.com##:matches-media((max-width:768px)) .ad
        example.com##:-abp-properties(width:300px)
        example.com##script:inject(bab-defuser.js)
        example.com##div..ad
        example.com##.ad,
        example.com##div >> .ad
        example.com##div[id=123]
        example.com##.valid-class
        example.com##.md\\:block:has(> img[alt="ad" i])
        example.com##.inline-style {height: 0px !important;}
        example.com##.inline-remove {remove:true;}
        """
        let parsedCSS = FilterParser().parse(badCSS, listID: "css", slot: .ads)
        #expect(parsedCSS.cosmeticRules.map(\.selector) == [".valid-class", #".md\:block:has(> img[alt="ad" i])"#])
        #expect(parsedCSS.proceduralRules.contains { $0.selector == ".inline-style:style(height: 0px !important;)" })
        #expect(parsedCSS.proceduralRules.contains { $0.selector == ".inline-remove:remove()" })

        // 2. `#@#` subdomain/parent & negated scoping + `#@?#` not treated as comment
        let scoped = """
        sub.example.com##.banner
        example.com#@#.banner
        example.com##.modal
        app.example.com#@#.modal
        ##.negated-global
        ~bad.example.com#@#.negated-global
        #@?#div:has-text(Sponsored)
        """
        let parsedScoped = FilterParser().parse(scoped, listID: "scoped", slot: .ads)
        #expect(parsedScoped.proceduralRules.contains { $0.isException && $0.selector == "div:has-text(Sponsored)" })

        let compiledScoped = SafariRuleCompiler().compile(parsedLists: [parsedScoped])
        let scopedRules = try JSONDecoder().decode([SafariContentBlockerRule].self, from: try #require(compiledScoped.payloads[.ads]).jsonData)
        // Parent exception suppressed `sub.example.com##.banner`
        #expect(!scopedRules.contains { $0.action.selector?.contains(".banner") == true })
        // Subdomain exception keeps `example.com##.modal` and leaves `app.example.com` out
        let modal = try #require(scopedRules.first { $0.action.selector == ".modal" })
        #expect(modal.trigger.urlFilter == #"^[^:]+://+([^:/?#]+\.)?example\.com[:/?#]"#)
        #expect(modal.trigger.unlessDomain == ["*app.example.com"])
        #expect((compiledScoped.report.skippedRuleCounts[.mixedDomainConstraints] ?? 0) == 0)
        // Negated `~bad.example.com#@#.negated-global` narrowed rule to `bad.example.com` instead of killing it
        let narrowed = try #require(scopedRules.first { $0.action.selector == ".negated-global" })
        #expect(narrowed.trigger.urlFilter == #"^[^:]+://+([^:/?#]+\.)?bad\.example\.com[:/?#]"#)
        #expect(narrowed.trigger.ifDomain == nil)

        // 3. Cosmetic chunking groups 600 generic selectors into 3 chunks (max 250/chunk)
        let manyGeneric = (1...600).map { "##.ad-slot-\($0)" }.joined(separator: "\n")
        let parsedMany = FilterParser().parse(manyGeneric, listID: "chunk", slot: .ads)
        let compiledMany = SafariRuleCompiler(maxCosmeticSelectorsPerChunk: 250).compile(parsedLists: [parsedMany])
        let chunkRules = try JSONDecoder().decode([SafariContentBlockerRule].self, from: try #require(compiledMany.payloads[.ads]).jsonData)
        #expect(chunkRules.count == 3)
        #expect(chunkRules.allSatisfy { $0.action.type == .cssDisplayNone })
    }

    @Test("Slot overflow preserves rule precedence and allowlist while reporting overflowCount")
    func slotOverflowPreservesAllowlist() throws {
        let manyBlocks = (1...40).map { "||ad-\($0).example.com^" }.joined(separator: "\n")
            + "\n||must.example.com^$important\n"
        let parsed = FilterParser().parse(manyBlocks, listID: "overflow", slot: .ads)
        let output = SafariRuleCompiler(maxRulesPerSlot: 5).compile(
            parsedLists: [parsed],
            exemptions: WebsiteExemptions(paused: ["safe.example.org"])
        )
        let payload = try #require(output.payloads[.ads])
        #expect(payload.ruleCount == 5)
        // 41 blocks and an allowlist rule in each blocker: four blocks fit in the full one, and three in each of the others, which also
        // need the rule that lifts them where the full one does nothing.
        #expect(ContentBlockerSlot.allCases.allSatisfy { output.payloads[$0]?.ruleCount == 5 })
        #expect(payload.overflowCount == 25)
        let decoded = try JSONDecoder().decode([SafariContentBlockerRule].self, from: payload.jsonData)
        #expect(decoded.last?.trigger.ifDomain == ["*safe.example.org"])
        #expect(decoded.contains { $0.trigger.urlFilter.contains("must\\.example\\.com") })
    }

    @Test("A full blocker's last blocks go to blockers with room, together with every exception")
    func overflowMovesToOtherSlots() throws {
        let blocks = (1...12).map { "||ad-\($0).example.com^" }.joined(separator: "\n") + "\n@@||ad-12.example.com/ok^\n"
        let output = SafariRuleCompiler(maxRulesPerSlot: 8).compile(
            parsedLists: [FilterParser().parse(blocks, listID: "big", slot: .ads)]
        )
        var blocked: Set<String> = []
        for slot in [ContentBlockerSlot.ads, .privacy] {
            let payload = try #require(output.payloads[slot])
            let rules = try JSONDecoder().decode([SafariContentBlockerRule].self, from: payload.jsonData)
            blocked.formUnion(rules.filter { $0.action.type == .block }.map(\.trigger.urlFilter))
            #expect(rules.last?.action.type == .ignorePreviousRules)
            #expect(rules.count <= 8 && payload.overflowCount == 0)
        }
        #expect(blocked.count == 12)
    }

    @Test("Compiler emits inert sentinel for empty slots when no allowlist is set")
    func emptySlotSentinel() throws {
        let output = SafariRuleCompiler().compile(parsedLists: [], exemptions: WebsiteExemptions())
        for slot in ContentBlockerSlot.allCases {
            let payload = try #require(output.payloads[slot])
            #expect(payload.isSentinelOnly)
            #expect(payload.ruleCount == 0)
            let decoded = try JSONDecoder().decode([SafariContentBlockerRule].self, from: payload.jsonData)
            #expect(decoded == [.inertSentinel])
        }
    }

    @Test("Bundled offline starter lists load and compile across all 5 slots")
    func bundledStarterLists() {
        var parsed: [ParsedFilterList] = []
        let parser = FilterParser()
        for list in FilterListCatalog.all {
            if let text = list.bundledFallbackName.flatMap(BundledStarterLists.load) {
                parsed.append(parser.parse(text, listID: list.id, slot: list.slot))
            }
        }
        #expect(parsed.count == ContentBlockerSlot.allCases.count)

        let output = SafariRuleCompiler().compile(parsedLists: parsed)
        #expect(output.report.totalNativeRules > 50)
        #expect(output.report.dnsDomainsExtracted > 40)
    }

    @Test("DNS leaves hosts alone that a list needs on some sites, unless a hosts list or the user names them")
    func dnsHonoursSiteExceptions() {
        let list = FilterParser().parse(
            """
            ||player.example^
            ||parent.example^
            ||listed.example^
            ||mine.example^
            ||must.example^$important
            ||plain.example^
            @@||player.example/sdk.js$script,domain=video.example
            @@||cdn.parent.example^$domain=shop.example
            @@||sub.listed.example^$domain=shop.example
            @@||mine.example^$domain=shop.example
            @@||must.example^$script
            @@||plain.example^$ghide
            @@||unblocked.example^$domain=shop.example
            """,
            listID: "ads",
            slot: .ads
        )
        let hosts = FilterParser().parse("0.0.0.0 listed.example", listID: "hosts", slot: .privacy)
        let mine = FilterParser().parse("||mine.example^", listID: "mine", slot: .custom)
        let output = SafariRuleCompiler().compile(parsedLists: [list, hosts, mine], exemptions: WebsiteExemptions())

        #expect(output.dnsDomains == [
            "parent.example", "listed.example", "mine.example", "must.example", "plain.example"
        ])
        #expect(output.dnsAllowedDomains == ["cdn.parent.example"])
    }
}
