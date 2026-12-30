// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// What someone hid, in words: remembered beside its rule, which says little to most people.
///
/// It has text of a page someone visited, so it stays on this device: neither a backup nor iCloud has it.
public struct HiddenPartNote: Codable, Equatable, Sendable {
    /// By the names in `WebExtension/picker.js`.
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case image, video, frame, button, text, area
    }

    public let kind: Kind
    /// The beginning of what stood there. Empty if there was no text.
    public let text: String
    public let date: Date

    static let maxLength = 80

    /// - Parameter text: From the page, so it can be anything.
    public init(kind: Kind, text: String, date: Date = .now) {
        self.kind = kind
        self.text = Self.cleaned(text)
        self.date = date
    }

    private enum CodingKeys: String, CodingKey { case kind, text, date }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            kind: Kind(rawValue: try c.decode(String.self, forKey: .kind)) ?? .area, // A newer version may know more.
            text: try c.decode(String.self, forKey: .text), date: try c.decode(Date.self, forKey: .date)
        )
    }

    /// One short line, without anything invisible that could change how the text around it looks.
    private static func cleaned(_ text: String) -> String {
        var line = String.UnicodeScalarView()
        // A letter can carry any number of accents, so the parts of letters are limited too.
        for scalar in text.unicodeScalars.prefix(4 * maxLength) {
            switch scalar.properties.generalCategory {
            case .control, .spaceSeparator, .lineSeparator, .paragraphSeparator:
                if let last = line.last, last != " " { line.append(" ") }
            case .format where scalar != "\u{200D}": continue // That one joins emoji.
            case .surrogate, .privateUse, .unassigned: continue
            default: line.append(scalar)
            }
        }
        let whole = String(line).trimmingCharacters(in: .whitespaces)
        guard whole.count > maxLength else { return whole }
        return whole.prefix(maxLength - 1).trimmingCharacters(in: .whitespaces) + "…"
    }
}

extension AspisConfiguration {
    /// Adds the rule that hides a part, and remembers what that was for as long as the rule is there.
    public mutating func hide(_ rule: String, as note: HiddenPartNote) {
        addOwnRules([rule])
        hiddenPartNotes[rule] = note
    }

    /// Whoever changes the own rules, in whatever way, also takes back the notes of those that are gone.
    mutating func forgetNotesWithoutRule() {
        guard !hiddenPartNotes.isEmpty else { return }
        let rules = Set(ownRuleLines)
        hiddenPartNotes = hiddenPartNotes.filter { rules.contains($0.key) }
    }
}
