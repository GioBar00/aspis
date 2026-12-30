// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// A regular expression in the domain list of a rule, for websites that keep moving to a new name: `/manga[0-9]+\.net/`.
public struct DomainPattern: Hashable, Sendable, Comparable {
    /// What stands between the slashes, printable ASCII.
    public let source: String

    init?(token: String) {
        guard token.count > 2, token.hasPrefix("/"), token.hasSuffix("/"), token.utf8.count <= 512,
              WebKitRegexTranslator.isPrintableASCII(token), !token.contains(" ")
        else { return nil }
        source = String(token.dropFirst().dropLast())
    }

    /// As the filter lists write it, and as `matchingPatterns` in `background/state.js` recognises it.
    var key: String { "/\(source)/" }

    /// WebKit's `url-filter` expressions for addresses on such a website. Empty if WebKit cannot express it.
    var urlFilters: [String] {
        var name = source
        let isAnchored = name.hasPrefix("^")
        if isAnchored { name.removeFirst() }
        let isWhole = name.hasSuffix("$") && !name.hasSuffix("\\$")
        if isWhole { name.removeLast() }
        let expression = "/^https?:\\/\\/\(isAnchored ? "" : "[^\\/]*")(\(name))\(isWhole ? "" : "[^\\/]*")[:\\/]/"
        guard !name.isEmpty, case .regexes(let filters) = WebKitRegexTranslator.translate(pattern: expression, isRegex: true) else { return [] }
        return filters
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.source < rhs.source }
}
