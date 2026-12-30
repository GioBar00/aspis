// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import AspisEngine
import Foundation
import Observation

/// The editor for filter rules of one's own.
@Observable
@MainActor
final class CustomRulesViewModel {
    @ObservationIgnored private let services: AppServices
    private var saved: String { services.settings.configuration.customRulesText }

    init(_ services: AppServices) { self.services = services }

    /// The saved rules, or what was typed since.
    var text: String {
        get { services.settings.rulesDraft?.text(saved: saved) ?? saved }
        set { services.settings.rulesDraft = RulesDraft(newValue, saved: saved) }
    }

    var canSave: Bool { services.settings.rulesDraft != nil }
    var hasDNSShield: Bool { services.features.contains(.dnsShield) }

    func save() {
        guard let draft = services.settings.rulesDraft else { return }
        let rules = draft.rules(saved: saved)
        Task {
            services.settings.rulesDraft = nil
            if await services.settings.save({
                $0.customRulesText = rules
                $0.usesOwnRules = true // Whoever writes rules wants them to work.
            }) {
                await services.rules.build()
            } else {
                text = rules // Nothing that was typed may be lost.
            }
        }
    }

    func discard() { services.settings.rulesDraft = nil }

    // MARK: - The form for one rule

    var form = RuleForm()

    /// At once, without the rest of what is being typed.
    func addRule() {
        guard let rule = form.rule else { return }
        let kind = form.kind
        form = RuleForm()
        form.kind = kind
        Task { await services.ruleHelper.add([rule]) }
    }

    // MARK: - Preview

    /// What the rules in the editor would become.
    struct Preview: Equatable, Sendable {
        var nativeRules = 0, scriptletRules = 0, proceduralRules = 0, dnsDomains = 0, skippedCount = 0
        /// The first lines without effect.
        var problems: [OwnRulesCheck.Problem] = []
        /// What Safari gets.
        var json = Data()
    }

    private(set) var preview = Preview()

    /// Call again after every change of the text, and cancel the call before.
    func updatePreview() async {
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let text = text
        // Not on the main actor, so that typing stays smooth.
        let new = await Task.detached(priority: .userInitiated) { Preview(of: text) }.value
        if !Task.isCancelled { preview = new }
    }
}

private extension CustomRulesViewModel.Preview {
    init(of text: String) {
        self.init()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        // Not as rules of the custom blocker: it leaves out an exception that nothing in it needs, and here each rule counts.
        let parsed = FilterParser().parse(text, listID: ParsedFilterList.ownRulesID, slot: .ads)
        let compiled = SafariRuleCompiler().compile(parsedLists: [parsed])
        let payload = compiled.payloads[.ads]
        nativeRules = payload?.ruleCount ?? 0
        let unknownScriptlets = parsed.unsupportedScriptlets.count
        scriptletRules = compiled.report.scriptletRulesCaptured - unknownScriptlets
        proceduralRules = compiled.report.proceduralCosmeticRulesCaptured
        dnsDomains = compiled.report.dnsDomainsExtracted
        skippedCount = compiled.report.skippedRuleCounts.values.reduce(0, +) + unknownScriptlets
        json = nativeRules > 0 ? payload?.jsonData ?? Data() : Data()
        if skippedCount > 0 { problems = Array(OwnRulesCheck.problems(in: text).prefix(5)) }
    }
}
