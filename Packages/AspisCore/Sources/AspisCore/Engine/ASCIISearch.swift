// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/// Byte searches for the characters of filter syntax. Foundation's `contains("/")` goes through `NSString`, which
/// was most of the time a compile of 170,000 rules took.
extension StringProtocol {
    /// Whether any of these ASCII characters is in the text.
    func containsAny(of characters: StaticString) -> Bool {
        characters.withUTF8Buffer { wanted in
            utf8.contains { wanted.contains($0) }
        }
    }

    /// Whether this ASCII text is in the text.
    func containsText(_ text: String) -> Bool {
        guard let first = text.utf8.first else { return true }
        var rest = utf8[...]
        while let start = rest.firstIndex(of: first) {
            rest = rest[start...]
            if rest.starts(with: text.utf8) { return true }
            rest = rest.dropFirst()
        }
        return false
    }
}
