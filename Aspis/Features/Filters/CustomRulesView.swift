// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// The editor for filter rules of one's own.
struct CustomRulesView: View {
    @State private var model: CustomRulesViewModel
    @FocusState private var isEditing: Bool
    @State private var isAskingToDiscard = false

    init(services: AppServices) { _model = State(initialValue: CustomRulesViewModel(services)) }

    /// Where the system's text editor starts its text.
    private static let editorInsets: EdgeInsets = {
        #if os(macOS)
        EdgeInsets(top: 0, leading: 5, bottom: 0, trailing: 0)
        #else
        EdgeInsets(top: 8, leading: 5, bottom: 0, trailing: 0)
        #endif
    }()

    var body: some View {
        Form {
            Section {
                TextEditor(text: $model.text)
                    .font(.system(.footnote, design: .monospaced))
                    #if os(macOS)
                    .scrollContentBackground(.hidden) // Otherwise a white box inside the form's box.
                    .frame(minHeight: 260)
                    #else
                    .frame(minHeight: 220)
                    #endif
                    .overlay(alignment: .topLeading) {
                        if model.text.isEmpty {
                            Text(verbatim: "||ads.example.com^")
                                .font(.system(.footnote, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .padding(Self.editorInsets)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .focused($isEditing)
                    .accessibilityLabel(.rulesEditorLabel)
                if model.canSave {
                    Button(.rulesDiscard, role: .destructive) { isAskingToDiscard = true }
                        .confirmationDialog(.rulesDiscardQuestion, isPresented: $isAskingToDiscard, titleVisibility: .visible) {
                            Button(.rulesDiscard, role: .destructive) {
                                isEditing = false
                                model.discard()
                            }
                        }
                }
            } footer: {
                Text(.rulesEditorHelp)
            }

            Section(.rulesPreview) {
                NumberTiles(numbers: numbers)
            }
            Section {
                if model.preview.skippedCount > 0 {
                    Notice(.rulesUnsupported(model.preview.skippedCount))
                }
                DisclosureGroup(.rulesJson) {
                    ScrollView(.horizontal) {
                        Text(model.preview.sampleJSON)
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                    }
                    .frame(maxHeight: 220)
                }
            }
        }
        .subpageTitle(.rulesTitle)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(.commonSave) {
                    isEditing = false
                    model.save()
                }
                .keyboardShortcut("s")
                .disabled(!model.canSave)
            }
        }
        .task(id: model.text) { await model.updatePreview() }
    }

    private var numbers: [NumberTiles.Number] {
        let preview = model.preview
        var numbers: [NumberTiles.Number] = [
            .init(title: .rulesSafari, value: preview.nativeRules.formatted()),
            .init(title: .rulesScriptlets, value: preview.scriptletRules.formatted()),
            .init(title: .rulesProcedural, value: preview.proceduralRules.formatted()),
        ]
        if model.hasDNSShield { numbers.append(.init(title: .rulesDns, value: preview.dnsDomains.formatted())) }
        return numbers
    }
}
