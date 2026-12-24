// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// Rules the on-device helper suggests, each with a button to add it.
struct RuleSuggestions: View {
    let model: RuleSuggestionsViewModel
    let suggestions: [ValidatedRuleSuggestion]

    var body: some View {
        let rules = model.ownRules
        ForEach(suggestions) { suggestion in
            VStack(alignment: .leading, spacing: Space.s) {
                HStack {
                    Text(suggestion.rule)
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                    Spacer()
                    Button(rules.contains(suggestion.rule) ? .helperAdded : .commonAdd) { model.add([suggestion]) }
                    .buttonStyle(.bordered)
                    #if os(macOS)
                    .controlSize(.small)
                    #endif
                    .disabled(rules.contains(suggestion.rule))
                }
                if !suggestion.rationale.isEmpty {
                    Text(suggestion.rationale)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        if suggestions.count > 1 {
            Button(.helperAddAll, systemImage: "checkmark") { model.add(suggestions) }
        }
    }
}

/// Says that the helper is off, with a button to switch it on, or which engine it uses.
struct RuleHelperStatusSection: View {
    let model: RuleSuggestionsViewModel

    var body: some View {
        Section {
            if model.isHelperOn {
                LabeledContent(.helperEngine, value: model.engine)
            } else {
                Button(.helperTurnOn, systemImage: "wand.and.stars") { model.turnHelperOn() }
            }
        } footer: {
            Text(.helperPrivate)
        }
    }
}

/// Example texts that fill a field.
struct ExampleTexts: View {
    let examples: [LocalizedStringResource]
    @Binding var text: String

    var body: some View {
        FlowLayout(spacing: Space.s) {
            ForEach(examples, id: \.key) { example in
                Button {
                    text = String(localized: example)
                } label: {
                    Text(example)
                        .multilineTextAlignment(.leading)
                }
                .buttonStyle(.bordered)
                #if os(macOS)
                .controlSize(.small)
                #endif
            }
        }
        .padding(.vertical, 2)
    }
}

/// The label of a button that has a row of its own. iOS 18 keeps the title black while the button is disabled.
struct RowButtonLabel: View {
    let title: LocalizedStringResource
    let systemImage: String
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Label(title, systemImage: systemImage)
            #if os(iOS)
            .foregroundStyle(isEnabled ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            #endif
    }
}
