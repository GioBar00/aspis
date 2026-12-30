// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/// Follows the quotes, brackets, parentheses and escapes of a CSS selector, one character after the other.
struct SelectorNesting {
    /// How many parentheses and brackets may be in one another. Real lists have up to six. Each level is a call within a call, and too many
    /// of them would end the app, so a line of a broken or hostile list must not decide how many there are.
    static let limit = 32

    private var quote: Character?
    private var brackets = 0
    private var parentheses = 0
    private var isEscaped = false

    /// Takes the next character. Returns whether it separates parts of the whole selector: it is not escaped and stands
    /// outside quotes, brackets and parentheses. A bracket or quote itself never does.
    mutating func isAtTopLevel(_ character: Character) -> Bool {
        if isEscaped {
            isEscaped = false
            return false
        }
        if character == "\\" {
            isEscaped = true
            return false
        }
        if let open = quote {
            if character == open { quote = nil }
            return false
        }
        switch character {
        case "\"", "'": quote = character
        case "[": brackets += 1
        case "]": brackets = max(0, brackets - 1)
        case "(": parentheses += 1
        case ")": parentheses = max(0, parentheses - 1)
        default: return brackets == 0 && parentheses == 0
        }
        return false
    }
}
