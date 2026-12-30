// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Execution environment flags used to evaluate uBlock Origin `!#if` preprocessor directives.
public struct PreprocessorEnvironment: Equatable, Sendable {
    public var tokens: Set<String>

    /// Standard Safari on Apple platforms (macOS desktop vs iOS/iPadOS mobile).
    ///
    /// Without AdGuard's own tokens (`adguard_app_…`): the rules in those branches are written for AdGuard, and Aspis cannot run them.
    public static func safari(isMobile: Bool) -> PreprocessorEnvironment {
        var set: Set<String> = [
            "env_safari",
            "env_mv3",
            // As uBlock Origin Lite answers: it is uBlock, and the one with the narrower means.
            "ext_ublock",
            "ext_ubol",
            "cap_user_stylesheet",
            "safari"
        ]
        if isMobile {
            set.insert("env_mobile")
        }
        return PreprocessorEnvironment(tokens: set)
    }

    public static var currentPlatformSafari: PreprocessorEnvironment {
        #if os(iOS)
        return .safari(isMobile: true)
        #else
        return .safari(isMobile: false)
        #endif
    }
}

/// Evaluates uBlock Origin `!#if` / `!#else` / `!#endif` directives and extracts header metadata.
public struct FilterPreprocessor: Sendable {
    public struct Result: Sendable {
        public let lines: [String]
        public let isAdblockHeader: Bool
    }

    private struct BranchState {
        let parentActive: Bool
        let conditionMatched: Bool
        var inElse: Bool

        var isActive: Bool {
            parentActive && (inElse ? !conditionMatched : conditionMatched)
        }
    }

    public var environment: PreprocessorEnvironment = .currentPlatformSafari

    /// The line some lists begin with, such as `[Adblock Plus 2.0]` or `[uBlock Origin]`. It is no rule.
    public static func isHeader(_ line: String) -> Bool { line.hasPrefix("[Adblock") || line.hasPrefix("[uBlock") }

    /// What the lines at the top of a list say about it. Stops at the first rule, because a list can have 80,000.
    public static func extractMetadata(from rawText: String) -> FilterListMetadata {
        var metadata = FilterListMetadata()
        var inspectedLines = 0
        rawText.enumerateLines { rawLine, stop in
            inspectedLines += 1
            if inspectedLines > 120 {
                stop = true
                return
            }
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || Self.isHeader(trimmed) {
                return
            }
            if trimmed.hasPrefix("!#") {
                stop = true
                return
            }
            if trimmed.hasPrefix("!") {
                Self.parseHeaderField(trimmed, into: &metadata)
                return
            }
            stop = true
        }
        return metadata
    }

    public func process(_ rawText: String) -> Result {
        var activeLines: [String] = []
        var stack: [BranchState] = []

        var inHeader = true
        var isAdblockHeader = false

        rawText.enumerateLines { rawLine, _ in
            var trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            // Foundation returns bridged strings, which the parser would walk several times slower.
            trimmed.makeContiguousUTF8()

            if trimmed.hasPrefix("!#") {
                handleDirective(trimmed, stack: &stack)
                return
            }

            guard stack.last?.isActive ?? true else { return }

            if inHeader {
                if Self.isHeader(trimmed) {
                    isAdblockHeader = true
                    return
                }
                if trimmed.isEmpty || trimmed.hasPrefix("!") { return }
                inHeader = false
            }

            activeLines.append(trimmed)
        }

        return Result(lines: activeLines, isAdblockHeader: isAdblockHeader)
    }

    private func handleDirective(_ directive: String, stack: inout [BranchState]) {
        let body = directive.dropFirst(2) // strip "!#"
        if let expr = stripKeyword("if", from: body) {
            let parentActive = stack.last?.isActive ?? true
            let matched = parentActive ? evaluateExpression(expr) : false
            stack.append(BranchState(parentActive: parentActive, conditionMatched: matched, inElse: false))
        } else if isStandaloneKeyword("else", in: body) {
            guard !stack.isEmpty else { return }
            stack[stack.count - 1].inElse = true
        } else if isStandaloneKeyword("endif", in: body) {
            if !stack.isEmpty {
                stack.removeLast()
            }
        }
    }

    /// Matches `<keyword><whitespace><rest>` (handling both spaces and tabs).
    private func stripKeyword(_ keyword: String, from body: Substring) -> String? {
        guard body.hasPrefix(keyword) else { return nil }
        let after = body.dropFirst(keyword.count)
        guard let first = after.first, first.isWhitespace else { return nil }
        return after.trimmingCharacters(in: .whitespaces)
    }

    private func isStandaloneKeyword(_ keyword: String, in body: Substring) -> Bool {
        guard body.hasPrefix(keyword) else { return false }
        let after = body.dropFirst(keyword.count)
        return after.isEmpty || after.first?.isWhitespace == true
    }

    private static func parseHeaderField(_ line: String, into metadata: inout FilterListMetadata) {
        let body = line.dropFirst().trimmingCharacters(in: .whitespaces)
        guard let colon = body.firstIndex(of: ":") else { return }
        let key = body[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
        let value = body[body.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return }

        switch key {
        case "title":
            metadata.title = metadata.title ?? value
        case "version":
            metadata.version = metadata.version ?? value
        case "expires":
            metadata.expiresSeconds = metadata.expiresSeconds ?? FilterListMetadata.parseExpires(value)
        case "diff-path":
            metadata.diffPath = metadata.diffPath ?? value
        case "diff-expires":
            metadata.diffExpiresSeconds = metadata.diffExpiresSeconds ?? FilterListMetadata.parseExpires(value)
        default:
            break
        }
    }

    /// Evaluates simple boolean expressions with `!`, `&&`, `||`, and parentheses. One with hundreds of parts is no real one, and could be
    /// nested so deep that it ends the app.
    func evaluateExpression(_ expression: String) -> Bool {
        let tokens = tokenize(expression)
        guard (1...100).contains(tokens.count) else { return false }
        var index = 0
        return parseOr(tokens, &index)
    }

    private enum ExprToken: Equatable {
        case ident(String)
        case not
        case and
        case or
        case lparen
        case rparen
    }

    private func tokenize(_ input: String) -> [ExprToken] {
        var result: [ExprToken] = []
        let chars = Array(input)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c.isWhitespace {
                i += 1
            } else if c == "!" {
                result.append(.not)
                i += 1
            } else if c == "(" {
                result.append(.lparen)
                i += 1
            } else if c == ")" {
                result.append(.rparen)
                i += 1
            } else if c == "&", i + 1 < chars.count, chars[i + 1] == "&" {
                result.append(.and)
                i += 2
            } else if c == "|", i + 1 < chars.count, chars[i + 1] == "|" {
                result.append(.or)
                i += 2
            } else {
                var ident = ""
                while i < chars.count {
                    let ch = chars[i]
                    if ch.isLetter || ch.isNumber || ch == "_" || ch == "-" || ch == "." {
                        ident.append(ch)
                        i += 1
                    } else {
                        break
                    }
                }
                if !ident.isEmpty {
                    result.append(.ident(ident))
                } else {
                    i += 1
                }
            }
        }
        return result
    }

    private func parseOr(_ tokens: [ExprToken], _ index: inout Int) -> Bool {
        var lhs = parseAnd(tokens, &index)
        while index < tokens.count, tokens[index] == .or {
            index += 1
            let rhs = parseAnd(tokens, &index)
            lhs = lhs || rhs
        }
        return lhs
    }

    private func parseAnd(_ tokens: [ExprToken], _ index: inout Int) -> Bool {
        var lhs = parseUnary(tokens, &index)
        while index < tokens.count, tokens[index] == .and {
            index += 1
            let rhs = parseUnary(tokens, &index)
            lhs = lhs && rhs
        }
        return lhs
    }

    private func parseUnary(_ tokens: [ExprToken], _ index: inout Int) -> Bool {
        if index < tokens.count, tokens[index] == .not {
            index += 1
            return !parseUnary(tokens, &index)
        }
        return parsePrimary(tokens, &index)
    }

    private func parsePrimary(_ tokens: [ExprToken], _ index: inout Int) -> Bool {
        guard index < tokens.count else { return false }
        switch tokens[index] {
        case .lparen:
            index += 1
            let val = parseOr(tokens, &index)
            if index < tokens.count, tokens[index] == .rparen {
                index += 1
            }
            return val
        case .ident(let name):
            index += 1
            if name == "true" { return true }
            if name == "false" { return false }
            return environment.tokens.contains(name)
        default:
            index += 1
            return false
        }
    }
}
