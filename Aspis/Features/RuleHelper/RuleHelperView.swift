// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// Turns a description into filter rules.
struct RuleHelperView: View {
    @State private var model: RuleHelperViewModel

    init(services: AppServices) { _model = State(initialValue: RuleHelperViewModel(services)) }

    var body: some View {
        Form {
            if model.suggestions.isHelperOn {
                inputSection
                if let response = model.response { resultSection(response) }
            }
            RuleHelperStatusSection(model: model.suggestions)
        }
        .subpageTitle(.helperTitle)
    }

    private var inputSection: some View {
        Section {
            TextField(.helperRequest, text: $model.request, prompt: Text(.helperRequestPrompt), axis: .vertical)
                .lineLimit(2...5)
                .labelAboveOnMac(.helperRequest)
            ExampleTexts(
                examples: [.helperExampleCookies, .helperExampleSponsored, .helperExampleNewsletter, .helperExampleScroll],
                text: $model.request
            )
            TextField(.helperWebsite, text: $model.website, prompt: Text(verbatim: "news.example.com"))
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                #endif
                .autocorrectionDisabled()
                .labelAboveOnMac(.helperWebsite)
            WhileBusy(isBusy: model.isWorking) { isShown in
                Button(action: model.suggest) {
                    RowButtonLabel(title: isShown ? .helperWorking : .helperSuggest, systemImage: "wand.and.stars")
                }
                .prominentOnMac()
                .disabled(isShown || !model.canSuggest)
            }
        } header: {
            Text(.helperQuestion)
        } footer: {
            Text(.helperLanguages)
        }
    }

    private func resultSection(_ response: RuleAuthoringResponse) -> some View {
        Section {
            if !response.explanation.isEmpty {
                Text(response.explanation)
                    .foregroundStyle(.secondary)
            }
            RuleSuggestions(model: model.suggestions, suggestions: response.suggestions)
        } header: {
            Text(.helperResult)
        } footer: {
            if !response.suggestions.isEmpty {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(.helperResultCheck)
                    if response.rejectedCount > 0 {
                        Text(.helperResultUnsafe(response.rejectedCount))
                    }
                }
            }
        }
    }
}
