// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
#if canImport(FoundationModels) && compiler(>=6.2)
import FoundationModels

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
@Generable(description: "What the user wants from an ad blocker.")
struct FMRuleIntent: Sendable {
    var action: FMRuleAction

    @Guide(description: "For blockServer and allowServer: the address to block or allow, copied from the request. Otherwise empty.")
    var server: String

    @Guide(description: "For hideNamedElement: the class or id, copied from the request. Otherwise empty.")
    var elementName: String

    @Guide(description: "For hideText: the word or phrase that marks what to hide, copied from the request. Otherwise empty.")
    var text: String
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
@Generable
enum FMRuleAction: Sendable {
    case blockServer, allowServer, hideCookieBanner, hideNewsletter, hideNamedElement, hideText, unlockScrolling, unclear

    var action: RuleIntent.Action {
        switch self {
        case .blockServer: .blockServer
        case .allowServer: .allowServer
        case .hideCookieBanner: .hideCookieBanner
        case .hideNewsletter: .hideNewsletter
        case .hideNamedElement: .hideNamedElement
        case .hideText: .hideText
        case .unlockScrolling: .unlockScrolling
        case .unclear: .none
        }
    }
}

@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
@Generable(description: "The part of a website that stopped working.")
enum FMBreakageKind: Sendable {
    case payment, signIn, videoOrAudio, pageDoesNotScrollOrReact, somethingElse

    var kind: BreakageKind {
        switch self {
        case .payment: .payment
        case .signIn: .signIn
        case .videoOrAudio: .media
        case .pageDoesNotScrollOrReact: .lockedPage
        case .somethingElse: .other
        }
    }
}

/// Apple's on-device model, never Private Cloud Compute or any network API. It only says what was asked for; the
/// rules come from `RuleIntent` and `HeuristicLocalAIEngine`. Asked for rules, it copied the examples it was given.
@available(iOS 26.0, macOS 26.0, visionOS 26.0, *)
enum FoundationModelsAIEngine {
    static var isSystemModelAvailable: Bool {
        SystemLanguageModel.default.availability == .available
    }

    static func authorRules(for request: NaturalLanguageRuleRequest) async throws -> RuleAuthoringResponse {
        let answer = try await ask("""
        Sort a request to an ad blocker, in any language. Choose the action:
        - blockServer: block a server, tracker or script by its address
        - allowServer: stop blocking an address
        - hideCookieBanner: cookie or consent banners
        - hideNewsletter: newsletter or sign-up pop-ups
        - hideNamedElement: a part of the page given by its class or id
        - hideText: posts, cards or boxes that carry a word, such as Sponsored
        - unlockScrolling: the page does not scroll
        - unclear: anything else, or a request that names nothing in particular
        """, request.prompt, as: FMRuleIntent.self)

        let intent = RuleIntent(
            action: answer.action.action, server: answer.server, elementName: answer.elementName, text: answer.text
        )
        let validated = RuleSuggestionValidator.validateBatch(intent.rules(for: request))
        return RuleAuthoringResponse(
            explanation: String(localized: "helper.by_apple_intelligence", defaultValue: "Apple Intelligence read your request on this device, and Aspis wrote the rules.", bundle: .module),
            suggestions: validated.valid,
            rejectedCount: validated.rejectedCount
        )
    }

    static func diagnoseBreakage(_ request: BreakageDiagnosisRequest) async throws -> BreakageDiagnosisResponse {
        // The usual words are clear without the model.
        let patterns = HeuristicLocalAIEngine()
        guard patterns.breakageKind(of: request.symptom) == .other else { return patterns.diagnoseBreakage(request) }
        let kind = try await ask("""
        Someone describes, in any language, what stopped working on a website. Choose:
        - payment: buying, ordering, the cart or paying
        - signIn: the account, logging in, passwords or a captcha
        - videoOrAudio: films, videos, live streams or music
        - pageDoesNotScrollOrReact: the whole page is frozen or dark, or nothing can be tapped
        - somethingElse: anything else, such as a missing map, picture, menu or comments
        """, request.symptom, as: FMBreakageKind.self)
        return patterns.diagnoseBreakage(request, kind: kind.kind)
    }

    private static func ask<Answer: Generable & Sendable>(
        _ instructions: String, _ prompt: String, as type: Answer.Type
    ) async throws -> Answer {
        try Task.checkCancellation()
        let session = LanguageModelSession(instructions: instructions)
        return try await session.respond(to: prompt, generating: type, options: GenerationOptions(samplingMode: .greedy)).content
    }
}
#endif
