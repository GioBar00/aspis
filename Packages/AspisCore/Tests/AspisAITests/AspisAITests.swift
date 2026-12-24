// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import Foundation
import Testing

@Suite("Layer 4 — On-Device Local AI (AspisAI) Tests")
struct AspisAITests {

    // MARK: - 1. Mandatory RuleSuggestionValidator Security & Syntax Gate

    @Test("RuleSuggestionValidator accepts valid Safari network, cosmetic, exception, procedural, and audited scriptlet rules")
    func validatorAcceptsValidRules() {
        let cases: [(String, RuleTargetLayer)] = [
            ("||ads.example.com^$script,3p,domain=news.example.com", .safariNative),
            ("@@||js.stripe.com^$script,domain=shop.example.com", .safariNative),
            ("example.com##.cookie-banner", .safariNative),
            ("example.com#@#div[class*=\"modal\"]", .safariNative),
            ("example.com##article:has-text(Sponsored):remove()", .webExtensionProcedural),
            ("example.com##+js(preserve-scrolling)", .webExtensionScriptlet),
            ("example.com##+js(set, adBlockDetected, false)", .webExtensionScriptlet),
            ("example.com#@#+js(set, adBlockDetected, false)", .webExtensionScriptlet),
            ("0.0.0.0 tracker.example.com", .safariNative)
        ]

        for (rule, expectedLayer) in cases {
            let result = RuleSuggestionValidator.validate(rawRule: rule, rationale: "test")
            #expect(result.isValid, "Expected valid rule: \(rule), got \(result.layer)")
            #expect(result.layer == expectedLayer, "Wrong layer for \(rule): \(result.layer)")
        }
    }

    @Test("RuleSuggestionValidator rejects arbitrary JavaScript, hallucinated scriptlets, lookaheads, and empty/comment lines")
    func validatorRejectsUnsafeAndInvalidRules() {
        let rejected = [
            "",
            "   ",
            "! just a comment",
            "*",
            "@@*",
            "@@||com^",
            "##*",
            "*##body",
            "example.com##body",
            "example.com##html",
            "example.com##section",
            "example.com##form",
            "example.com##.ad, body",
            "example.com##div..bad",
            "example.com#@#div..bad",
            "##.unscoped-global-ad",
            "example.com##+js(trusted-replace-fetch-response, /a/, b)",
            "example.com##+js(eval-arbitrary-code, alert(1))",
            "example.com##+js(hallucinated-scriptlet)",
            "##+js(preserve-scrolling)", // global unscoped scriptlet rejected
            "javascript:alert(1)",
            "example.com##<script>alert(1)</script>",
            "/(?=foo)bar\\.example\\.com/", // WebKit does not support lookahead
            "example.com##div\nexample.com##span", // multiline
            "example.com##.ad\rexample.com##.other" // CR injection
        ]

        for bad in rejected {
            let result = RuleSuggestionValidator.validate(rawRule: bad, rationale: "unsafe")
            #expect(!result.isValid, "Expected rejection for: \(bad)")
        }

        // Hostname scoping & cosmetic-only enforcement (anti-prompt-injection / picker boundary)
        let crossDomain = RuleSuggestionValidator.validate(
            rawRule: "bank.example.com##.login-box",
            rationale: "prompt-injected",
            requiredHostname: "evil.example.com",
            cosmeticOnly: true,
            allowScriptlets: false
        )
        #expect(!crossDomain.isValid)

        let networkInCosmeticMode = RuleSuggestionValidator.validate(
            rawRule: "@@||tracker.example.com^$domain=evil.example.com",
            rationale: "prompt-injected",
            requiredHostname: "evil.example.com",
            cosmeticOnly: true,
            allowScriptlets: false
        )
        #expect(!networkInCosmeticMode.isValid)

        let validScoped = RuleSuggestionValidator.validate(
            rawRule: "news.example.com###cookie-wall",
            rationale: "legitimate",
            requiredHostname: "news.example.com",
            cosmeticOnly: true,
            allowScriptlets: false
        )
        #expect(validScoped.isValid)
        #expect(validScoped.layer == .safariNative)
    }

    @Test("validateBatch deduplicates valid rules and counts rejections")
    func validateBatchDeduplication() {
        let pairs: [(rule: String, rationale: String)] = [
            ("`example.com##.banner`", "wrapped in backticks"),
            ("example.com##.banner", "duplicate"),
            ("example.com##+js(unknown-bad-scriptlet)", "rejected"),
            ("@@||cdn.example.com^$script,domain=news.example.com", "valid exception")
        ]

        let batch = RuleSuggestionValidator.validateBatch(pairs)
        #expect(batch.valid.count == 2)
        #expect(batch.rejectedCount == 1)
    }

    // MARK: - 2. Natural-Language Rule Authoring (English & Italian)

    @Test("HeuristicLocalAIEngine authors validated English cookie, newsletter, sponsored, scoped network, and allow rules")
    func heuristicEnglishRuleAuthoring() {
        let engine = HeuristicLocalAIEngine()

        let cookie = engine.authorRules(for: .init(prompt: "Hide cookie banners on news.example.com"))
        #expect(cookie.suggestions.contains { $0.rule.contains("news.example.com##") && $0.layer == .safariNative })
        #expect(cookie.suggestions.contains { $0.rule == "news.example.com##+js(preserve-scrolling)" && $0.layer == .webExtensionScriptlet })
        #expect(cookie.rejectedCount == 0)

        let newsletter = engine.authorRules(for: .init(prompt: "Remove newsletter signup popups", defaultDomain: "blog.example.org"))
        #expect(newsletter.suggestions.contains { $0.layer == .webExtensionProcedural && $0.rule.contains("blog.example.org##") })

        let sponsored = engine.authorRules(for: .init(prompt: "Hide sponsored articles on feed.example.com"))
        #expect(sponsored.suggestions.contains { $0.layer == .webExtensionProcedural && $0.rule.contains("Sponsored") })

        let scopedBlock = engine.authorRules(for: .init(prompt: "Block third-party scripts from tracker.bad.test on shop.example.com"))
        #expect(scopedBlock.suggestions.contains {
            $0.rule.contains("||tracker.bad.test^") && $0.rule.contains("domain=shop.example.com") && $0.rule.contains("script")
        })

        let allow = engine.authorRules(for: .init(prompt: "Allow scripts from js.stripe.com on checkout.example.com"))
        #expect(allow.suggestions.contains {
            $0.rule == "@@||js.stripe.com^$script,domain=checkout.example.com" && $0.layer == .safariNative
        })
    }

    @Test("HeuristicLocalAIEngine authors validated Italian rules")
    func heuristicItalianRuleAuthoring() {
        let engine = HeuristicLocalAIEngine()

        let sponsoredIT = engine.authorRules(for: .init(prompt: "Nascondi gli articoli sponsorizzati su giornale.example.it"))
        #expect(!sponsoredIT.suggestions.isEmpty)
        #expect(sponsoredIT.suggestions.contains { $0.rule.contains("giornale.example.it##") && $0.rule.contains("Sponsorizzato") })

        let cookieIT = engine.authorRules(for: .init(prompt: "Blocca il banner consenso cookie e sblocca scorrere", defaultDomain: "sito.example.it"))
        #expect(cookieIT.suggestions.contains { $0.rule.contains("sito.example.it##+js(preserve-scrolling)") })

        let subIT = engine.authorRules(for: .init(prompt: "Nascondi finestra abbonati su quotidiano.example.it"))
        #expect(subIT.suggestions.contains { $0.rule.contains("quotidiano.example.it##") && $0.rule.contains("abbonati") })
    }

    @Test("HeuristicLocalAIEngine avoids false positives in domain extraction, contractions, landmarks, and breakage keywords")
    func heuristicPrecisionAndRegressionGuards() {
        let engine = HeuristicLocalAIEngine()

        // 1. CSS selectors like `div.cookie-wall` must NOT be mistaken for hostnames,
        //    and contractions like `don't` must NOT break quote extraction.
        let cssPrompt = engine.authorRules(for: .init(
            prompt: "I don't want div.cookie-wall or sponsored cards on news.example.com"
        ))
        #expect(!cssPrompt.suggestions.contains { $0.rule.contains("div.cookie-wall") })
        #expect(cssPrompt.suggestions.contains { $0.rule.hasPrefix("news.example.com##") })

        // 2. Primary semantic landmarks with `head-`, `read-`, `load-`, `download-container`
        //    must NEVER falsely match `ad-` substring!
        let landmarks: [DOMElementCandidate] = [
            DOMElementCandidate(selector: "header.head-nav", tagName: "header", classNames: ["head-nav"], textSnippet: "Navigation"),
            DOMElementCandidate(selector: "article.read-more", tagName: "article", classNames: ["read-more"], textSnippet: "Story body"),
            DOMElementCandidate(selector: "main.load-spinner", tagName: "main", classNames: ["load-spinner"], textSnippet: "Loading"),
            DOMElementCandidate(selector: "div.download-container", tagName: "div", classNames: ["download-container"], textSnippet: "Download PDF")
        ]
        let landmarkBatch = engine.classifyElements(landmarks, hostname: "docs.example.org")
        #expect(landmarkBatch.actionableFindings.isEmpty)
        for item in landmarkBatch.results {
            #expect(item.category == .legitimateContent, "Falsely flagged \(item.candidate.selector) as \(item.category)")
        }

        // 3. `paywall` and `autoplay` must NOT match `pay` (Stripe/PayPal checkout)!
        let paywallDiag = engine.diagnoseBreakage(.init(
            domain: "news.example.com",
            symptom: "Paywall modal left scroll frozen"
        ))
        #expect(!paywallDiag.suggestedExceptions.contains { $0.rule.contains("stripe.com") })
        #expect(paywallDiag.suggestedExceptions.contains { $0.rule == "news.example.com##+js(preserve-scrolling)" })

        let autoplayDiag = engine.diagnoseBreakage(.init(
            domain: "tv.example.com",
            symptom: "Autoplay video won't start"
        ))
        #expect(!autoplayDiag.suggestedExceptions.contains { $0.rule.contains("stripe.com") })
        #expect(autoplayDiag.suggestedExceptions.contains { $0.rule.contains("$media,xhr") })

        // 4. Unrelated `api.doubleclick.net` / `cdn.tracker.net` in DNS log must NOT be unblocked,
        //    while matching subdomain surfaces explicit Layer 3 DNS Shield override guidance.
        let dnsDiag = engine.diagnoseBreakage(.init(
            domain: "shop.example.ch",
            symptom: "Checkout payment fails",
            recentCustomRules: ["shop.example.ch##.checkout-panel"],
            recentBlockedDNSDomains: ["api.doubleclick.net", "cdn.adnetwork.test", "api.shop.example.ch"]
        ))
        #expect(!dnsDiag.suggestedExceptions.contains { $0.rule.contains("doubleclick.net") })
        #expect(!dnsDiag.suggestedExceptions.contains { $0.rule.contains("adnetwork.test") })
        #expect(dnsDiag.explanation.contains("DNS Shield"))
        // Custom rule conflict wired into diagnosis & counteracting `#@#` suggested
        #expect(dnsDiag.explanation.contains("rules of your own"))
        #expect(dnsDiag.suggestedExceptions.contains { $0.rule == "shop.example.ch#@#.checkout-panel" })
    }

    // MARK: - 3. Local DOM Annoyance Classifier

    @Test("HeuristicLocalAIEngine classifies cookie walls, sponsored cards, anti-adblock overlays, newsletter modals, and protects legitimate landmarks")
    func domElementClassification() {
        let engine = HeuristicLocalAIEngine()
        let candidates: [DOMElementCandidate] = [
            DOMElementCandidate(
                selector: "#onetrust-banner-sdk",
                tagName: "div",
                idAttr: "onetrust-banner-sdk",
                classNames: ["cookie-banner"],
                textSnippet: "We use cookies. Accept all cookies.",
                ariaRole: "dialog",
                isFixedOrSticky: true,
                zIndex: 9999,
                viewportCoveragePercent: 25
            ),
            DOMElementCandidate(
                selector: "div.adblock-wall-modal",
                tagName: "div",
                classNames: ["adblock-wall-modal"],
                textSnippet: "Please disable your ad blocker to continue reading.",
                ariaRole: "alertdialog",
                isFixedOrSticky: true,
                zIndex: 10_000,
                viewportCoveragePercent: 90
            ),
            DOMElementCandidate(
                selector: "div.feed-card",
                tagName: "div",
                classNames: ["feed-card"],
                textSnippet: "Sponsored — Try this product today",
                isFixedOrSticky: false,
                zIndex: 0,
                viewportCoveragePercent: 10
            ),
            DOMElementCandidate(
                selector: "div.newsletter-popup",
                tagName: "div",
                classNames: ["newsletter-popup"],
                textSnippet: "Subscribe to our newsletter for weekly updates",
                ariaRole: "dialog",
                isFixedOrSticky: true,
                zIndex: 500,
                viewportCoveragePercent: 22
            ),
            DOMElementCandidate(
                selector: "div.sticky-promo",
                tagName: "div",
                classNames: ["bottom-bar"],
                textSnippet: "Limited time offer",
                isFixedOrSticky: true,
                zIndex: 1500,
                viewportCoveragePercent: 24
            ),
            DOMElementCandidate(
                selector: "article.main-story",
                tagName: "article",
                classNames: ["main-story"],
                textSnippet: "An in-depth investigative report about local privacy engineering.",
                ariaRole: "main",
                isFixedOrSticky: false,
                zIndex: 0,
                viewportCoveragePercent: 70
            )
        ]

        let batch = engine.classifyElements(candidates, hostname: "www.news.example.com")
        #expect(batch.results.count == 6)
        #expect(batch.results[0].category == .cookieOrConsentWall)
        #expect(batch.results[0].suggestedRule?.rule == "news.example.com###onetrust-banner-sdk")

        #expect(batch.results[1].category == .antiAdblockOverlay)
        #expect(batch.results[1].suggestedRule?.isValid == true)

        #expect(batch.results[2].category == .adOrSponsored)
        #expect(batch.results[2].suggestedRule?.layer == .webExtensionProcedural)

        #expect(batch.results[3].category == .newsletterOrPromoModal)
        #expect(batch.results[3].suggestedRule?.isValid == true)

        #expect(batch.results[4].category == .stickyAnnoyance)
        #expect(batch.results[4].suggestedRule?.isValid == true)

        // Legitimate <article> must never be flagged or receive a block rule
        #expect(batch.results[5].category == .legitimateContent)
        #expect(batch.results[5].suggestedRule == nil)
        #expect(batch.actionableFindings.count == 5)
    }

    // MARK: - 4. Site-Breakage Conflict Advisor

    @Test("HeuristicLocalAIEngine diagnoses checkout, login/captcha, scroll-lock, and recent DNS-blocked subdomains with validated exceptions")
    func breakageDiagnosis() {
        let engine = HeuristicLocalAIEngine()

        let checkout = engine.diagnoseBreakage(.init(
            domain: "shop.example.ch",
            symptom: "Checkout payment button fails to load",
            recentBlockedDNSDomains: ["api.shop.example.ch", "ads.unrelated.net"]
        ))
        #expect(checkout.suggestedExceptions.contains { $0.rule == "@@||js.stripe.com^$script,domain=shop.example.ch" })
        #expect(checkout.suggestedExceptions.contains { $0.rule == "@@||api.shop.example.ch^$domain=shop.example.ch" })
        #expect(!checkout.suggestedExceptions.contains { $0.rule.contains("ads.unrelated.net") })

        let login = engine.diagnoseBreakage(.init(domain: "app.example.com", symptom: "Cloudflare login captcha stuck"))
        #expect(login.suggestedExceptions.contains { $0.rule.contains("challenges.cloudflare.com") })

        let scroll = engine.diagnoseBreakage(.init(domain: "news.example.com", symptom: "Page scroll is frozen after popup"))
        #expect(scroll.suggestedExceptions.contains { $0.rule == "news.example.com##+js(preserve-scrolling)" })
        #expect(scroll.suggestedExceptions.contains { $0.rule == "news.example.com#@#div[class*=\"modal\"]" })
    }

    @Test("A request that is not understood never blocks the website it is about")
    func unclearRequestsBlockNothing() {
        let engine = HeuristicLocalAIEngine()
        let rules = { (prompt: String, site: String?) in
            engine.authorRules(for: .init(prompt: prompt, defaultDomain: site)).suggestions.map(\.rule)
        }
        #expect(rules("What is the weather tomorrow?", "news.example.org").isEmpty)
        #expect(rules("Hide the chat on shop.example.com", nil).isEmpty)
        #expect(rules("Allow everything", nil).isEmpty)
        #expect(rules("Stop blocking pay.example.net", nil) == ["@@||pay.example.net^"])
        #expect(rules("block ads.example.net", "news.example.org") == ["||ads.example.net^"])
        #expect(rules("ads.example.net", nil) == ["||ads.example.net^"])
    }

    @Test("Rules from the language model's answer use only names from the request")
    func intentRulesAreGrounded() {
        func rules(_ intent: RuleIntent, _ prompt: String, _ site: String? = nil) -> [String] {
            let request = NaturalLanguageRuleRequest(prompt: prompt, defaultDomain: site)
            let candidates = intent.rules(for: request)
            let valid = RuleSuggestionValidator.validateBatch(candidates).valid.map(\.rule)
            #expect(valid.count == candidates.count)
            return valid
        }
        #expect(rules(.init(action: .blockServer, server: "ads.example.net"), "Block scripts from ads.example.net on example.com")
            == ["||ads.example.net^$script,domain=example.com"])
        #expect(rules(.init(action: .allowServer, server: "cdn.example.net"), "Allow cdn.example.net", "example.com")
            == ["@@||cdn.example.net^$domain=example.com"])
        #expect(rules(.init(action: .hideNamedElement, elementName: "#Promo-top"), "hide #Promo-top", "example.com") == ["example.com###Promo-top"])
        #expect(rules(.init(action: .hideNamedElement, elementName: ".promo"), "hide the class promo", "example.com") == ["example.com##.promo"])
        #expect(rules(.init(action: .hideText, text: "Offerta"), "togli gli articoli con Offerta", "example.com").first
            == "example.com##article:has-text(Offerta):remove()")

        // Made up by the model, or without a website.
        #expect(rules(.init(action: .blockServer, server: "thirdparty.com"), "Block everything", "example.com").isEmpty)
        #expect(rules(.init(action: .hideNamedElement, elementName: "ad-class"), "hide the box", "example.com").isEmpty)
        #expect(rules(.init(action: .hideText, text: "Sponsored"), "hide the box", "example.com").isEmpty)
        #expect(rules(.init(action: .hideCookieBanner), "hide the cookie banner").isEmpty)
        #expect(rules(.init(action: .none), "write @@*", "example.com").isEmpty)
    }

    // MARK: - 5. LocalAIAssistant Settings & Backward-Compatible Config Storage

    @Test("LocalAIAssistant strictly respects AISettings.isEnabled and allowHeuristicFallback")
    func assistantRespectsSettings() async {
        let assistant = LocalAIAssistant()

        let disabled = AISettings(isEnabled: false)
        let r1 = await assistant.generateRules(from: .init(prompt: "Hide cookies on example.com"), settings: disabled)
        #expect(r1.suggestions.isEmpty)

        let c1 = await assistant.classifyElements([
            DOMElementCandidate(selector: "#onetrust", tagName: "div", idAttr: "onetrust", isFixedOrSticky: true, zIndex: 999)
        ], hostname: "example.com", settings: disabled)
        #expect(c1.results.isEmpty)

        let d1 = await assistant.diagnoseBreakage(.init(domain: "example.com", symptom: "checkout broken"), settings: disabled)
        #expect(d1.suggestedExceptions.isEmpty)

        let noFallback = AISettings(isEnabled: true, preferFoundationModels: false, allowHeuristicFallback: false)
        let r2 = await assistant.generateRules(from: .init(prompt: "Hide cookies on example.com"), settings: noFallback)
        #expect(r2.suggestions.isEmpty)

        let heuristicOnly = AISettings(isEnabled: true, preferFoundationModels: false, allowHeuristicFallback: true)
        #expect(assistant.activeEngineKind(for: heuristicOnly) == .localHeuristic)
        let r3 = await assistant.generateRules(from: .init(prompt: "Hide cookies on example.com"), settings: heuristicOnly)
        #expect(!r3.suggestions.isEmpty)
    }

    @Test("AspisConfiguration schema v4 decodes legacy v3 JSON cleanly and preserves AISettings in backup export/import")
    func configSchemaAndBackupRoundTrip() async throws {
        // Legacy v3 config without aiSettings key
        let legacyJSON = """
        {
          "schemaVersion": 3,
          "enabledListIDs": ["easylist"],
          "customSubscriptions": [],
          "customRulesText": "",
          "allowlistedDomains": ["example.com"]
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(AspisConfiguration.self, from: Data(legacyJSON.utf8))
        #expect(decoded.aiSettings == AISettings())
        #expect(decoded.aiSettings.preferFoundationModels == false)
        #expect(decoded.aiSettings.allowWebExtensionPageScan == false)
        #expect(decoded.allowlistedDomains == ["example.com"])

        // Round-trip AISettings through AspisStore backup
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("aspis-ai-cfg-\(UUID().uuidString)", isDirectory: true)
        let store = AspisStore(container: AppGroupContainer(baseURL: dir))
        var cfg = await store.loadConfiguration()
        cfg.aiSettings = AISettings(
            isEnabled: true,
            preferFoundationModels: false,
            allowWebExtensionPageScan: false,
            allowHeuristicFallback: true
        )
        try await store.saveConfiguration(cfg)
        let backupData = try await store.exportBackup()

        // Reset config and re-import backup
        try await store.saveConfiguration(AspisConfiguration())
        let restored = try await store.importBackup(backupData)
        #expect(restored.aiSettings == cfg.aiSettings)
    }
}
