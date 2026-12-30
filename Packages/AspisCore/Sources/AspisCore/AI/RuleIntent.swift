// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisEngine
import Foundation

/// What someone asked the Rule Helper for. Apple's on-device model only fills this in, because it is too small to
/// write filter syntax: Aspis writes the rules, and uses a name only if it was in the request.
struct RuleIntent: Equatable, Sendable {
    enum Action: Equatable, Sendable {
        case blockServer, allowServer, hideCookieBanner, hideNewsletter, hideNamedElement, hideText, unlockScrolling, none
    }

    var action: Action
    var server = ""
    var elementName = ""
    var text = ""

    /// Rules for the parser, each with an explanation. Empty when the request does not say enough.
    func rules(for request: NaturalLanguageRuleRequest) -> [(String, String)] {
        let prompt = request.prompt.lowercased()
        let named = HeuristicLocalAIEngine.extractDomains(from: request.prompt, fallback: nil)
        let given = request.defaultDomain.flatMap(DomainNormalizer.website) ?? ""

        switch action {
        case .blockServer, .allowServer:
            let wanted = DomainNormalizer.website(from: server) ?? ""
            guard let target = named.first(where: { $0 == wanted }) ?? (named.count == 1 ? named.first : nil) else { return [] }
            let site = named.first { $0 != target } ?? (given == target ? "" : given)
            var options: [String] = []
            if HelperVocabulary.script.isIn(prompt) { options.append("script") }
            if HelperVocabulary.image.isIn(prompt) { options.append("image") }
            if !site.isEmpty { options.append("domain=\(site)") }
            let rule = "||\(target)^" + (options.isEmpty ? "" : "$" + options.joined(separator: ","))
            let blocks = site.isEmpty ? String(localized: "rule.blocks", defaultValue: "Blocks \(target)", bundle: .module) : String(localized: "rule.blocks_on", defaultValue: "Blocks \(target) on \(site)", bundle: .module)
            let allows = site.isEmpty ? String(localized: "rule.allows", defaultValue: "Allows \(target)", bundle: .module) : String(localized: "rule.allows_on", defaultValue: "Allows \(target) on \(site)", bundle: .module)
            return action == .blockServer
                ? [(rule, blocks)]
                : [("@@" + rule, allows)]

        case .hideCookieBanner, .hideNewsletter, .hideNamedElement, .hideText, .unlockScrolling:
            guard let site = named.first ?? (given.isEmpty ? nil : given) else { return [] }
            return hidingRules(on: site, prompt: prompt)

        case .none:
            return []
        }
    }

    private func hidingRules(on site: String, prompt: String) -> [(String, String)] {
        switch action {
        case .hideCookieBanner:
            return HeuristicLocalAIEngine.cookieBannerRules(on: site)
        case .hideNewsletter:
            return HeuristicLocalAIEngine.newsletterRules(on: site)
        case .hideNamedElement:
            let name = elementName.trimmingCharacters(in: CharacterSet(charactersIn: ".# \"'"))
            guard let first = name.first, first.isLetter || first == "_", prompt.contains(name.lowercased()),
                  name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
            else { return [] }
            let isID = ["#\(name)", "id \(name)", "id=\(name)", "id=\"\(name)"].contains { prompt.contains($0.lowercased()) }
            return [("\(site)##\(isID ? "#" : ".")\(name)", String(localized: "rule.hides_on", defaultValue: "Hides \(name) on \(site)", bundle: .module))]
        case .hideText:
            let needle = text.trimmingCharacters(in: CharacterSet(charactersIn: " \"'“”"))
            guard needle.count >= 2, prompt.contains(needle.lowercased()) else { return [] }
            return HeuristicLocalAIEngine.labelledCardRules(on: site, label: needle)
        case .unlockScrolling:
            return [("\(site)##+js(preserve-scrolling)", String(localized: "rule.scrolls_again", defaultValue: "Makes \(site) scroll again", bundle: .module))]
        case .blockServer, .allowServer, .none:
            return []
        }
    }
}

/// The usual reasons why a website stops working while ads are blocked.
enum BreakageKind: Equatable, Sendable {
    case payment, signIn, media, lockedPage, other
}
