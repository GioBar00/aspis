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
            RuleFormSection(model: model)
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
                        .tint(.destructive)
                        .confirmationDialog(.rulesDiscardQuestion, isPresented: $isAskingToDiscard, titleVisibility: .visible) {
                            Button(.rulesDiscard, role: .destructive) {
                                isEditing = false
                                model.discard()
                            }
                        }
                }
                if model.preview.skippedCount > 0 {
                    Notice(.rulesUnsupported(model.preview.skippedCount))
                    ForEach(model.preview.problems) { problem in
                        Text(.rulesProblem(problem.line, problem.rule))
                            .font(.footnote.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
            } header: {
                Text(.rulesEditorTitle)
            } footer: {
                Text(.rulesEditorHelp)
            }

            Section(.rulesPreview) {
                NumberTiles(numbers: numbers)
            }
            Section {
                NavigationLink {
                    SafariRulesView(json: model.preview.json)
                } label: {
                    Label(.rulesJson, systemImage: "curlybraces").labelStyle(.themed)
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

/// Makes a rule from a few fields and adds it at once.
private struct RuleFormSection: View {
    @Bindable var model: CustomRulesViewModel
    @FocusState private var isFilling: Bool

    var body: some View {
        Section {
            Picker(.rulesFormTitle, selection: $model.form.kind) {
                Text(.dnsBlock).tag(RuleForm.Kind.block)
                Text(.dnsAllow).tag(RuleForm.Kind.allow)
                Text(.rulesFormHide).tag(RuleForm.Kind.hide)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            if model.form.kind == .hide {
                field(.domainField, text: $model.form.website, prompt: "example.com")
                field(.rulesFormSelector, text: $model.form.selector, prompt: ".promo")
            } else {
                field(.rulesFormAddress, text: $model.form.address, prompt: "ads.example.com")
                field(.rulesFormOnlyOn, text: $model.form.website, prompt: "example.com")
            }
            if model.form.isComplete {
                let rule = model.form.rule
                HStack {
                    if let rule {
                        Text(verbatim: rule).font(.footnote.monospaced()).textSelection(.enabled)
                    } else {
                        Text(.rulesFormInvalid).font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(.commonAdd, action: add)
                        .buttonStyle(.bordered)
                        .disabled(rule == nil)
                }
            }
        } header: {
            Text(.rulesFormTitle)
        } footer: {
            switch model.form.kind {
            case .block: Text(.rulesFormBlockHelp)
            case .allow: Text(.rulesFormAllowHelp)
            case .hide: Text(.rulesFormHideHelp)
            }
        }
    }

    private func add() {
        guard model.form.rule != nil else { return }
        isFilling = false // The keyboard would hide where the rule went.
        model.addRule()
    }

    /// With its title above it, which stays when something is typed.
    private func field(_ title: LocalizedStringResource, text: Binding<String>, prompt: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(title, text: text, prompt: Text(verbatim: prompt))
                .labelsHidden()
                #if os(iOS)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                #else
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                #endif
                .autocorrectionDisabled()
                .focused($isFilling)
                .onSubmit(add)
        }
    }
}
