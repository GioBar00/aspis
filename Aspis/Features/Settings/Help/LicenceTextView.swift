// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import SwiftUI

/// A licence as it ships in the app, so that it can be read offline. The text is only valid in English.
struct LicenceTextView: View {
    let paragraphs: [LicenceText.Paragraph]

    var body: some View {
        ScrollView {
            // One text per paragraph: a single one of 35,000 characters is slow to lay out.
            LazyVStack(alignment: .leading, spacing: Space.m) {
                ForEach(Array(paragraphs.enumerated()), id: \.offset) { index, paragraph in
                    if paragraph.kind == .title, index > 0 { Divider().padding(.vertical, Space.l) }
                    row(paragraph).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.footnote)
            .textSelection(.enabled)
            .padding()
        }
        .formGround()
        .pageTitle(.creditsLicenceText, isInline: true)
    }

    @ViewBuilder private func row(_ paragraph: LicenceText.Paragraph) -> some View {
        switch paragraph.kind {
        case .title:
            Text(verbatim: paragraph.text).font(.headline).accessibilityAddTraits(.isHeader)
        case .heading:
            Text(verbatim: paragraph.text).font(.subheadline.bold()).padding(.top, Space.m).accessibilityAddTraits(.isHeader)
        case .text:
            Text(Self.formatted(paragraph.text))
        case .item:
            Text(Self.formatted(paragraph.text)).padding(.leading, Space.l)
        case .example:
            // Its line breaks belong to it, so it moves sideways where it does not fit.
            ScrollView(.horizontal) {
                Text(verbatim: paragraph.text).monospaced().fixedSize().padding(Space.m)
            }
            .background(.quaternary.opacity(0.5), in: .floating)
        }
    }

    /// Bold words, and links that lead out of the app. Those to other files of the repository lead nowhere here.
    private static func formatted(_ text: String) -> AttributedString {
        guard text.contains("**") || text.contains("](") else { return AttributedString(text) }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        var result = (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
        for run in result.runs where run.link != nil && run.link?.scheme == nil { result[run.range].link = nil }
        return result
    }
}
