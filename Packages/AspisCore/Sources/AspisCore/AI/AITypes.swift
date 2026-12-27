// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@_exported import AspisModel
import Foundation

/// Verified compilation layer for a validated uBlock Origin rule suggestion.
public enum RuleTargetLayer: Codable, Equatable, Sendable, Hashable {
    case safariNative
    case webExtensionProcedural
    case webExtensionScriptlet
    case dnsDomain
    case invalid(String)

    public var isValid: Bool {
        if case .invalid = self { return false }
        return true
    }
}

/// A single rule suggestion that has passed `AspisEngine`'s parser/compiler validation gate.
public struct ValidatedRuleSuggestion: Codable, Equatable, Sendable, Identifiable, Hashable {
    public var id: String { rule }
    public let rule: String
    public let layer: RuleTargetLayer
    public let rationale: String

    public var isValid: Bool { layer.isValid }
}

/// Natural-language rule authoring request (supports English and Italian).
public struct NaturalLanguageRuleRequest: Equatable, Sendable {
    public let prompt: String
    public let defaultDomain: String?

    public init(prompt: String, defaultDomain: String? = nil) {
        self.prompt = prompt
        self.defaultDomain = defaultDomain
    }

    /// The website the rules are for: the first one the description names, or else `defaultDomain`.
    public var website: String? { HeuristicLocalAIEngine.extractDomains(from: prompt, fallback: defaultDomain).first }
}

public struct RuleAuthoringResponse: Equatable, Sendable {
    /// Empty when the suggestions speak for themselves.
    public let explanation: String
    public let suggestions: [ValidatedRuleSuggestion]
    public let rejectedCount: Int
}

/// Privacy-minimal local DOM metadata sent from Safari Web Extension Smart Scan (never leaves device).
public struct DOMElementCandidate: Codable, Equatable, Sendable, Identifiable, Hashable {
    public var id: String { selector }
    public let selector: String
    public let tagName: String
    public let idAttr: String
    public let classNames: [String]
    public let textSnippet: String
    public let ariaRole: String
    public let isFixedOrSticky: Bool
    public let zIndex: Int
    public let viewportCoveragePercent: Int

    public init(
        selector: String,
        tagName: String,
        idAttr: String = "",
        classNames: [String] = [],
        textSnippet: String = "",
        ariaRole: String = "",
        isFixedOrSticky: Bool = false,
        zIndex: Int = 0,
        viewportCoveragePercent: Int = 0
    ) {
        self.selector = selector
        self.tagName = tagName
        self.idAttr = idAttr
        self.classNames = classNames
        self.textSnippet = String(textSnippet.prefix(240))
        self.ariaRole = ariaRole
        self.isFixedOrSticky = isFixedOrSticky
        self.zIndex = zIndex
        self.viewportCoveragePercent = viewportCoveragePercent
    }
}

public enum DOMAnnoyanceCategory: String, Codable, Equatable, Sendable, CaseIterable {
    case adOrSponsored
    case cookieOrConsentWall
    case newsletterOrPromoModal
    case antiAdblockOverlay
    case stickyAnnoyance
    case legitimateContent

    /// Empty for what stays on the page.
    public var title: String {
        switch self {
        case .adOrSponsored: String(localized: "scan.ad", defaultValue: "Ad", bundle: .module)
        case .cookieOrConsentWall: String(localized: "scan.cookies", defaultValue: "Cookie Banner", bundle: .module)
        case .newsletterOrPromoModal: String(localized: "scan.newsletter", defaultValue: "Newsletter Pop-up", bundle: .module)
        case .antiAdblockOverlay: String(localized: "scan.ad_blocker", defaultValue: "Ad Blocker Notice", bundle: .module)
        case .stickyAnnoyance: String(localized: "scan.cover", defaultValue: "Covers the Page", bundle: .module)
        case .legitimateContent: ""
        }
    }

    public var isAnnoyance: Bool {
        self != .legitimateContent
    }
}

public struct DOMClassificationResult: Codable, Equatable, Sendable, Identifiable {
    public var id: String { candidate.selector }
    public let candidate: DOMElementCandidate
    public let category: DOMAnnoyanceCategory
    public let confidence: Double
    public let rationale: String
    public let suggestedRule: ValidatedRuleSuggestion?
}

public struct DOMClassificationBatchResponse: Equatable, Sendable {
    public let results: [DOMClassificationResult]

    public var actionableFindings: [DOMClassificationResult] {
        results.filter { $0.category.isAnnoyance && $0.suggestedRule?.isValid == true }
    }
}

/// Request to diagnose why a website broke and propose minimal targeted exception rules.
public struct BreakageDiagnosisRequest: Equatable, Sendable {
    public let domain: String
    public let symptom: String
    public let recentCustomRules: [String]
    public let recentBlockedDNSDomains: [String]

    public init(
        domain: String,
        symptom: String,
        recentCustomRules: [String] = [],
        recentBlockedDNSDomains: [String] = []
    ) {
        self.domain = domain
        self.symptom = symptom
        self.recentCustomRules = recentCustomRules
        self.recentBlockedDNSDomains = recentBlockedDNSDomains
    }
}

public struct BreakageDiagnosisResponse: Equatable, Sendable {
    public let likelyCause: String
    public let explanation: String
    public let suggestedExceptions: [ValidatedRuleSuggestion]
}
