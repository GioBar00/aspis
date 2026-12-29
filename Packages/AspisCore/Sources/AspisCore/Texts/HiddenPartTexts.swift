// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// The same words in the app and in the popup of Aspis: Extra.
public extension HiddenPart {
    /// What stood there, or what the website calls it.
    var title: String { words ?? numberedKind }

    /// What kind of thing it is, unless the title says so, and the day it was hidden, if Aspis knows.
    var detail: String {
        let kind = words == nil && kind != .area ? nil : kind.title
        let day = note?.date.formatted(date: .abbreviated, time: .omitted)
        let known = [kind, day].compactMap(\.self)
        return known.isEmpty ? self.kind.title : known.joined(separator: " · ")
    }

    private var words: String? {
        guard let text = note?.text, !text.isEmpty else { return SelectorName.words(in: selector) }
        return String(localized: "hidden.quoted", defaultValue: "“\(text)”", bundle: .module)
    }

    private var numberedKind: String {
        kind == .area
            ? String(localized: "hidden.numbered", defaultValue: "Hidden part \(number)", bundle: .module)
            : "\(kind.title) \(number)"
    }
}

private extension HiddenPartNote.Kind {
    var title: String {
        switch self {
        case .image: String(localized: "hidden.image", defaultValue: "Image", bundle: .module)
        case .video: String(localized: "hidden.video", defaultValue: "Video", bundle: .module)
        case .frame: String(localized: "hidden.frame", defaultValue: "Embedded content", bundle: .module)
        case .button: String(localized: "hidden.button", defaultValue: "Button or link", bundle: .module)
        case .text: String(localized: "hidden.text", defaultValue: "Text", bundle: .module)
        case .area: String(localized: "hidden.area", defaultValue: "Part of the page", bundle: .module)
        }
    }
}
