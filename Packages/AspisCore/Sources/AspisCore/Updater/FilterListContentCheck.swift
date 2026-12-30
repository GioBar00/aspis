// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisEngine
import Foundation

/// Decides whether a downloaded body may replace the stored copy of a filter list.
/// Servers and captive portals answer `200 OK` with error pages, so the status code is not enough.
enum FilterListContentCheck {
    enum Rejection: Error, LocalizedError, Equatable {
        case noRules
        case markup
        case unexpandedInclude
        case suspiciouslyShort(rules: Int, previousRules: Int)

        var errorDescription: String? {
            switch self {
            case .noRules:
            String(localized: "download.no_rules", defaultValue: "The server sent a list without rules.", bundle: .module)
            case .markup:
            String(localized: "download.web_page", defaultValue: "The server sent a web page instead of a list.", bundle: .module)
            case .unexpandedInclude:
            String(localized: "download.incomplete", defaultValue: "The server sent only a part of the list.", bundle: .module)
            case .suspiciouslyShort(let rules, let previousRules):
            String(localized: "download.too_short", defaultValue: "The server sent only \(rules) lines. The stored list has \(previousRules).", bundle: .module)
            }
        }
    }

    /// - Parameters:
    ///   - requiresExpandedIncludes: `!#include` is not followed, so a built-in list that still
    ///     contains one would silently lose rules.
    ///   - acceptsShortList: Skips the length comparison, for a server that keeps sending the short list.
    static func rejection(
        of text: String,
        replacing previousText: String?,
        requiresExpandedIncludes: Bool,
        acceptsShortList: Bool
    ) -> Rejection? {
        let blank = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}"))
        if text.unicodeScalars.first(where: { !blank.contains($0) }) == "<" {
            return .markup
        }

        let current = scan(text)
        if current.rules == 0 { return .noRules }
        if requiresExpandedIncludes && current.hasInclude { return .unexpandedInclude }

        if !acceptsShortList, let previousText {
            let previousRules = scan(previousText).rules
            if previousRules >= 100 && current.rules < previousRules / 10 {
                return .suspiciouslyShort(rules: current.rules, previousRules: previousRules)
            }
        }
        return nil
    }

    private static func scan(_ text: String) -> (rules: Int, hasInclude: Bool) {
        var rules = 0
        var hasInclude = false
        text.enumerateLines { line, _ in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("!") {
                hasInclude = hasInclude || trimmed.hasPrefix("!#include ")
            } else if !trimmed.isEmpty, trimmed != "#", !trimmed.hasPrefix("# "), !FilterPreprocessor.isHeader(trimmed) {
                rules += 1
            }
        }
        return (rules, hasInclude)
    }
}
