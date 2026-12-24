// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// The JSON of a content blocker as people can read it.
public enum SafariRuleText {
    /// Each rule by itself, on several lines.
    public static func rules(in json: Data) -> [String] {
        guard let rules = try? JSONSerialization.jsonObject(with: json) as? [Any] else { return [] }
        return rules.compactMap { rule in
            let data = try? JSONSerialization.data(withJSONObject: rule, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            return data.map { String(decoding: $0, as: UTF8.self) }
        }
    }

    public struct Piece: Equatable, Sendable {
        public enum Kind: Sendable { case key, value, sign }
        public let kind: Kind
        public let text: String
    }

    /// The text in pieces to colour. Together they are the text again.
    public static func pieces(of rule: String) -> [Piece] {
        var pieces: [Piece] = []
        var end = rule.startIndex
        func add(_ range: Range<String.Index>, _ kind: Piece.Kind) {
            if !range.isEmpty { pieces.append(Piece(kind: kind, text: String(rule[range]))) }
        }
        for match in rule.matches(of: /("(?:[^"\\]|\\.)*")(\s*:)?|[A-Za-z0-9.+-]+/) {
            add(end..<match.range.lowerBound, .sign)
            if let name = match.output.1, match.output.2 != nil {
                add(name.startIndex..<name.endIndex, .key)
                add(name.endIndex..<match.range.upperBound, .sign)
            } else {
                add(match.range, .value)
            }
            end = match.range.upperBound
        }
        add(end..<rule.endIndex, .sign)
        return pieces
    }
}
