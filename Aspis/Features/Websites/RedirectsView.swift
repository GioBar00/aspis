// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// Addresses that open another one. Advanced mode.
struct RedirectsView: View {
    @State private var model: RedirectsViewModel

    init(services: AppServices) { _model = State(initialValue: RedirectsViewModel(services)) }

    var body: some View {
        Form {
            Section {
                field(.redirectsFrom, text: $model.from, example: "*.m.wikipedia.org")
                field(.redirectsTo, text: $model.to, example: "*.wikipedia.org")
                if model.isInvalid {
                    Text(.redirectsInvalid)
                        .font(.footnote)
                        .foregroundStyle(.bad)
                }
                Button(.commonAdd) { model.add() }
                    .disabled(!model.canAdd)
            } header: {
                Text(.redirectsNew)
            } footer: {
                Text(.redirectsHelp)
            }

            Section {
                ForEach(model.redirects) { redirect in
                    Toggle(isOn: $model[isOn: redirect]) {
                        Text(verbatim: redirect.from)
                        Text(verbatim: "→ \(redirect.to)")
                    }
                    .deletable(.redirectsDelete) { model.delete(redirect) }
                }
                if model.redirects.isEmpty { Text(.redirectsNone).foregroundStyle(.secondary) }
            }
        }
        .pageTitle(.redirectsTitle, isInline: true)
    }

    /// An iPhone shows no title at a field that has an example in it.
    private func field(_ title: LocalizedStringResource, text: Binding<String>, example: String) -> some View {
        LabeledContent(title) {
            TextField(title, text: text, prompt: Text(verbatim: example))
                .labelsHidden()
                .forWebAddress()
                .onSubmit { if model.canAdd { model.add() } }
        }
    }
}
