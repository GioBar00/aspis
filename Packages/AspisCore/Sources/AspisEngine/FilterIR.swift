// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@_exported import AspisRuleSlots
import Foundation

/// WebKit-compatible resource types mapped from uBlock Origin / ABP network modifiers.
public enum ResourceType: String, CaseIterable, Codable, Sendable, Hashable {
    case document = "document"
    case image = "image"
    case styleSheet = "style-sheet"
    case script = "script"
    case font = "font"
    /// Any of fetch, websocket, ping and other. Only a rule without a type of its own uses it.
    case raw = "raw"
    case svgDocument = "svg-document"
    case media = "media"
    case popup = "popup"
    case ping = "ping"
    case fetch = "fetch"
    case websocket = "websocket"
    case other = "other"
}

/// First-party vs third-party request origin constraint.
public enum LoadType: String, Codable, Sendable, Hashable {
    case firstParty = "first-party"
    case thirdParty = "third-party"
}

/// WebKit Content Blocker `load-context` constraint separating top-level navigation from child frames.
public enum LoadContext: String, Codable, Sendable, Hashable {
    case topFrame = "top-frame"
    case childFrame = "child-frame"
}

/// The `name.*` entity domains of a rule's domain list (`google.*`, `~amazon.*`).
public struct EntityConstraints: Equatable, Sendable, Hashable {
    public var include: [EntityDomain] = []
    public var exclude: [EntityDomain] = []
    /// The domain list also held a regex or malformed entry that is neither a domain nor an entity.
    public var hasOtherUnsupportedInclude: Bool = false
    public var hasOtherUnsupportedExclude: Bool = false

    public static let none = EntityConstraints()

    var matchKey: String {
        (include.map(\.name).sorted().map { $0 + ".*" } + exclude.map(\.name).sorted().map { "~" + $0 + ".*" })
            .joined(separator: "|")
            + (hasOtherUnsupportedInclude ? "|?" : "") + (hasOtherUnsupportedExclude ? "|~?" : "")
    }
}

/// The domain list of a rule: `google.*,~mail.google.com` before `##`, or the value of `$domain=`.
public struct DomainConstraints: Equatable, Sendable, Hashable {
    public var include: [String] = []
    public var exclude: [String] = []
    public var entities: EntityConstraints = .none
    /// Websites by a regular expression. One that a rule excludes counts as `hasOtherUnsupportedExclude`.
    public var patterns: [DomainPattern] = []
    /// `example.com>>`: the frames inside pages of this website or entity, whatever they show. Only Aspis: Extra can tell.
    public var framesWithin: [String] = []
}

/// Domain-list facts shared by every rule type.
public protocol DomainScopedRule {
    var domains: DomainConstraints { get }
}

extension DomainScopedRule {
    public var includeDomains: [String] { domains.include }
    public var excludeDomains: [String] { domains.exclude }
    public var entities: EntityConstraints { domains.entities }

    /// The list had an entry that is no plain domain. Code that cannot apply entities treats them as unsupported.
    public var hasUnsupportedIncludeDomains: Bool {
        !entities.include.isEmpty || entities.hasOtherUnsupportedInclude || !domains.patterns.isEmpty || !domains.framesWithin.isEmpty
    }

    public var hasUnsupportedExcludeDomains: Bool {
        !entities.exclude.isEmpty || entities.hasOtherUnsupportedExclude
    }

    /// The included domains, with each entity under the common suffixes.
    var expandedIncludeDomains: [String] { includeDomains + entities.include.flatMap(\.expandedDomains) }

    /// The domain list as the keys of Aspis: Extra, which are written as in the filter lists.
    var includeKeys: [String] {
        includeDomains + entities.include.map { $0.name + ".*" } + domains.patterns.map(\.key) + domains.framesWithin.map { $0 + ">>" }
    }
    var excludeKeys: [String] { excludeDomains + entities.exclude.map { $0.name + ".*" } }

    /// True when Aspis: Extra, which knows all of `includeKeys` and `excludeKeys`, would still apply the rule on more websites.
    var widensInExtension: Bool {
        entities.hasOtherUnsupportedExclude || (hasUnsupportedIncludeDomains && includeKeys.isEmpty)
    }

    /// True when omitting unrepresentable domain constraints would widen this rule's scope.
    public var hasUnsafeDomainWidening: Bool {
        hasUnsupportedExcludeDomains || (hasUnsupportedIncludeDomains && includeDomains.isEmpty)
    }

    /// Like `hasUnsafeDomainWidening`, for Safari's rules, which can also be about entities and patterns.
    var widensInSafari: Bool {
        entities.hasOtherUnsupportedExclude
            || (hasUnsupportedIncludeDomains && includeDomains.isEmpty && entities.include.isEmpty && domains.patterns.isEmpty)
    }
}

/// A parsed uBO/ABP network rule (block, exception `@@`, `$important`, or `$badfilter`).
public struct NetworkRule: Equatable, Sendable, Hashable, DomainScopedRule {
    public let raw: String
    public let pattern: String
    public var isException: Bool = false
    public var isImportant: Bool = false
    public var isBadFilter: Bool = false
    public var isRegex: Bool = false
    public var matchCase: Bool = false
    public var resourceTypes: Set<ResourceType> = []
    public var excludedResourceTypes: Set<ResourceType> = []
    public var isDocumentRule: Bool = false
    public var isSubdocumentRule: Bool = false
    public var isExcludedDocumentRule: Bool = false
    public var isExcludedSubdocumentRule: Bool = false
    public var loadType: LoadType?
    public var hasConflictingLoadType: Bool = false
    public var domains = DomainConstraints()
    public var advancedModifiers: [String] = []
    /// `$all`: every type, pages and popups included, even for a pattern that is not a whole host.
    public var matchesAllTypes: Bool = false
    public let slot: ContentBlockerSlot

    /// `@@…$document`: the rule turns blocking off on the pages it matches.
    var isPageException: Bool { isException && isDocumentRule && !isExcludedDocumentRule }

    /// The domain of a `||domain^` rule that has no conditions, whatever it does there.
    var unconditionalDomain: String? {
        guard !isRegex, resourceTypes.isEmpty, excludedResourceTypes.isEmpty, !isSubdocumentRule,
              !isExcludedDocumentRule, !isExcludedSubdocumentRule, loadType == nil,
              domains == DomainConstraints(), advancedModifiers.isEmpty
        else { return nil }
        return WebKitRegexTranslator.extractPureDomain(from: pattern)
    }

    /// The sites (with their subdomains) whose pages an `@@…$generichide` / `$specifichide` / `$elemhide`
    /// rule applies to: `@@||host^`, `@@||name.*^` (the entity under common suffixes), or a rule without
    /// a pattern limited by `$domain=`. `nil` for any other form, which cannot be told apart by site.
    public var cosmeticFilteringHosts: [String]? {
        guard excludeDomains.isEmpty, !hasUnsupportedExcludeDomains, loadType == nil, !hasConflictingLoadType,
              !isRegex
        else { return nil }
        let pattern = pattern.lowercased()
        let hasDomainList = !includeDomains.isEmpty || hasUnsupportedIncludeDomains
        if pattern.isEmpty || pattern == "*" {
            guard hasDomainList, !entities.hasOtherUnsupportedInclude else { return nil }
            return expandedIncludeDomains
        }
        guard !hasDomainList, pattern.hasPrefix("||") else { return nil }
        var body = pattern.dropFirst(2)
        if body.hasSuffix("^") { body = body.dropLast() }
        if body.hasSuffix(".*") {
            return EntityDomain(token: String(body)).map(\.expandedDomains)
        }
        return WebKitRegexTranslator.extractPureDomain(from: pattern).map { [$0] }
    }

    /// Canonical key used to match `$badfilter` rules against the exact rules they cancel.
    /// Includes normalized pattern case, document/subdocument flags, and canonicalized advanced
    /// modifiers so e.g. `||x^$removeparam=id,badfilter` never cancels `||x^`.
    public var badFilterMatchKey: String {
        let normalizedPattern = matchCase ? pattern : pattern.lowercased()
        let sortedTypes = resourceTypes.map(\.rawValue).sorted().joined(separator: ",")
        let sortedExcluded = excludedResourceTypes.map(\.rawValue).sorted().joined(separator: ",")
        let sortedInc = includeDomains.sorted().joined(separator: "|")
        let sortedExc = excludeDomains.sorted().joined(separator: "|")
        let sortedAdvanced = advancedModifiers
            .map { Self.canonicalizeModifier($0) }
            .sorted()
            .joined(separator: ",")
        return [
            isException ? "@@" : "",
            matchesAllTypes ? "all" : "",
            normalizedPattern,
            sortedTypes,
            sortedExcluded,
            isDocumentRule ? "doc" : "",
            isSubdocumentRule ? "subdoc" : "",
            isExcludedDocumentRule ? "~doc" : "",
            isExcludedSubdocumentRule ? "~subdoc" : "",
            loadType?.rawValue ?? "",
            sortedInc,
            sortedExc,
            matchCase ? "mc" : "",
            sortedAdvanced,
            entities.matchKey,
            (domains.patterns.map(\.key) + domains.framesWithin).sorted().joined(separator: "|")
        ].joined(separator: "\u{1F}")
    }

    /// What an `@@…$generichide`, `$specifichide` or `$elemhide` rule turns off on the pages it matches,
    /// or `nil` for any other rule. These options stay in `advancedModifiers`, so the rule is never
    /// mistaken for a network exception.
    public var cosmeticFilteringException: CosmeticFilteringException? {
        guard isException, !isBadFilter, !advancedModifiers.isEmpty,
              resourceTypes.isEmpty, excludedResourceTypes.isEmpty,
              !isDocumentRule, !isSubdocumentRule, !isExcludedDocumentRule, !isExcludedSubdocumentRule
        else { return nil }
        var generic = false
        var specific = false
        for modifier in advancedModifiers {
            switch modifier.trimmingCharacters(in: .whitespaces).lowercased() {
            case "generichide", "ghide": generic = true
            case "specifichide", "shide": specific = true
            case "elemhide", "ehide": generic = true; specific = true
            default: return nil
            }
        }
        return CosmeticFilteringException(generic: generic, specific: specific)
    }

    private static func canonicalizeModifier(_ modifier: String) -> String {
        let trimmed = modifier.trimmingCharacters(in: .whitespaces)
        if let eq = trimmed.firstIndex(of: "=") {
            let name = trimmed[..<eq].lowercased()
            let value = trimmed[trimmed.index(after: eq)...]
            return "\(name)=\(value)"
        }
        switch trimmed.lowercased() {
        case "ghide": return "generichide"
        case "shide": return "specifichide"
        case "ehide": return "elemhide"
        case let name: return name
        }
    }
}

/// The cosmetic filtering an `@@…$generichide` / `$specifichide` / `$elemhide` rule turns off.
public struct CosmeticFilteringException: Equatable, Sendable, Hashable {
    /// Rules without a domain (`##.ad`).
    public let generic: Bool
    /// Rules for named sites (`example.com##.ad`).
    public let specific: Bool
}

/// Declarative CSS cosmetic hiding rule (`##selector`, `#@#selector`).
public struct CosmeticRule: Equatable, Sendable, Hashable, DomainScopedRule {
    public let raw: String
    public let selector: String
    public var isException: Bool = false
    public var domains = DomainConstraints()
    public let slot: ContentBlockerSlot
}

/// Procedural cosmetic rule (`:has-text()`, `:upward()`, `:remove()`, `:style()`, etc.).
public struct ProceduralCosmeticRule: Equatable, Sendable, Hashable, DomainScopedRule {
    public let raw: String
    public let selector: String
    public let isException: Bool
    public let domains: DomainConstraints
}

/// uBlock Origin scriptlet rule (`domain##+js(name, arg1, arg2)`).
public struct ScriptletRule: Equatable, Sendable, Hashable, DomainScopedRule {
    public let raw: String
    public let name: String
    public let arguments: [String]
    public let isException: Bool
    public let domains: DomainConstraints
}

/// Hosts-file or domain-list block entry (`0.0.0.0 tracker.example`, `tracker.example`).
/// It becomes a rule for Safari's content blockers and a name for the DNS Shield.
public struct HostRule: Equatable, Sendable, Hashable {
    public let domain: String
    public let slot: ContentBlockerSlot
}

/// Why a rule is not in Safari's content blockers.
public enum SkipReason: String, Codable, Sendable, Hashable {
    case htmlFilter
    case unsupportedModifier
    case unsupportedRegex
    case nonASCIIDomainOrPattern
    case invalidSelector
    /// Hides whatever happens to be at one place of the page.
    case positionOnly
    case mixedDomainConstraints
    case unsupportedDomainConstraint
    case unsupportedExtendedSyntax
    case emptyPattern
    case cancelledByBadFilter
    case slotRuleLimitExceeded
}

public struct SkippedRule: Equatable, Sendable, Hashable {
    public let raw: String
    public let reason: SkipReason
}

/// Complete typed IR produced by `FilterParser` for a single filter list or custom rule block.
public struct ParsedFilterList: Sendable {
    /// The `listID` of the rules someone wrote in Aspis.
    public static let ownRulesID = "user-custom-rules"

    public let listID: String
    public let slot: ContentBlockerSlot
    public internal(set) var networkRules: [NetworkRule] = []
    public internal(set) var cosmeticRules: [CosmeticRule] = []
    public internal(set) var proceduralRules: [ProceduralCosmeticRule] = []
    public internal(set) var scriptletRules: [ScriptletRule] = []
    public internal(set) var hostRules: [HostRule] = []
    public internal(set) var skippedRules: [SkippedRule] = []
}
