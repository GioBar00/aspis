// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import AspisEngine
import SwiftUI

/// The editor for filter rules of one's own.
struct CustomRulesView: View {
    @State private var model: CustomRulesViewModel
    @FocusState private var isEditing: Bool
    @State private var isAskingToDiscard = false
    @State private var selection: TextSelection?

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
        Subpage(title: .rulesTitle) {
            RuleFormSection(model: model)
            Section {
                TextEditor(text: $model.text, selection: $selection)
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
                        Button { select(problem) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(.rulesProblem(problem.line, problem.rule))
                                    .font(.footnote.monospaced())
                                    .lineLimit(2)
                                Text(problem.reason.text)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(.rulesProblemHint)
                    }
                }
            } header: {
                Text(.rulesEditorTitle)
            } footer: {
                Text(.rulesEditorHelp)
            }

            Section(.rulesPreview) {
                number(model.preview.nativeRules, .rulesSafari)
                number(model.preview.scriptletRules, .rulesScriptlets)
                number(model.preview.proceduralRules, .rulesProcedural)
                if model.hasDNSShield { number(model.preview.dnsDomains, .rulesDns) }
            }
            Section {
                NavigationLink {
                    SafariRulesView(json: model.preview.json)
                } label: {
                    Label(.rulesJson, systemImage: "curlybraces").labelStyle(.themed)
                }
            }
        }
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

    /// Marks the line in the editor, so that nobody has to count.
    private func select(_ problem: OwnRulesCheck.Problem) {
        guard let range = OwnRulesCheck.range(of: problem, in: model.text) else { return }
        isEditing = true
        selection = TextSelection(range: range)
    }

    private func number(_ number: Int, _ title: LocalizedStringResource) -> some View {
        LabeledContent(title) { Text(number, format: .number).monospacedDigit() }
    }
}

private extension OwnRulesCheck.Reason {
    var text: LocalizedStringResource {
        switch self {
        case .selector: .rulesReasonSelector
        case .option: .rulesReasonOption
        case .website: .rulesReasonWebsite
        case .scriptlet(let name): .rulesReasonScriptlet(name)
        case .scriptletArguments(let name): .rulesReasonArguments(name)
        case .kind: .rulesReasonKind
        }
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
                #if os(macOS)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                #endif
                .forWebAddress()
                .focused($isFilling)
                .onSubmit(add)
        }
    }
}
