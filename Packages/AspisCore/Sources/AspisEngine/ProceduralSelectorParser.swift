// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Takes apart the selectors that CSS alone cannot express, as uBlock Origin, AdGuard and Adblock Plus write them. Each becomes plain
/// selectors and steps, which `procedural.js` follows in the page:
/// - `article:has-text(Sponsored) > .ad-badge` is `article`, `has-text` and `select("> .ad-badge")`.
/// - `:matches-path(/article) .paywall` is `.paywall`, and `matches-path` as its first step.
/// - `li:has(> a:has-text(Ad))` is `li` and the step `has`, which has steps of its own.
struct ProceduralSelectorParser {
    private enum Token {
        case css(String)
        case step(CompiledProceduralStep)
    }

    /// Other names of the same operators.
    private static let operators: [String: String] = [
        "has-text": "has-text", "contains": "has-text", "-abp-contains": "has-text",
        "upward": "upward", "nth-ancestor": "upward",
        "xpath": "xpath", "others": "others", "min-text-length": "min-text-length",
        "matches-css": "matches-css", "matches-css-before": "matches-css", "matches-css-after": "matches-css",
        "matches-attr": "matches-attr", "matches-path": "matches-path", "matches-media": "matches-media",
        "remove": "remove", "remove-attr": "remove-attr", "remove-class": "remove-class", "style": "style",
        "has": "has", "-abp-has": "has", "if": "has", "not": "not", "if-not": "not"
    ]
    private static let actions: Set<String> = ["remove", "remove-attr", "remove-class", "style"]
    /// They tell something about the whole page, so they can stand before the selector.
    private static let pageConditions: Set<String> = ["matches-path", "matches-media"]

    private let chars: [Character]
    private var position = 0
    private var depth = 0

    /// The selectors in a list, any of which has to match. Nil for what Aspis: Extra cannot do, and for what would hide the whole page.
    static func chains(of selector: String) -> [CompiledProceduralChain]? {
        var parser = Self(chars: Array(selector.trimmingCharacters(in: .whitespacesAndNewlines)))
        guard let chains = parser.readList(isNested: false), parser.position == parser.chars.count else { return nil }
        return chains
    }

    /// The text that an element must contain: `'text'` is the text without the quotes, and `\'text\'` with them. Patterns stay as they are.
    private static func unquoted(_ text: String) -> String {
        guard !text.hasPrefix("/") else { return text }
        for quote in ["'", "\""] where text.count > 2 && text.hasPrefix(quote) && text.hasSuffix(quote) {
            return String(text.dropFirst().dropLast())
        }
        return ["'", "\"", "(", ")"].reduce(text) { $0.replacing("\\" + $1, with: $1) }
    }

    // MARK: - Reading

    /// Up to the end, or inside another selector up to the parenthesis that closes it.
    private mutating func readList(isNested: Bool) -> [CompiledProceduralChain]? {
        var parts: [[Token]] = [[]]
        var css = ""
        func flush() {
            if !css.isEmpty { parts[parts.count - 1].append(.css(css)) }
            css = ""
        }
        reading: while position < chars.count {
            let character = chars[position]
            switch character {
            case ")":
                guard isNested else { return nil }
                break reading
            case ",":
                flush()
                parts.append([])
                position += 1
            case "\\":
                guard position + 1 < chars.count else { return nil }
                css += String(chars[position...position + 1])
                position += 2
            case "\"", "'", "[", "(":
                guard let end = endOfBlock(at: position) else { return nil }
                css += String(chars[position..<end])
                position = end
            case ":":
                guard let name = operatorName(at: position + 1) else {
                    css.append(character)
                    position += 1
                    continue
                }
                position += name.count + 2
                switch readOperator(named: name) {
                case .css(let native): css += native
                case .step(let step):
                    flush()
                    parts[parts.count - 1].append(.step(step))
                case nil: return nil
                }
            default:
                css.append(character)
                position += 1
            }
        }
        flush()
        return Self.chains(of: parts, isNested: isNested)
    }

    /// `has-text` for `has-text(…`.
    private func operatorName(at start: Int) -> String? {
        var end = start
        while end < chars.count, chars[end] == "-" || (chars[end].isASCII && chars[end].isLetter) { end += 1 }
        guard end > start, end < chars.count, chars[end] == "(" else { return nil }
        let name = String(chars[start..<end])
        return Self.operators[name] == nil ? nil : name
    }

    /// The operator whose argument begins here, to behind its closing parenthesis. A `:has()` or `:not()` that WebKit understands by
    /// itself stays a part of the selector. Nil if it is wrong.
    private mutating func readOperator(named name: String) -> Token? {
        guard let op = Self.operators[name] else { return nil }
        if op == "has" || op == "not" {
            let start = position
            depth += 1
            defer { depth -= 1 }
            guard depth <= SelectorNesting.limit, let inner = readList(isNested: true), position < chars.count else { return nil }
            let native = ":\(op)(\(String(chars[start..<position])))"
            position += 1
            if Self.isValid(native) { return .css(native) }
            guard !inner.contains(where: { chain in chain.steps.contains { Self.actions.contains($0.op) } }) else { return nil }
            return .step(CompiledProceduralStep(op: op, inner: inner))
        }
        guard let end = endOfArgument(from: position) else { return nil }
        let argument = String(chars[position..<end]).trimmingCharacters(in: .whitespaces)
        position = end + 1
        return Self.checked(op, name: name, argument: argument).map { .step(CompiledProceduralStep(op: op, arg: $0)) }
    }

    /// The closing parenthesis of an argument that is a pattern, a text or a declaration. Within a pattern, no parenthesis counts.
    private func endOfArgument(from start: Int) -> Int? {
        var first = start
        while first < chars.count, chars[first].isWhitespace { first += 1 }
        if first < chars.count, chars[first] == "/", let end = endOfPattern(from: first) { return end }

        var depth = 1
        var index = first
        while index < chars.count {
            switch chars[index] {
            case "\\": index += 1
            // Only at the start: elsewhere it can be an apostrophe.
            case "\"", "'":
                if index == first || depth > 1 { index = (endOfQuote(at: index) ?? index + 1) - 1 }
            case "(": depth += 1
            case ")":
                depth -= 1
                if depth == 0 { return index }
            default: break
            }
            index += 1
        }
        return nil
    }

    /// The parenthesis after `/pattern/flags`. Nil if this is a path such as `/news` instead.
    private func endOfPattern(from start: Int) -> Int? {
        var index = start + 1
        var isInSet = false
        while index < chars.count {
            switch chars[index] {
            case "\\": index += 1
            case "[": isInSet = true
            case "]": isInSet = false
            case "/" where !isInSet:
                var end = index + 1
                while end < chars.count, chars[end].isLetter || chars[end].isWhitespace { end += 1 }
                if end < chars.count, chars[end] == ")" { return end }
            default: break
            }
            index += 1
        }
        return nil
    }

    /// Behind the quote, bracket or parenthesis that closes the one here.
    private func endOfBlock(at start: Int, depth: Int = 1) -> Int? {
        guard chars[start] == "[" || chars[start] == "(" else { return endOfQuote(at: start) }
        guard depth <= SelectorNesting.limit else { return nil }
        let close: Character = chars[start] == "[" ? "]" : ")"
        var index = start + 1
        while index < chars.count {
            switch chars[index] {
            case close: return index + 1
            case "\\": index += 2
            case "\"", "'", "[", "(":
                guard let end = endOfBlock(at: index, depth: depth + 1) else { return nil }
                index = end
            default: index += 1
            }
        }
        return nil
    }

    private func endOfQuote(at start: Int) -> Int? {
        var index = start + 1
        while index < chars.count {
            if chars[index] == chars[start] { return index + 1 }
            index += chars[index] == "\\" ? 2 : 1
        }
        return nil
    }

    // MARK: - Checking

    /// The argument as `procedural.js` expects it, or nil if it is wrong.
    private static func checked(_ op: String, name: String, argument: String) -> String? {
        switch op {
        case "remove", "others":
            return argument.isEmpty ? "" : nil
        case "has-text":
            return argument.isEmpty ? nil : unquoted(argument)
        case "xpath":
            return argument.isEmpty ? nil : unquoted(argument)
        case "upward":
            if let levels = Int(argument) { return levels > 0 ? argument : nil }
            return CSSSelectorValidator.isValidWebKitSelector(argument) ? argument : nil
        case "min-text-length":
            return Int(argument) == nil ? nil : argument
        case "matches-css":
            guard argument.contains(":") else { return nil }
            return name == op ? argument : "\(name.dropFirst("matches-css-".count)), \(argument)"
        case "style":
            // A list may change how a part looks, but not make the page load something.
            let isSafe = argument.contains(":") && argument.firstRange(of: /url\(|image-set\(|\\|\/\s*[\/*]/.ignoresCase()) == nil
            return isSafe ? argument : nil
        default:
            return argument.isEmpty ? nil : argument
        }
    }

    // MARK: - Putting together

    private static func chains(of parts: [[Token]], isNested: Bool) -> [CompiledProceduralChain]? {
        // `.a, .b:has-text(Ad)` looks for the text in both, as in uBlock Origin.
        let isPlainUntilTheLast = parts.dropLast().allSatisfy { part in part.allSatisfy { if case .css = $0 { true } else { false } } }
        if parts.count > 1, isPlainUntilTheLast, case .css(let last) = parts[parts.count - 1].first {
            let others = parts.dropLast().compactMap { part in if case .css(let css) = part.first { css } else { nil } }
            guard others.count == parts.count - 1 else { return nil }
            let list = (others + [last]).joined(separator: ",")
            return chain(of: [.css(list)] + parts[parts.count - 1].dropFirst(), isNested: isNested).map { [$0] }
        }
        // `.a:has-text(Ad), .b:upward(1):remove()`: what is done with the last is done with all.
        var chains: [CompiledProceduralChain] = []
        for part in parts {
            guard let chain = chain(of: part, isNested: isNested) else { return nil }
            chains.append(chain)
        }
        guard let action = chains.last?.steps.last, actions.contains(action.op) else { return chains }
        return chains.map { chain in
            chain.steps.last.map { actions.contains($0.op) } == true
                ? chain : CompiledProceduralChain(baseSelector: chain.baseSelector, steps: chain.steps + [action])
        }
    }

    private static func chain(of part: [Token], isNested: Bool) -> CompiledProceduralChain? {
        var tokens = part[...]
        var steps: [CompiledProceduralStep] = []
        while let first = tokens.first {
            if case .css(let css) = first, css.allSatisfy(\.isWhitespace) { tokens.removeFirst(); continue }
            guard case .step(let step) = first, isAboutThePage(step) else { break }
            steps.append(step)
            tokens.removeFirst()
        }

        var base = ""
        if case .css(let css) = tokens.first {
            base = completed(css, isLast: tokens.count == 1).trimmingCharacters(in: .whitespaces)
            guard isValid(isNested ? withoutCombinator(base) : base) else { return nil }
            tokens.removeFirst()
        } else if !isNested {
            // Without a selector the steps begin with the whole page. Only `:xpath(…)` finds its elements by itself.
            guard steps.isEmpty, case .step(let step) = tokens.first, step.op == "xpath" else { return nil }
        }

        while let token = tokens.popFirst() {
            if let last = steps.last, actions.contains(last.op) { return nil }
            switch token {
            case .step(let step):
                steps.append(step)
            case .css(let css):
                if tokens.isEmpty, css.allSatisfy(\.isWhitespace) { continue }
                guard let step = selection(completed(css, isLast: tokens.isEmpty)) else { return nil }
                steps.append(step)
            }
        }
        return CompiledProceduralChain(baseSelector: base, steps: steps)
    }

    /// Whether the step says something about the page, not about an element: `:matches-path(…)` or `:not(:matches-path(…))`.
    private static func isAboutThePage(_ step: CompiledProceduralStep) -> Bool {
        if pageConditions.contains(step.op) { return true }
        guard step.op == "not", let inner = step.inner else { return false }
        return inner.allSatisfy { $0.baseSelector.isEmpty && !$0.steps.isEmpty && $0.steps.allSatisfy(isAboutThePage) }
    }

    /// `div > ` before an operator is `div > *`: the operator is about any element there.
    private static func completed(_ css: String, isLast: Bool) -> String {
        guard !isLast, let last = css.last, last.isWhitespace || ">+~".contains(last) else { return css }
        return css + "*"
    }

    /// The step for the selector after an operator. `> .b` and ` .b` look inside the element, `+ .b` beside it, and `.b` or `:has(img)`
    /// without a space tell more about the element itself.
    private static func selection(_ css: String) -> CompiledProceduralStep? {
        let selector = css.trimmingCharacters(in: .whitespaces)
        let isAboutTheElement = css.first?.isWhitespace == false && withoutCombinator(selector) == selector
        guard isValid(isAboutTheElement ? "*" + selector : withoutCombinator(selector)) else { return nil }
        return CompiledProceduralStep(op: isAboutTheElement ? "narrow" : "select", arg: selector)
    }

    private static func withoutCombinator(_ selector: String) -> String {
        guard let first = selector.first, ">+~".contains(first) else { return selector }
        return selector.dropFirst().trimmingCharacters(in: .whitespaces)
    }

    private static func isValid(_ selector: String) -> Bool { CSSSelectorValidator.isValidWebKitSelector(selector) }
}
