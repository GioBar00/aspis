// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// Suggests a small exception for a website that does not work with Aspis.
struct BreakageAdvisorView: View {
    @State private var model: BreakageAdvisorViewModel

    init(services: AppServices) { _model = State(initialValue: BreakageAdvisorViewModel(services)) }

    var body: some View {
        Form {
            if model.suggestions.isHelperOn {
                inputSection
                if let diagnosis = model.diagnosis { resultSection(diagnosis) }
            }
            RuleHelperStatusSection(model: model.suggestions)
        }
        .subpageTitle(.breakageTitle)
    }

    private var inputSection: some View {
        Section {
            TextField(.breakageWebsite, text: $model.website, prompt: Text(verbatim: "shop.example.com"))
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                #endif
                .autocorrectionDisabled()
                .labelAboveOnMac(.breakageWebsite)
            TextField(.breakageSymptom, text: $model.symptom, prompt: Text(.breakageSymptomPrompt), axis: .vertical)
                .lineLimit(2...4)
                .labelAboveOnMac(.breakageSymptom)
            ExampleTexts(
                examples: [.breakageExamplePayment, .breakageExampleLogin, .breakageExampleScroll, .breakageExampleVideo],
                text: $model.symptom
            )
            WhileBusy(isBusy: model.isWorking) { isShown in
                Button(action: model.suggest) {
                    RowButtonLabel(title: isShown ? .breakageWorking : .breakageSuggest, systemImage: "wrench.and.screwdriver")
                }
                .prominentOnMac()
                .disabled(isShown || !model.canSuggest)
            }
        } header: {
            Text(.breakageQuestion)
        } footer: {
            if model.recentlyBlocked > 0 {
                Text(.breakageRecentLookups(model.recentlyBlocked))
            }
        }
    }

    private func resultSection(_ diagnosis: BreakageDiagnosisResponse) -> some View {
        Section(.breakageResult) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(diagnosis.likelyCause)
                    .font(.headline)
                Text(diagnosis.explanation)
                    .foregroundStyle(.secondary)
            }
            RuleSuggestions(model: model.suggestions, suggestions: diagnosis.suggestedExceptions)
        }
    }
}
