// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

extension WebExtensionCompiler {
    /// Precomputed `[Character]` operator table to avoid inner-loop allocations during parsing.
    private static let supportedProceduralOperators: [(name: String, chars: [Character])] = [
        "has-text", "style", "upward", "xpath", "remove",
        "remove-attr", "remove-class", "matches-css", "matches-attr",
        "matches-path", "min-text-length"
    ].map { ($0, Array($0)) }

    /// Splits a uBO procedural selector into a safe `baseSelector` and ordered execution steps.
    ///
    /// Hardened against:
    /// - Leading `:matches-path(/article) .paywall` (extracts `matches-path` precondition and keeps
    ///   `.paywall` as `baseSelector` instead of emitting `baseSelector: ""` which blanked `<html>`!)
    /// - Trailing combinators (`article:has-text(Sponsored) > .ad-badge` -> `select("> .ad-badge")`)
    /// - Procedural operators nested inside `:not(:has-text(...))` (rejected instead of corrupting `baseSelector`)
    /// - Top-level comma selector lists (`div.a, div.b:has-text(Ad)`) (rejected instead of misapplying to `div.a`)
    func parseProceduralChain(_ selector: String) -> (String, [CompiledProceduralStep])? {
        let trimmed = selector.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let chars = Array(trimmed)

        // Reject top-level comma selector lists (e.g. `div.a, div.b:has-text(Ad)`) and unbalanced parens/brackets
        var nesting = SelectorNesting()
        guard !chars.contains(where: { nesting.isAtTopLevel($0) && $0 == "," }) else { return nil }

        // Extract leading `:matches-path(...)` preconditions cleanly before scanning the base selector.
        // Example: `:matches-path(/article) .paywall:remove()`
        // -> leadingSteps: [matches-path("/article")], remaining: `.paywall:remove()`
        var leadingSteps: [CompiledProceduralStep] = []
        var cursor = 0
        while cursor < chars.count {
            while cursor < chars.count && chars[cursor].isWhitespace { cursor += 1 }
            guard cursor < chars.count, chars[cursor] == ":" else { break }
            if let match = matchProceduralOperator(in: chars, at: cursor), match.op == "matches-path" {
                leadingSteps.append(CompiledProceduralStep(op: match.op, arg: match.arg))
                cursor = match.nextIndex
            } else {
                break
            }
        }
        while cursor < chars.count && chars[cursor].isWhitespace { cursor += 1 }

        // If the entire selector was ONLY `:matches-path(...)` with no target selector, reject
        // so we NEVER fall back to hiding `<html>`!
        if !leadingSteps.isEmpty && cursor >= chars.count {
            return nil
        }

        var baseEnd: Int?
        var steps: [CompiledProceduralStep] = leadingSteps
        var i = cursor
        var inSingleQuote = false
        var inDoubleQuote = false
        var bracketDepth = 0
        var parenDepth = 0
        var lastTokenEnd = cursor

        while i < chars.count {
            let ch = chars[i]
            if ch == "\\" {
                guard i + 1 < chars.count else { return nil }
                i += 2
                continue
            }
            if inSingleQuote {
                if ch == "'" { inSingleQuote = false }
                i += 1
                continue
            }
            if inDoubleQuote {
                if ch == "\"" { inDoubleQuote = false }
                i += 1
                continue
            }
            if ch == "'" { inSingleQuote = true; i += 1; continue }
            if ch == "\"" { inDoubleQuote = true; i += 1; continue }
            if ch == "[" { bracketDepth += 1; i += 1; continue }
            if ch == "]" {
                bracketDepth -= 1
                if bracketDepth < 0 { return nil }
                i += 1
                continue
            }
            if ch == "(" { parenDepth += 1; i += 1; continue }
            if ch == ")" {
                parenDepth -= 1
                if parenDepth < 0 { return nil }
                i += 1
                continue
            }

            if ch == ":", bracketDepth == 0 {
                if let match = matchProceduralOperator(in: chars, at: i) {
                    // Reject procedural ops nested inside `:not(...)` / `:is(...)` / `:has(...)`
                    if parenDepth > 0 {
                        return nil
                    }
                    if baseEnd == nil {
                        baseEnd = i
                    } else if i > lastTokenEnd {
                        // Trailing selector/combinator segment between two procedural operators
                        // e.g. `article:has-text(Sponsored) > .ad-badge:remove()`
                        let between = String(chars[lastTokenEnd..<i]).trimmingCharacters(in: .whitespaces)
                        if !between.isEmpty {
                            guard isValidRelativeOrStandardSelector(between) else { return nil }
                            steps.append(CompiledProceduralStep(op: "select", arg: between))
                        }
                    }
                    steps.append(CompiledProceduralStep(op: match.op, arg: match.arg))
                    i = match.nextIndex
                    lastTokenEnd = i
                    continue
                }
            }
            i += 1
        }

        guard !inSingleQuote, !inDoubleQuote, bracketDepth == 0, parenDepth == 0 else {
            return nil
        }

        let base: String
        if let end = baseEnd {
            base = String(chars[cursor..<end]).trimmingCharacters(in: .whitespaces)
            // Handle any trailing selector after the last procedural operator:
            // e.g. `article:has-text(Sponsored) > .ad-badge`
            if lastTokenEnd < chars.count {
                let trailing = String(chars[lastTokenEnd..<chars.count]).trimmingCharacters(in: .whitespaces)
                if !trailing.isEmpty {
                    guard isValidRelativeOrStandardSelector(trailing) else { return nil }
                    steps.append(CompiledProceduralStep(op: "select", arg: trailing))
                }
            }
        } else if !leadingSteps.isEmpty {
            // Pure leading `:matches-path(...)` + standard CSS selector (e.g. `:matches-path(/article) .paywall`)
            base = String(chars[cursor..<chars.count]).trimmingCharacters(in: .whitespaces)
        } else {
            return nil
        }

        guard !steps.isEmpty else { return nil }

        // Empty `baseSelector` is ONLY valid when evaluating a root `:xpath(...)` query.
        // Never allow empty `baseSelector` for `:matches-path`, `:has-text`, `:remove`, etc.
        if base.isEmpty {
            guard steps.first?.op == "xpath" else { return nil }
            return ("", steps)
        }

        guard CSSSelectorValidator.isValidWebKitSelector(base) else {
            return nil
        }
        return (base, steps)
    }

    /// Validates a trailing combinator/selector segment like `> .ad-badge`, `+ .promo`, or `.child`.
    private func isValidRelativeOrStandardSelector(_ segment: String) -> Bool {
        var trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if let first = trimmed.first, first == ">" || first == "+" || first == "~" {
            trimmed = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return false }
        }
        return CSSSelectorValidator.isValidWebKitSelector(trimmed)
    }

    private func matchProceduralOperator(
        in chars: [Character],
        at colonIndex: Int
    ) -> (op: String, arg: String, nextIndex: Int)? {
        let remainingCount = chars.count - (colonIndex + 1)
        for entry in Self.supportedProceduralOperators {
            let opChars = entry.chars
            guard remainingCount >= opChars.count + 2,
                  chars[(colonIndex + 1)...].starts(with: opChars)
            else { continue }
            let openParenIndex = colonIndex + 1 + opChars.count
            guard chars[openParenIndex] == "(" else { continue }

            var depth = 1
            var j = openParenIndex + 1
            var inSQ = false
            var inDQ = false
            while j < chars.count && depth > 0 {
                let c = chars[j]
                if c == "\\" {
                    j += 2
                    continue
                }
                if inSQ {
                    if c == "'" { inSQ = false }
                } else if inDQ {
                    if c == "\"" { inDQ = false }
                } else if c == "'" {
                    inSQ = true
                } else if c == "\"" {
                    inDQ = true
                } else if c == "(" {
                    depth += 1
                } else if c == ")" {
                    depth -= 1
                    if depth == 0 { break }
                }
                j += 1
            }

            guard depth == 0 else { return nil }
            let arg = String(chars[(openParenIndex + 1)..<j]).trimmingCharacters(in: .whitespaces)
            return (entry.name, arg, j + 1)
        }
        return nil
    }
}
