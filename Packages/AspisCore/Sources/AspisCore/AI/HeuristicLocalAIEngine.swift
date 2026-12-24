// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Deterministic, 100% on-device rule-based helper engine for Layer 4.
///
/// Works on iOS 18+, macOS 15+, non-Apple-Intelligence devices, inside memory-constrained
/// Safari Web Extension `.appex` processes, and whenever `FoundationModels` is disabled or
/// unavailable. `HelperVocabulary` has the words it understands.
public struct HeuristicLocalAIEngine: Sendable {
    public init() {}

    // MARK: - 1. Natural-Language Rule Authoring

    public func authorRules(for request: NaturalLanguageRuleRequest) -> RuleAuthoringResponse {
        let prompt = request.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else {
            return RuleAuthoringResponse(explanation: .noRuleFits, suggestions: [], rejectedCount: 0)
        }

        let lower = prompt.lowercased()
        let domains = Self.extractDomains(from: prompt, fallback: request.defaultDomain)
        let primaryDomain = domains.first ?? ""
        let quotedPhrases = extractQuotedPhrases(from: prompt)

        let isScrollIntent = HelperVocabulary.scroll.isIn(lower)
            || (HelperVocabulary.locked.isIn(lower) && HelperVocabulary.page.isIn(lower))
        let isAllowIntent = HelperVocabulary.allow.isIn(lower) || (HelperVocabulary.unblock.isIn(lower) && !isScrollIntent)
        let isCookieIntent = HelperVocabulary.cookies.isIn(lower)
        let isNewsletterIntent = HelperVocabulary.newsletter.isIn(lower)
        let isStickyIntent = HelperVocabulary.overlay.isIn(lower)
        let sponsoredLabel = HelperVocabulary.sponsored.first { $0.asked.isIn(lower) }?.label
        let isThirdParty = HelperVocabulary.thirdParty.isIn(lower)
        let isScriptIntent = HelperVocabulary.script.isIn(lower)
        let isImageIntent = HelperVocabulary.image.isIn(lower)
        let isTrackerIntent = HelperVocabulary.tracker.isIn(lower)
        let isBlockIntent = HelperVocabulary.block.isIn(lower)

        var candidates: [(String, String)] = []

        if isAllowIntent {
            guard let target = domains.first else {
                return RuleAuthoringResponse(explanation: .noRuleFits, suggestions: [], rejectedCount: 0)
            }
            var modifiers: [String] = []
            if isScriptIntent { modifiers.append("script") }
            if isImageIntent { modifiers.append("image") }
            if domains.count >= 2 {
                modifiers.append("domain=\(domains[1])")
            }
            let suffix = modifiers.isEmpty ? "" : "$\(modifiers.joined(separator: ","))"
            candidates.append(("@@||\(target)^\(suffix)", String(localized: "rule.allows", defaultValue: "Allows \(target)", bundle: .module)))
        } else {
            // Network-level domain blocking when 2 domains ("block X on Y") or network keywords are present
            if domains.count >= 2 && (isScriptIntent || isImageIntent || isTrackerIntent || isBlockIntent) {
                let blockedHost = domains[0]
                let siteHost = domains[1]
                var mods: [String] = ["domain=\(siteHost)"]
                if isScriptIntent { mods.append("script") }
                if isImageIntent { mods.append("image") }
                if isThirdParty { mods.append("3p") }
                candidates.append((
                    "||\(blockedHost)^$\(mods.joined(separator: ","))",
                    String(localized: "rule.blocks_on", defaultValue: "Blocks \(blockedHost) on \(siteHost)", bundle: .module)
                ))
            } else if !primaryDomain.isEmpty && (isTrackerIntent || isScriptIntent) && !isCookieIntent && !isNewsletterIntent && sponsoredLabel == nil && !isStickyIntent {
                var mods: [String] = []
                if isScriptIntent { mods.append("script") }
                if isThirdParty || isTrackerIntent { mods.append("3p") }
                let suffix = mods.isEmpty ? "" : "$\(mods.joined(separator: ","))"
                candidates.append(("||\(primaryDomain)^\(suffix)", String(localized: "rule.blocks", defaultValue: "Blocks \(primaryDomain)", bundle: .module)))
            }

            // Cosmetic / Procedural rules
            if isCookieIntent {
                candidates += Self.cookieBannerRules(on: primaryDomain)
            }

            if isNewsletterIntent {
                candidates += Self.newsletterRules(on: primaryDomain)
            }

            if let sponsoredLabel {
                candidates += Self.labelledCardRules(on: primaryDomain, label: quotedPhrases.first ?? sponsoredLabel)
            } else if let phrase = quotedPhrases.first {
                candidates.append(("\(primaryDomain)##div:has-text(\(phrase)):upward(1):remove()", String(localized: "rule.removes_boxes_with", defaultValue: "Removes boxes that contain “\(phrase)”", bundle: .module)))
            }

            if isStickyIntent && !isCookieIntent && !isNewsletterIntent {
                candidates.append(("\(primaryDomain)##[class*=\"sticky-banner\" i], [class*=\"promo-bar\" i], [class*=\"floating-banner\" i]", String(localized: "rule.hides_bars", defaultValue: "Hides bars that stay on the screen", bundle: .module)))
                candidates.append(("\(primaryDomain)##[class*=\"paywall-modal\" i], [class*=\"popup-overlay\" i]", String(localized: "rule.hides_popups", defaultValue: "Hides pop-ups over the page", bundle: .module)))
            }

            if isScrollIntent && !primaryDomain.isEmpty {
                candidates.append(("\(primaryDomain)##+js(preserve-scrolling)", String(localized: "rule.scrolls_again", defaultValue: "Makes \(primaryDomain) scroll again", bundle: .module)))
            }

            // "block ads.example.com", or only the address. Never for a request that was not understood: that would
            // block the website it is about.
            if candidates.isEmpty, isBlockIntent || !prompt.contains(" "), !Self.extractDomains(from: prompt, fallback: nil).isEmpty {
                candidates.append(("||\(primaryDomain)^", String(localized: "rule.blocks", defaultValue: "Blocks \(primaryDomain)", bundle: .module)))
            }
        }

        let validated = RuleSuggestionValidator.validateBatch(candidates)
        return RuleAuthoringResponse(
            explanation: validated.valid.isEmpty ? .noRuleFits : "",
            suggestions: validated.valid,
            rejectedCount: validated.rejectedCount
        )
    }

    static func cookieBannerRules(on site: String) -> [(String, String)] {
        var rules = [
            ("\(site)##[id*=\"cookie\" i], [class*=\"cookie-banner\" i], [class*=\"consent-banner\" i]", String(localized: "rule.hides_cookies", defaultValue: "Hides cookie banners", bundle: .module)),
            ("\(site)##[id*=\"onetrust\" i], [id*=\"didomi\" i], [class*=\"cmp-container\" i]", String(localized: "rule.hides_shared_cookies", defaultValue: "Hides the cookie banners many websites share", bundle: .module))
        ]
        if !site.isEmpty {
            rules.append(("\(site)##+js(preserve-scrolling)", String(localized: "rule.scrolls_after_cookies", defaultValue: "Makes the page scroll again if the banner stopped it", bundle: .module)))
        }
        return rules
    }

    static func newsletterRules(on site: String) -> [(String, String)] {
        var rules = [("\(site)##[class*=\"newsletter\" i], [id*=\"newsletter\" i]", String(localized: "rule.hides_newsletters", defaultValue: "Hides newsletter boxes", bundle: .module))]
        if !site.isEmpty {
            rules.append(("\(site)##div:has-text(/newsletter|subscribe|iscriviti|abbonati|abonnez|abonnier|suscr|inscreva/i):upward(1):remove()", String(localized: "rule.removes_subscribe_boxes", defaultValue: "Removes boxes whose text asks you to subscribe", bundle: .module)))
        }
        return rules
    }

    static func labelledCardRules(on site: String, label: String) -> [(String, String)] {
        [
            ("\(site)##article:has-text(\(label)):remove()", String(localized: "rule.removes_articles_with", defaultValue: "Removes articles that contain “\(label)”", bundle: .module)),
            ("\(site)##div:has-text(/^\(escapeRegexText(label))$/i):upward(2):remove()", String(localized: "rule.removes_boxes_labelled", defaultValue: "Removes boxes labelled “\(label)”", bundle: .module))
        ]
    }

    // MARK: - 2. Local DOM Annoyance Classification

    public func classifyElements(
        _ candidates: [DOMElementCandidate],
        hostname rawHost: String
    ) -> DOMClassificationBatchResponse {
        let host = Self.cleanDomain(rawHost)
        return DOMClassificationBatchResponse(results: candidates.map { classifySingle($0, hostname: host) })
    }

    private func classifySingle(
        _ candidate: DOMElementCandidate,
        hostname: String
    ) -> DOMClassificationResult {
        let tag = candidate.tagName.lowercased()
        let rawIdentifiers = ([candidate.idAttr] + candidate.classNames + [candidate.ariaRole])
            .map { $0.lowercased() }
            .filter { !$0.isEmpty }
        let tokens = rawIdentifiers.joined(separator: " ")
        let text = candidate.textSnippet.lowercased()

        func legitimate(_ confidence: Double) -> DOMClassificationResult {
            DOMClassificationResult(
                candidate: candidate, category: .legitimateContent, confidence: confidence, rationale: "", suggestedRule: nil
            )
        }
        func finding(
            _ category: DOMAnnoyanceCategory, _ confidence: Double, _ reason: String, operators: String = ""
        ) -> DOMClassificationResult {
            let validated = RuleSuggestionValidator.validate(
                rawRule: "\(hostname)##\(candidate.selector)\(operators)",
                rationale: reason,
                requiredHostname: hostname,
                cosmeticOnly: true,
                allowScriptlets: false
            )
            return DOMClassificationResult(
                candidate: candidate,
                category: category,
                confidence: confidence,
                rationale: reason,
                suggestedRule: validated.isValid ? validated : nil
            )
        }

        // Never flag primary semantic content containers unless an explicit ad/annoyance
        // identifier boundary matches (prevents `head-`, `read-`, `load-`, `download-container`
        // from falsely matching `ad-`).
        if ["main", "article", "nav", "header", "footer", "body", "html"].contains(tag),
           !hasAdOrAnnoyanceLandmarkMarker(rawIdentifiers)
        {
            return legitimate(0.92)
        }

        // 1. Anti-adblock overlay detection
        if HelperVocabulary.adBlockerNotice.isIn(text) || containsAny(tokens, ["anti-adblock", "adblock-wall", "adblock-modal", "fc-ab-root"]) {
            return finding(
                .antiAdblockOverlay, candidate.isFixedOrSticky ? 0.95 : 0.85,
                String(localized: "scan.ad_blocker.reason", defaultValue: "Asks you to turn off your ad blocker.", bundle: .module)
            )
        }

        // 2. Cookie / Consent wall detection
        if containsAny(tokens, [
            "onetrust", "cookiebot", "didomi", "qc-cmp", "usercentrics", "trustarc",
            "cookie-banner", "cookie-consent", "gdpr-banner", "privacy-modal", "cmp-wrapper", "iubenda"
        ]) || (candidate.isFixedOrSticky && HelperVocabulary.cookieQuestion.isIn(text)) {
            return finding(
                .cookieOrConsentWall, 0.93,
                String(localized: "scan.cookies.reason", defaultValue: "Looks like a cookie banner that many websites use.", bundle: .module)
            )
        }

        // 3. Ad / Sponsored content detection (boundary-checked tokens to avoid `read-slot`/`download-container`)
        let hasAdTokens = hasExplicitAdIdentifier(rawIdentifiers)
        let adLabel = candidate.textSnippet.count < 160 ? HelperVocabulary.adLabels.first { $0.found.isIn(text) }?.label : nil
        if hasAdTokens || adLabel != nil {
            return hasAdTokens
                ? finding(.adOrSponsored, 0.92, String(localized: "scan.ad.reason_name", defaultValue: "The page calls it an ad.", bundle: .module))
                : finding(
                    .adOrSponsored, 0.78,
                    String(localized: "scan.ad.reason_label", defaultValue: "It is labelled as an ad.", bundle: .module),
                    operators: ":has-text(\(adLabel ?? "")):remove()"
                )
        }

        // 4. Newsletter / Promo modal detection
        if containsAny(tokens, ["newsletter", "subscribe-modal", "signup-popup", "lead-capture", "promo-modal", "exit-intent"])
            || (candidate.isFixedOrSticky && HelperVocabulary.subscribeQuestion.isIn(text))
        {
            return finding(
                .newsletterOrPromoModal, 0.87,
                String(localized: "scan.newsletter.reason", defaultValue: "Asks you to subscribe.", bundle: .module)
            )
        }

        // 5. Intrusive sticky high-z-index banner covering significant viewport
        if candidate.isFixedOrSticky && candidate.zIndex >= 900 && candidate.viewportCoveragePercent >= 18 {
            return finding(
                .stickyAnnoyance, 0.74,
                String(localized: "scan.cover.reason", defaultValue: "Stays on the screen and covers part of the page.", bundle: .module)
            )
        }

        return legitimate(0.80)
    }

    // MARK: - 3. Site-Breakage Conflict Explainer

    public func diagnoseBreakage(_ request: BreakageDiagnosisRequest) -> BreakageDiagnosisResponse {
        diagnoseBreakage(request, kind: breakageKind(of: request.symptom))
    }

    /// Word-boundary matching prevents `paywall` / `autoplay` from triggering Stripe checkout,
    /// and prevents `display` / `replay` from triggering video player diagnosis.
    func breakageKind(of symptom: String) -> BreakageKind {
        let lower = symptom.lowercased()
        if HelperVocabulary.payment.isIn(lower) { return .payment }
        if HelperVocabulary.signIn.isIn(lower) { return .signIn }
        if HelperVocabulary.media.isIn(lower) { return .media }
        if HelperVocabulary.lockedPage.isIn(lower) { return .lockedPage }
        return .other
    }

    func diagnoseBreakage(_ request: BreakageDiagnosisRequest, kind: BreakageKind) -> BreakageDiagnosisResponse {
        let domain = Self.cleanDomain(request.domain)
        guard !domain.isEmpty else {
            return BreakageDiagnosisResponse(
                likelyCause: String(localized: "breakage.no_website", defaultValue: "Website missing", bundle: .module),
                explanation: String(localized: "breakage.no_website.text", defaultValue: "Enter the address of the website, such as shop.example.com.", bundle: .module),
                suggestedExceptions: []
            )
        }

        let cause: String
        var explanation: String
        var candidates: [(String, String)] = []

        switch kind {
        case .payment:
            cause = String(localized: "breakage.payment", defaultValue: "A payment service may be blocked", bundle: .module)
            explanation = String(localized: "breakage.payment.text", defaultValue: "Shops load payment services from other websites, and the filter lists sometimes take them for trackers.", bundle: .module)
            candidates.append(("@@||js.stripe.com^$script,domain=\(domain)", String(localized: "rule.allows_stripe", defaultValue: "Allows Stripe on \(domain)", bundle: .module)))
            candidates.append(("@@||paypal.com^$script,frame,domain=\(domain)", String(localized: "rule.allows_paypal", defaultValue: "Allows PayPal on \(domain)", bundle: .module)))
            candidates.append(("@@||adyen.com^$script,frame,domain=\(domain)", String(localized: "rule.allows_adyen", defaultValue: "Allows Adyen on \(domain)", bundle: .module)))
        case .signIn:
            cause = String(localized: "breakage.sign_in", defaultValue: "A sign-in check may be blocked", bundle: .module)
            explanation = String(localized: "breakage.sign_in.text", defaultValue: "Many websites use another service to sign you in or to check that you are human.", bundle: .module)
            candidates.append(("@@||challenges.cloudflare.com^$script,frame,domain=\(domain)", String(localized: "rule.allows_cloudflare", defaultValue: "Allows Cloudflare’s check on \(domain)", bundle: .module)))
            candidates.append(("@@||hcaptcha.com^$script,frame,domain=\(domain)", String(localized: "rule.allows_hcaptcha", defaultValue: "Allows hCaptcha on \(domain)", bundle: .module)))
            candidates.append(("@@||accounts.google.com^$script,frame,domain=\(domain)", String(localized: "rule.allows_google", defaultValue: "Allows signing in with Google on \(domain)", bundle: .module)))
        case .media:
            cause = String(localized: "breakage.media", defaultValue: "Part of the video player may be blocked", bundle: .module)
            explanation = String(localized: "breakage.media.text", defaultValue: "Players often do not start when something they load is blocked.", bundle: .module)
            candidates.append(("@@||\(domain)^$media,xhr", String(localized: "rule.allows_media", defaultValue: "Allows videos and data from \(domain)", bundle: .module)))
        case .lockedPage:
            cause = String(localized: "breakage.locked", defaultValue: "A hidden pop-up may still lock the page", bundle: .module)
            explanation = String(localized: "breakage.locked.text", defaultValue: "When a pop-up is hidden, the page behind it sometimes stays locked.", bundle: .module)
            candidates.append(("\(domain)##+js(preserve-scrolling)", String(localized: "rule.scrolls_again", defaultValue: "Makes \(domain) scroll again", bundle: .module)))
            candidates.append(("\(domain)#@#div[class*=\"modal\"]", String(localized: "rule.shows_popups", defaultValue: "Shows pop-ups on \(domain)", bundle: .module)))
        case .other:
            cause = String(localized: "breakage.other", defaultValue: "A rule may be too strict for this website", bundle: .module)
            explanation = String(localized: "breakage.other.text", defaultValue: "It often helps to allow what the website loads from its own address. Ads from other companies stay blocked.", bundle: .module)
            candidates.append(("@@||\(domain)^$1p,script,xhr", String(localized: "rule.allows_own_scripts", defaultValue: "Allows scripts and data from \(domain)", bundle: .module)))
        }

        // Inspect user's own custom rules affecting this domain so conflicts with custom rules surface immediately.
        let matchingCustomRules = findConflictingCustomRules(in: request.recentCustomRules, for: domain)
        if !matchingCustomRules.isEmpty {
            let sample = matchingCustomRules.prefix(2).joined(separator: ", ")
            explanation += " " + String(localized: "breakage.own_rules", defaultValue: "You also have rules of your own for this website: \(sample)", bundle: .module)
            for rule in matchingCustomRules.prefix(2) {
                if let sepRange = rule.range(of: "##"), !rule.contains("+js(") {
                    let selector = String(rule[sepRange.upperBound...]).trimmingCharacters(in: .whitespaces)
                    if !selector.isEmpty && !selector.contains(":has-text(") && !selector.contains(":upward(") {
                        candidates.append(("\(domain)#@#\(selector)", String(localized: "rule.undoes_own", defaultValue: "Undoes your own rule on \(domain)", bundle: .module)))
                    }
                }
            }
        }

        // Correlate ONLY same-site / subdomain DNS blocks (never unrelated third-party `cdn`/`api` ad trackers!)
        // and explicitly tell the user to add Layer 3 DNS Shield Allow overrides because Safari `@@` cannot bypass DNS.
        var matchedDNSDomains: [String] = []
        for blocked in request.recentBlockedDNSDomains {
            let cleanBlocked = Self.cleanDomain(blocked)
            guard !cleanBlocked.isEmpty else { continue }
            if DomainNormalizer.domain(cleanBlocked, matchesScope: domain) {
                if !matchedDNSDomains.contains(cleanBlocked) {
                    matchedDNSDomains.append(cleanBlocked)
                }
                candidates.append(("@@||\(cleanBlocked)^$domain=\(domain)", String(localized: "rule.allows_in_safari", defaultValue: "Allows \(cleanBlocked) in Safari", bundle: .module)))
            }
        }
        if !matchedDNSDomains.isEmpty {
            let list = matchedDNSDomains.prefix(3).joined(separator: ", ")
            explanation += " " + String(localized: "breakage.dns_blocked", defaultValue: "The DNS Shield also blocked \(list). To allow it, open the DNS Shield page, then Always Block or Allow.", bundle: .module)
        }

        let validated = RuleSuggestionValidator.validateBatch(candidates)
        return BreakageDiagnosisResponse(
            likelyCause: cause,
            explanation: explanation,
            suggestedExceptions: validated.valid
        )
    }

    // MARK: - Private Helpers

    /// Checks whether any identifier (`id`, `class`, `role`) has an ad/annoyance marker on a
    /// real token boundary (so `head-nav`, `read-more`, `load-bar`, `download-container` never match `ad-`).
    private func hasAdOrAnnoyanceLandmarkMarker(_ identifiers: [String]) -> Bool {
        identifiers.contains { raw in
            containsAny(raw, ["sponsored", "promo", "cookie", "consent", "newsletter", "adsbygoogle", "outbrain", "taboola"])
                || raw.split { "-_ ".contains($0) }.contains { ["ad", "ads", "advert"].contains($0) }
        }
    }

    /// Checks whether any identifier explicitly represents an ad or sponsored slot on token boundaries.
    private func hasExplicitAdIdentifier(_ identifiers: [String]) -> Bool {
        let exactSubstrings = [
            "adsbygoogle", "sponsored", "promoted-post", "outbrain", "taboola", "revcontent", "dfp-ad"
        ]
        let adSlotSuffixes: Set<String> = ["slot", "banner", "container", "wrapper", "unit", "box", "card", "frame"]
        return identifiers.contains { raw in
            if containsAny(raw, exactSubstrings) { return true }
            let segments = raw.split { "-_ ".contains($0) }.map(String.init)
            return zip(segments, segments.dropFirst()).contains { ["ad", "ads"].contains($0) && adSlotSuffixes.contains($1) }
        }
    }

    private func findConflictingCustomRules(in rules: [String], for domain: String) -> [String] {
        rules.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { rule in
            guard !rule.isEmpty, !rule.hasPrefix("!"), !rule.hasPrefix("@@"), !rule.contains("#@#") else { return false }
            let lower = rule.lowercased()
            return lower.hasPrefix("\(domain)##")
                || containsAny(lower, [",\(domain)##", "domain=\(domain)", "|\(domain)"])
        }
    }

    static func extractDomains(from text: String, fallback: String?) -> [String] {
        // Common HTML tags that appear before `.class-name` in CSS selectors like `div.cookie-wall`
        let htmlTagPrefixes: Set<String> = [
            "div", "span", "section", "article", "header", "footer", "nav", "aside", "main",
            "p", "a", "ul", "ol", "li", "button", "input", "img", "form", "dialog", "body", "html"
        ]
        let nonDomainExts: Set<String> = [
            "js", "css", "png", "jpg", "jpeg", "gif", "svg", "webp", "html", "htm", "json", "txt", "mp4", "woff", "woff2", "xml"
        ]

        var found: [String] = []
        let pattern = #"(?:https?://)?([a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+)"#
        if let rx = try? NSRegularExpression(pattern: pattern) {
            let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
            for match in rx.matches(in: text, range: nsRange) {
                if let range = Range(match.range(at: 1), in: text) {
                    var candidate = String(text[range]).lowercased()
                    if candidate.hasPrefix("www.") { candidate = String(candidate.dropFirst(4)) }

                    let labels = candidate.split(separator: ".").map(String.init)
                    guard labels.count >= 2, let first = labels.first, let tld = labels.last else { continue }
                    // Skip CSS selectors (`div.cookie-wall`, `span.promo`), filenames (`ads.js`),
                    // and hyphenated non-TLD tokens (`cookie-wall`)
                    if htmlTagPrefixes.contains(first) && labels.count == 2 { continue }
                    if nonDomainExts.contains(tld) { continue }
                    guard tld.count >= 2, tld.count <= 24, tld.allSatisfy({ $0.isASCII && $0.isLetter }) else {
                        continue
                    }

                    if let normalized = DomainNormalizer.normalizeDomain(candidate),
                       !found.contains(normalized)
                    {
                        found.append(normalized)
                    }
                }
            }
        }
        if found.isEmpty, let fb = fallback {
            let clean = Self.cleanDomain(fb)
            if !clean.isEmpty { found.append(clean) }
        }
        return found
    }

    /// Extracts quoted phrases using double quotes (`"..."`, `“...”`) or whitespace-bounded single
    /// quotes (`'...'`), never misinterpreting contractions like `don't`, `won't`, or `l'articolo`.
    private func extractQuotedPhrases(from text: String) -> [String] {
        var phrases: [String] = []
        let patterns = [
            #"["“]([^"“”]{2,80})["”]"#,
            #"(?:^|[\s(])'([^']{2,80})'(?:$|[\s).,!?;:])"#
        ]
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        for pattern in patterns {
            if let rx = try? NSRegularExpression(pattern: pattern) {
                for match in rx.matches(in: text, range: nsRange) {
                    if let range = Range(match.range(at: 1), in: text) {
                        let phrase = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if phrase.count >= 2, !phrases.contains(phrase) {
                            phrases.append(phrase)
                        }
                    }
                }
            }
        }
        return phrases
    }

    static func cleanDomain(_ raw: String) -> String {
        guard var cleaned = DomainNormalizer.normalizeDomain(raw, stripSchemeAndPath: true) else {
            return ""
        }
        if cleaned.hasPrefix("www.") {
            let stripped = String(cleaned.dropFirst(4))
            if stripped.contains(".") { cleaned = stripped }
        }
        return cleaned
    }

    private func containsAny(_ haystack: String, _ needles: [String]) -> Bool {
        needles.contains { haystack.contains($0) }
    }

    static func escapeRegexText(_ raw: String) -> String {
        var out = ""
        for ch in raw {
            if ".+*?^$()[]{}|\\".contains(ch) { out.append("\\") }
            out.append(ch)
        }
        return out
    }
}

extension String {
    static var noRuleFits: String {
        String(localized: "helper.nothing_fits", defaultValue: "No rule fits. Name the website, or describe what to hide in other words.", bundle: .module)
    }
}
