// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Strict CSS selector validator for Safari Content Blocker `css-display-none` rules.
///
/// WebKit rejects an entire 150,000-rule Content Blocker JSON slot if even a single
/// `css-display-none` rule contains an invalid or non-standard CSS selector (such as
/// uBO/ABP extensions `:matches-media(...)`, `:-abp-properties(...)`, `script:inject(...)`,
/// inline style blocks `{ display: none }`, malformed combinators `>>`/`div..ad`, or
/// unquoted numeric attribute values `div[id=123]`).
public enum CSSSelectorValidator {
    /// Non-standard uBO / ABP / AdGuard pseudo-classes that are NEVER valid WebKit CSS.
    private static let nonStandardPseudoNames: Set<String> = [
        "has-text", "upward", "xpath", "matches-css", "matches-css-before",
        "matches-css-after", "matches-path", "matches-attr", "matches-prop",
        "matches-media", "min-text-length", "watch-attr", "others", "nth-ancestor",
        "remove", "remove-attr", "remove-class", "style", "contains", "inject",
        "if", "if-not", "is-text", "-abp-contains", "-abp-has", "-abp-properties"
    ]

    /// Pseudo-classes WebKit parses in the Safari releases Aspis supports (18 and later), with whether
    /// each takes an argument. Anything else, such as uBO's `:shadow()`, would make WebKit drop the
    /// whole `css-display-none` rule it is in.
    private static let supportedPseudoClasses: [String: Bool] = [
        "not": true, "is": true, "where": true, "matches": true, "-webkit-any": true, "has": true,
        "nth-child": true, "nth-last-child": true, "nth-of-type": true, "nth-last-of-type": true,
        "lang": true, "dir": true,
        "first-child": false, "last-child": false, "only-child": false, "first-of-type": false,
        "last-of-type": false, "only-of-type": false, "empty": false, "root": false, "scope": false,
        "link": false, "visited": false, "any-link": false, "hover": false, "active": false, "focus": false,
        "focus-visible": false, "focus-within": false, "target": false, "checked": false, "disabled": false,
        "enabled": false, "default": false, "defined": false, "indeterminate": false, "valid": false,
        "invalid": false, "user-valid": false, "user-invalid": false, "in-range": false, "out-of-range": false,
        "optional": false, "required": false, "read-only": false, "read-write": false,
        "placeholder-shown": false, "autofill": false, "-webkit-autofill": false, "fullscreen": false,
        "-webkit-full-screen": false, "modal": false, "playing": false, "paused": false,
        // Pseudo-elements that CSS also accepts with one colon
        "before": false, "after": false, "first-line": false, "first-letter": false
    ]

    private static let supportedPseudoElements: Set<String> = [
        "before", "after", "first-line", "first-letter", "marker", "placeholder", "selection", "backdrop",
        "file-selector-button"
    ]

    /// Pseudo-classes in WebKit for many years, which a chunk of selectors can share without risk.
    private static let chunkSafePseudoClasses: Set<String> = [
        "not", "is", "where", "nth-child", "nth-last-child", "nth-of-type", "nth-last-of-type",
        "first-child", "last-child", "only-child", "first-of-type", "last-of-type", "only-of-type",
        "empty", "root", "link", "visited", "hover", "active", "focus", "target", "checked", "disabled",
        "enabled", "lang", "before", "after", "first-line", "first-letter"
    ]

    private struct Context {
        /// Inside the argument of `:has()`, where WebKit rejects another `:has()` and pseudo-elements.
        var insideHas = false
        /// Inside a selector-list argument (`:not()`, `:is()`, `:where()`, `of S`), where pseudo-elements are invalid.
        var insideSelectorArgument = false
        /// A pseudo-element ends its complex selector: nothing may follow it (`a::before .x`, `a::before.x`).
        var afterPseudoElement = false
        /// Records every pseudo-class and pseudo-element name met, for `isChunkSafe`.
        var names: [String]? = nil
    }

    /// Validates that `selector` is a safe, standard WebKit CSS selector list suitable
    /// for `css-display-none` (including comma-separated selector chunking).
    public static func isValidWebKitSelector(_ selector: String) -> Bool {
        var context = Context()
        return validate(selector, &context)
    }

    /// True when `selector` is valid and uses only long-standing pseudo-classes, so it can share a
    /// `css-display-none` rule with other selectors. WebKit drops the whole rule when one selector in it
    /// fails to parse, so newer syntax such as `:has()` gets a rule of its own.
    public static func isChunkSafe(_ selector: String) -> Bool {
        var context = Context(names: [])
        guard validate(selector, &context) else { return false }
        return (context.names ?? []).allSatisfy(chunkSafePseudoClasses.contains)
    }

    /// The selectors of a valid list. Commas in quotes, brackets and parentheses do not separate selectors.
    static func splitList(_ list: String) -> [String] {
        var parts = [""]
        var quote: Character?
        var depth = 0
        var isEscaped = false
        for ch in list {
            if isEscaped {
                isEscaped = false
            } else if ch == "\\" {
                isEscaped = true
            } else if let open = quote {
                if ch == open { quote = nil }
            } else if ch == "\"" || ch == "'" {
                quote = ch
            } else if ch == "[" || ch == "(" {
                depth += 1
            } else if ch == "]" || ch == ")" {
                depth -= 1
            } else if ch == ",", depth == 0 {
                parts.append("")
                continue
            }
            parts[parts.count - 1].append(ch)
        }
        return parts.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func validate(_ selector: String, _ context: inout Context) -> Bool {
        let trimmed = selector.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 4_096 else { return false }

        // Reject control characters and obvious non-selector constructs
        for scalar in trimmed.unicodeScalars {
            let v = scalar.value
            if v < 0x20 || v == 0x7F { return false }
        }
        if trimmed.lowercased().contains("javascript:") { return false }

        let chars = Array(trimmed)
        return validateSelectorList(chars, start: 0, end: chars.count, allowLeadingCombinator: false, &context)
    }

    /// Recursively validates a CSS selector list (`sel1, sel2, ...`).
    private static func validateSelectorList(
        _ chars: [Character],
        start: Int,
        end: Int,
        allowLeadingCombinator: Bool,
        _ context: inout Context
    ) -> Bool {
        var i = start
        skipWhitespace(chars, &i, end)
        guard i < end else { return false }

        var segmentStart = i
        var parenDepth = 0
        var bracketDepth = 0
        var inSingle = false
        var inDouble = false

        while i < end {
            let ch = chars[i]
            if ch == "\\" {
                guard i + 1 < end else { return false }
                i += 2
                continue
            }
            if inSingle {
                if ch == "'" { inSingle = false }
                i += 1
                continue
            }
            if inDouble {
                if ch == "\"" { inDouble = false }
                i += 1
                continue
            }
            switch ch {
            case "'":
                inSingle = true
            case "\"":
                inDouble = true
            case "(":
                parenDepth += 1
            case ")":
                parenDepth -= 1
                if parenDepth < 0 { return false }
            case "[":
                bracketDepth += 1
            case "]":
                bracketDepth -= 1
                if bracketDepth < 0 { return false }
            case "{", "}", ";":
                // CSS rule blocks / declarations are NEVER valid inside a selector
                return false
            case "/" where i + 1 < end && chars[i + 1] == "*":
                // Reject CSS comments inside selectors
                return false
            case "," where parenDepth == 0 && bracketDepth == 0:
                guard validateComplexSelector(
                    chars,
                    start: segmentStart,
                    end: i,
                    allowLeadingCombinator: allowLeadingCombinator,
                    &context
                ) else {
                    return false
                }
                i += 1
                skipWhitespace(chars, &i, end)
                // Reject trailing comma
                guard i < end else { return false }
                segmentStart = i
                continue
            default:
                break
            }
            i += 1
        }

        guard !inSingle, !inDouble, parenDepth == 0, bracketDepth == 0 else { return false }
        return validateComplexSelector(
            chars,
            start: segmentStart,
            end: end,
            allowLeadingCombinator: allowLeadingCombinator,
            &context
        )
    }

    /// Validates a single complex selector (`compound (combinator compound)*`).
    private static func validateComplexSelector(
        _ chars: [Character],
        start: Int,
        end: Int,
        allowLeadingCombinator: Bool,
        _ context: inout Context
    ) -> Bool {
        var i = start
        var limit = end
        skipWhitespace(chars, &i, limit)
        while limit > i && chars[limit - 1].isWhitespace {
            limit -= 1
        }
        guard i < limit else { return false }
        let outerAfterPseudoElement = context.afterPseudoElement
        context.afterPseudoElement = false
        defer { context.afterPseudoElement = outerAfterPseudoElement }

        // Optional leading combinator only allowed inside relative selectors like `:has(> img)`
        if isExplicitCombinator(chars[i]) {
            guard allowLeadingCombinator else { return false }
            i += 1
            skipWhitespace(chars, &i, limit)
            guard i < limit, !isExplicitCombinator(chars[i]) else { return false }
        }

        var expectCompound = true
        while i < limit {
            if expectCompound {
                guard parseCompoundSelector(chars, &i, limit, &context) else { return false }
                expectCompound = false
            } else {
                var sawWhitespace = false
                while i < limit && chars[i].isWhitespace {
                    sawWhitespace = true
                    i += 1
                }
                if i >= limit { break }
                if context.afterPseudoElement { return false }

                if isExplicitCombinator(chars[i]) {
                    i += 1
                    skipWhitespace(chars, &i, limit)
                    // Reject trailing combinator or consecutive combinators (`>>`, `> +`, etc.)
                    guard i < limit, !isExplicitCombinator(chars[i]) else { return false }
                    expectCompound = true
                } else if sawWhitespace {
                    // Descendant combinator
                    expectCompound = true
                } else {
                    return false
                }
            }
        }

        return !expectCompound
    }

    /// Parses one compound selector: optional type/universal selector + one or more simple selectors.
    private static func parseCompoundSelector(
        _ chars: [Character],
        _ i: inout Int,
        _ limit: Int,
        _ context: inout Context
    ) -> Bool {
        let initial = i

        // Optional type selector (`div`, `ns|div`, `*|div`, `*`)
        if i < limit && chars[i] == "*" {
            i += 1
            if i < limit && chars[i] == "|" {
                i += 1
                if i < limit && chars[i] == "*" {
                    i += 1
                } else if !parseCSSIdentifier(chars, &i, limit, allowLeadingDigit: false) {
                    return false
                }
            }
        } else if i < limit && isIdentStart(chars, at: i, limit: limit, allowLeadingDigit: false) {
            guard parseCSSIdentifier(chars, &i, limit, allowLeadingDigit: false) else { return false }
            if i < limit && chars[i] == "|" {
                // Namespace prefix (must not be `|=`)
                guard i + 1 < limit, chars[i + 1] != "=" else { return false }
                i += 1
                if i < limit && chars[i] == "*" {
                    i += 1
                } else if !parseCSSIdentifier(chars, &i, limit, allowLeadingDigit: false) {
                    return false
                }
            }
        }

        // Zero or more subclass/pseudo selectors (`.cls`, `#id`, `[attr]`, `:pseudo`, `::pseudo-el`)
        while i < limit {
            let ch = chars[i]
            if ch.isWhitespace || isExplicitCombinator(ch) {
                break
            }
            if context.afterPseudoElement { return false }
            switch ch {
            case ".":
                i += 1
                guard parseCSSIdentifier(chars, &i, limit, allowLeadingDigit: false) else { return false }
            case "#":
                i += 1
                // HTML IDs occasionally start with escaped characters; CSS ID selectors require a valid CSS ident
                guard parseCSSIdentifier(chars, &i, limit, allowLeadingDigit: false) else { return false }
            case "[":
                guard parseAttributeSelector(chars, &i, limit) else { return false }
            case ":":
                guard parsePseudoSelector(chars, &i, limit, &context) else { return false }
            default:
                return false
            }
        }

        return i > initial
    }

    private static func parseAttributeSelector(
        _ chars: [Character],
        _ i: inout Int,
        _ limit: Int
    ) -> Bool {
        guard i < limit, chars[i] == "[" else { return false }
        i += 1
        skipWhitespace(chars, &i, limit)

        // Attribute name (optional `ns|` or `*|`)
        if i < limit && chars[i] == "*" && i + 1 < limit && chars[i + 1] == "|" {
            i += 2
        }
        guard parseCSSIdentifier(chars, &i, limit, allowLeadingDigit: false) else { return false }
        if i < limit && chars[i] == "|" && (i + 1 >= limit || chars[i + 1] != "=") {
            i += 1
            guard parseCSSIdentifier(chars, &i, limit, allowLeadingDigit: false) else { return false }
        }

        skipWhitespace(chars, &i, limit)
        guard i < limit else { return false }

        if chars[i] == "]" {
            i += 1
            return true
        }

        // Matcher: `=`, `~=`, `|=`, `^=`, `$=`, `*=`
        let op = chars[i]
        if op == "=" {
            i += 1
        } else if (op == "~" || op == "|" || op == "^" || op == "$" || op == "*")
                    && i + 1 < limit && chars[i + 1] == "="
        {
            i += 2
        } else {
            return false
        }

        skipWhitespace(chars, &i, limit)
        guard i < limit else { return false }

        // Attribute value: quoted string OR valid CSS identifier (rejects unquoted digits like `[id=123]`)
        if chars[i] == "\"" || chars[i] == "'" {
            let quote = chars[i]
            i += 1
            var closed = false
            while i < limit {
                if chars[i] == "\\" {
                    guard i + 1 < limit else { return false }
                    i += 2
                    continue
                }
                if chars[i] == quote {
                    i += 1
                    closed = true
                    break
                }
                i += 1
            }
            guard closed else { return false }
        } else {
            guard parseCSSIdentifier(chars, &i, limit, allowLeadingDigit: false) else { return false }
        }

        skipWhitespace(chars, &i, limit)

        // Optional case-sensitivity flag (`i` / `I` / `s` / `S`)
        if i < limit && (chars[i] == "i" || chars[i] == "I" || chars[i] == "s" || chars[i] == "S") {
            let next = i + 1
            if next < limit && (chars[next].isWhitespace || chars[next] == "]") {
                i += 1
                skipWhitespace(chars, &i, limit)
            }
        }

        guard i < limit, chars[i] == "]" else { return false }
        i += 1
        return true
    }

    private static func parsePseudoSelector(
        _ chars: [Character],
        _ i: inout Int,
        _ limit: Int,
        _ context: inout Context
    ) -> Bool {
        guard i < limit, chars[i] == ":" else { return false }
        i += 1
        let isDoubleColon = i < limit && chars[i] == ":"
        if isDoubleColon {
            i += 1
        }

        let nameStart = i
        guard parseCSSIdentifier(chars, &i, limit, allowLeadingDigit: false) else { return false }
        let name = String(chars[nameStart..<i]).lowercased()

        // Reject known non-standard uBO / ABP / AdGuard pseudo-classes
        if nonStandardPseudoNames.contains(name) || name.hasPrefix("-abp-") {
            return false
        }
        let isFunctional = i < limit && chars[i] == "("
        let isPseudoElement = isDoubleColon || (!isFunctional && ["before", "after", "first-line", "first-letter"].contains(name))
        if isDoubleColon {
            guard supportedPseudoElements.contains(name), !isFunctional else { return false }
        } else {
            guard let takesArgument = supportedPseudoClasses[name], takesArgument == isFunctional else { return false }
        }
        if isPseudoElement && (context.insideHas || context.insideSelectorArgument) { return false }
        if isPseudoElement { context.afterPseudoElement = true }
        if name == "has" && context.insideHas { return false }
        context.names?.append(name)

        // Functional pseudo-class: `:not(...)`, `:is(...)`, `:where(...)`, `:has(...)`, `:nth-child(...)`, etc.
        if isFunctional {
            let openIdx = i
            var depth = 1
            var j = i + 1
            var inSingle = false
            var inDouble = false
            while j < limit && depth > 0 {
                let c = chars[j]
                if c == "\\" {
                    guard j + 1 < limit else { return false }
                    j += 2
                    continue
                }
                if inSingle {
                    if c == "'" { inSingle = false }
                } else if inDouble {
                    if c == "\"" { inDouble = false }
                } else if c == "'" {
                    inSingle = true
                } else if c == "\"" {
                    inDouble = true
                } else if c == "(" {
                    depth += 1
                } else if c == ")" {
                    depth -= 1
                    if depth == 0 { break }
                } else if c == "{" || c == "}" || c == ";" {
                    return false
                }
                j += 1
            }

            guard depth == 0, !inSingle, !inDouble else { return false }
            let argStart = openIdx + 1
            let argEnd = j
            var trimmedArgStart = argStart
            skipWhitespace(chars, &trimmedArgStart, argEnd)
            guard trimmedArgStart < argEnd else { return false }

            // Validate selector-list arguments for standard selector-taking pseudo-classes
            let outerInsideArgument = context.insideSelectorArgument
            context.insideSelectorArgument = true
            defer { context.insideSelectorArgument = outerInsideArgument }
            switch name {
            case "not", "is", "where", "matches", "-webkit-any":
                guard validateSelectorList(chars, start: argStart, end: argEnd, allowLeadingCombinator: false, &context) else {
                    return false
                }
            case "has":
                let outer = context.insideHas
                context.insideHas = true
                defer { context.insideHas = outer }
                guard validateSelectorList(chars, start: argStart, end: argEnd, allowLeadingCombinator: true, &context) else {
                    return false
                }
            case "nth-child", "nth-last-child", "nth-of-type", "nth-last-of-type":
                guard validateNthArgument(chars, start: argStart, end: argEnd, allowsOf: name.hasSuffix("child"), &context) else {
                    return false
                }
            case "dir":
                let value = String(chars[argStart..<argEnd]).trimmingCharacters(in: .whitespaces).lowercased()
                guard value == "ltr" || value == "rtl" else { return false }
            default:
                break
            }

            i = j + 1
        }

        return true
    }

    /// `An+B` (`odd`, `even`, `3`, `-n+3`, `2n + 1`), and for `:nth-child()` / `:nth-last-child()` an
    /// optional `of <selector list>`.
    private static func validateNthArgument(
        _ chars: [Character],
        start: Int,
        end: Int,
        allowsOf: Bool,
        _ context: inout Context
    ) -> Bool {
        var anPlusBEnd = end
        if allowsOf {
            var depth = 0
            var j = start
            while j + 3 < end {
                switch chars[j] {
                case "(", "[": depth += 1
                case ")", "]": depth -= 1
                default:
                    if depth == 0, chars[j].isWhitespace,
                       chars[j + 1].lowercased() == "o", chars[j + 2].lowercased() == "f", chars[j + 3].isWhitespace
                    {
                        guard validateSelectorList(chars, start: j + 4, end: end, allowLeadingCombinator: false, &context) else {
                            return false
                        }
                        anPlusBEnd = j
                        j = end
                        continue
                    }
                }
                j += 1
            }
        }
        let text = String(chars[start..<anPlusBEnd]).trimmingCharacters(in: .whitespaces).lowercased()
        return text.wholeMatch(of: /odd|even|[+-]?[0-9]+|[+-]?[0-9]*n(\s*[+-]\s*[0-9]+)?/) != nil
    }

    private static func parseCSSIdentifier(
        _ chars: [Character],
        _ i: inout Int,
        _ limit: Int,
        allowLeadingDigit: Bool
    ) -> Bool {
        guard i < limit else { return false }
        guard isIdentStart(chars, at: i, limit: limit, allowLeadingDigit: allowLeadingDigit) else {
            return false
        }

        // Handle leading `-` rules: `--foo` ok, `-a` ok, `-\31 ` ok; bare `-` or `-1` invalid
        if chars[i] == "-" {
            i += 1
            guard i < limit else { return false }
            if chars[i] == "-" {
                i += 1
            } else if chars[i] == "\\" {
                guard parseEscape(chars, &i, limit) else { return false }
            } else if isIdentLetter(chars[i]) {
                i += 1
            } else {
                return false
            }
        } else if chars[i] == "\\" {
            guard parseEscape(chars, &i, limit) else { return false }
        } else {
            i += 1
        }

        while i < limit {
            let ch = chars[i]
            if ch == "\\" {
                guard parseEscape(chars, &i, limit) else { return false }
            } else if isIdentChar(ch) {
                i += 1
            } else {
                break
            }
        }
        return true
    }

    private static func parseEscape(_ chars: [Character], _ i: inout Int, _ limit: Int) -> Bool {
        guard i + 1 < limit, chars[i] == "\\" else { return false }
        let next = chars[i + 1]
        if next == "\n" || next == "\r" { return false }
        i += 2
        // Optional up to 5 more hex digits + optional single trailing whitespace for CSS unicode escape
        if isHexDigit(next) {
            var count = 1
            while count < 6 && i < limit && isHexDigit(chars[i]) {
                i += 1
                count += 1
            }
            if i < limit && chars[i] == " " {
                i += 1
            }
        }
        return true
    }

    private static func isIdentStart(
        _ chars: [Character],
        at index: Int,
        limit: Int,
        allowLeadingDigit: Bool
    ) -> Bool {
        let ch = chars[index]
        if ch == "\\" { return index + 1 < limit }
        if ch == "-" {
            guard index + 1 < limit else { return false }
            let next = chars[index + 1]
            return next == "-" || next == "\\" || isIdentLetter(next)
        }
        if allowLeadingDigit && isASCIIDigit(ch) { return true }
        return isIdentLetter(ch)
    }

    private static func isIdentLetter(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else {
            return true // multi-scalar Unicode glyph
        }
        let v = scalar.value
        return (v >= 65 && v <= 90)   // A-Z
            || (v >= 97 && v <= 122)  // a-z
            || v == 95                // _
            || v >= 0x80              // non-ASCII
    }

    private static func isIdentChar(_ ch: Character) -> Bool {
        isIdentLetter(ch) || isASCIIDigit(ch) || ch == "-"
    }

    private static func isASCIIDigit(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
        return scalar.value >= 48 && scalar.value <= 57
    }

    private static func isHexDigit(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
        let v = scalar.value
        return (v >= 48 && v <= 57) || (v >= 65 && v <= 70) || (v >= 97 && v <= 102)
    }

    private static func isExplicitCombinator(_ ch: Character) -> Bool {
        ch == ">" || ch == "+" || ch == "~"
    }

    private static func skipWhitespace(_ chars: [Character], _ i: inout Int, _ limit: Int) {
        while i < limit && chars[i].isWhitespace {
            i += 1
        }
    }
}
