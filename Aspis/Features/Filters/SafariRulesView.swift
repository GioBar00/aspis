// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// The user's own rules in the form Safari gets them: one card for each, in colours like code. Long lines wrap, so everything
/// can be read without moving sideways.
struct SafariRulesView: View {
    let json: Data
    @State private var rules: [AttributedString]?
    @State private var text = ""
    @Environment(\.theme) private var theme

    var body: some View {
        ScrollView {
            // Only the cards on the screen are laid out, so a thousand rules are no problem.
            LazyVStack(alignment: .leading, spacing: Space.m) {
                ForEach(Array((rules ?? []).enumerated()), id: \.offset) { index, rule in
                    VStack(alignment: .leading, spacing: Space.s) {
                        Text(.rulesJsonNumber(index + 1))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(rule)
                            .font(.footnote.monospaced())
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.l)
                    .card()
                }
            }
            .padding(Space.l)
        }
        #if os(iOS)
        .background(Color(.systemGroupedBackground))
        #endif
        .overlay {
            if rules?.isEmpty == true { ContentUnavailableView(.rulesJsonEmpty, systemImage: "curlybraces") }
        }
        .subpageTitle(.rulesJson)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(.commonCopy, systemImage: "doc.on.doc") { Pasteboard.copy(text) }
                    .disabled(text.isEmpty)
            }
        }
        .task {
            let json = json, color = theme.color
            (rules, text) = await Task.detached(priority: .userInitiated) {
                let rules = SafariRuleText.rules(in: json)
                return (rules.map { Self.coloured($0, keys: color) }, rules.isEmpty ? "" : "[\n" + rules.joined(separator: ",\n") + "\n]")
            }.value
        }
    }

    nonisolated private static func coloured(_ rule: String, keys: Color) -> AttributedString {
        SafariRuleText.pieces(of: rule).reduce(into: AttributedString()) { result, piece in
            var part = AttributedString(piece.text)
            switch piece.kind {
            case .key: part.foregroundColor = keys
            case .value: part.foregroundColor = .primary
            case .sign: part.foregroundColor = .secondary
            }
            result += part
        }
    }
}
