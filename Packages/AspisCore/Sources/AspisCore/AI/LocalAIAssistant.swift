// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisModel
import Foundation

/// High-level Layer 4 on-device Rule Helper & Local AI coordinator.
///
/// Prefers Apple's on-device `FoundationModels` (`SystemLanguageModel`) only when explicitly
/// opted in (`preferFoundationModels == true`) and available, surfacing any generation errors
/// cleanly instead of silently swallowing them, never suppressing `CancellationError`, and
/// falling back transparently to `HeuristicLocalAIEngine` when allowed.
public struct LocalAIAssistant: Sendable {
    private let heuristicEngine = HeuristicLocalAIEngine()

    public init() {}

    public func activeEngineKind(for settings: AISettings) -> AIInferenceEngineKind {
        #if canImport(FoundationModels) && compiler(>=6.2)
        if settings.preferFoundationModels,
           #available(iOS 26.0, macOS 26.0, visionOS 26.0, *),
           FoundationModelsAIEngine.isSystemModelAvailable
        {
            return .foundationModels
        }
        #endif
        return .localHeuristic
    }

    public func generateRules(
        from request: NaturalLanguageRuleRequest,
        settings: AISettings = AISettings()
    ) async -> RuleAuthoringResponse {
        guard settings.isEnabled else {
            return RuleAuthoringResponse(explanation: Self.helperOff, suggestions: [], rejectedCount: 0)
        }

        var modelNote: String?

        #if canImport(FoundationModels) && compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *), activeEngineKind(for: settings) == .foundationModels {
            do {
                let answer = try await FoundationModelsAIEngine.authorRules(for: request)
                if !answer.suggestions.isEmpty { return answer }
                modelNote = .noRuleFits
            } catch {
                AspisLog.ai.error("Apple Intelligence did not answer: \(error)")
                modelNote = Self.modelDidNotAnswer
            }
        }
        #endif

        guard settings.allowHeuristicFallback else {
            return RuleAuthoringResponse(explanation: modelNote ?? Self.modelUnavailable, suggestions: [], rejectedCount: 0)
        }

        let patterns = heuristicEngine.authorRules(for: request)
        guard modelNote != nil, !patterns.suggestions.isEmpty else { return patterns }
        return RuleAuthoringResponse(
            explanation: String(localized: "helper.patterns_instead", defaultValue: "Apple Intelligence found no rule. These come from the built-in patterns.", bundle: .module),
            suggestions: patterns.suggestions,
            rejectedCount: patterns.rejectedCount
        )
    }

    private static var helperOff: String { String(localized: "helper.off", defaultValue: "The Rule Helper is off. You can switch it on in Settings.", bundle: .module) }
    private static var modelDidNotAnswer: String { String(localized: "helper.no_answer", defaultValue: "Apple Intelligence did not answer. Try again later.", bundle: .module) }
    private static var modelUnavailable: String {
        String(localized: "helper.unavailable", defaultValue: "Apple Intelligence is not available. Switch on “Use Built-in Patterns” in Settings.", bundle: .module)
    }

    /// Always the built-in patterns: only Aspis: Extra asks, and an extension has no memory for a language model.
    public func classifyElements(
        _ candidates: [DOMElementCandidate],
        hostname: String,
        settings: AISettings = AISettings()
    ) async -> DOMClassificationBatchResponse {
        guard settings.isEnabled, settings.allowHeuristicFallback else {
            return DOMClassificationBatchResponse(results: [])
        }
        return heuristicEngine.classifyElements(candidates, hostname: hostname)
    }

    public func diagnoseBreakage(
        _ request: BreakageDiagnosisRequest,
        settings: AISettings = AISettings()
    ) async -> BreakageDiagnosisResponse {
        guard settings.isEnabled else {
            return Self.noDiagnosis(Self.helperOff)
        }

        var modelNote: String?

        #if canImport(FoundationModels) && compiler(>=6.2)
        if #available(iOS 26.0, macOS 26.0, visionOS 26.0, *), activeEngineKind(for: settings) == .foundationModels {
            do {
                return try await FoundationModelsAIEngine.diagnoseBreakage(request)
            } catch {
                AspisLog.ai.error("Apple Intelligence did not answer: \(error)")
                modelNote = Self.modelDidNotAnswer
            }
        }
        #endif

        guard settings.allowHeuristicFallback else {
            return Self.noDiagnosis(modelNote ?? Self.modelUnavailable)
        }
        return heuristicEngine.diagnoseBreakage(request)
    }

    private static func noDiagnosis(_ explanation: String) -> BreakageDiagnosisResponse {
        BreakageDiagnosisResponse(
            likelyCause: String(localized: "breakage.no_suggestion", defaultValue: "No suggestion", bundle: .module),
            explanation: explanation,
            suggestedExceptions: []
        )
    }
}
