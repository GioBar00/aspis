// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// What someone hid on one website, each in words, and the way back.
struct HiddenPartsView: View {
    let website: String
    let model: WebsitesViewModel
    @State private var isAskingToShowAll = false
    @Environment(\.dismiss) private var dismiss

    private var parts: [HiddenPart] { model.hiddenParts(on: website) }

    var body: some View {
        Form {
            Section {
                ForEach(parts) { part in
                    DetailRow(title: Text(verbatim: part.title), detail: detail(of: part), systemImage: part.kind.systemImage) {
                        Button(.websitesShowAgain) { model.showAgain([part]) }
                            .buttonStyle(.row)
                            .accessibilityLabel(.websitesShowAgainLabel(part.title))
                    }
                    .lineLimit(3)
                }
            } header: {
                Text(.websitesHidden)
            } footer: {
                Text(.websitesHiddenReload)
            }
            if parts.count > 1 {
                Section {
                    Button { isAskingToShowAll = true } label: { RowButtonLabel(title: .websitesShowAll, systemImage: "eye") }
                        .confirmationDialog(.websitesShowAllQuestion(website), isPresented: $isAskingToShowAll, titleVisibility: .visible) {
                            Button(.websitesShowAll) { model.showAgain(parts) }
                        }
                }
            }
        }
        .animation(.default, value: parts)
        .pageTitle(Text(verbatim: website), isInline: true)
        .onChange(of: parts.isEmpty) { if parts.isEmpty { dismiss() } }
    }

    /// The selector says something only to people who write rules.
    private func detail(of part: HiddenPart) -> Text {
        guard model.isAdvanced else { return Text(verbatim: part.detail) }
        return Text(verbatim: part.detail + "\n") + Text(verbatim: part.selector).monospaced()
    }
}

private extension HiddenPartNote.Kind {
    var systemImage: String {
        switch self {
        case .image: "photo"
        case .video: "play.rectangle"
        case .frame: "rectangle.inset.filled"
        case .button: "hand.tap"
        case .text: "text.alignleft"
        case .area: "rectangle.dashed"
        }
    }
}
