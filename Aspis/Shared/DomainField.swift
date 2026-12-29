// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import SwiftUI

/// A field for a domain or website, with a button for each thing to do with it. An action returns what is wrong with
/// the text, or nothing.
struct DomainField: View {
    let prompt: String
    let actions: [(title: LocalizedStringResource, perform: (String) async -> String?)]
    @State private var text = ""
    @State private var problem: String?

    var body: some View {
        #if os(iOS)
        // Two buttons next to the field leave no room for a long name on an iPhone.
        let layout = actions.count > 1 ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        #else
        let layout = HStackLayout()
        #endif
        layout {
            TextField(.domainField, text: $text, prompt: Text(verbatim: prompt))
                .labelsHidden()
                .forWebAddress()
                .onSubmit { if actions.count == 1 { run(actions[0].perform) } }
            ViewThatFits(in: .horizontal) {
                HStack { buttons }
                VStack(alignment: .leading) { buttons }
            }
        }
        // Or the line below begins at the button.
        .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        if let problem {
            Text(problem)
                .font(.footnote)
                .foregroundStyle(.bad)
        }
    }

    private var buttons: some View {
        ForEach(actions.indices, id: \.self) { index in
            Button(actions[index].title) { run(actions[index].perform) }
                .buttonStyle(.bordered)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func run(_ action: @escaping (String) async -> String?) {
        // Cleared at once: an action ends only when the new rules are ready, seconds later.
        let entered = text
        text = ""
        problem = nil
        Task {
            problem = await action(entered)
            if problem != nil, text.isEmpty { text = entered }
        }
    }
}
