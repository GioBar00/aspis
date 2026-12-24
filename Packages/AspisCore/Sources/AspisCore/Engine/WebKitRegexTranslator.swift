// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Translates uBlock Origin / ABP URL patterns into WebKit Content Blocker–valid ASCII subset regexes.
///
/// WebKit's Content Blocker NFA/DFA compiler enforces strict constraints:
/// - Printable ASCII only (`0x20...0x7E`)
/// - No lookarounds (`(?=`, `(?!`, `(?<=`, `(?<!`), no non-capturing groups `(?:`
/// - No backreferences (`\1`), no non-greedy quantifiers (`*?`, `+?`, `??`)
/// - No bounded quantifiers (`{m,n}`), no alternation (`|`): `URLRegexExpansion` writes them out
/// - `^` anchor only at start, `$` anchor only at end
/// - Strict quantifier/range grammar (no `a++`, `a**`, `*foo`, `[z-a]`, `[a-\d]`)
/// - No `\d`, `\w`, `\s` shorthand classes (lowered here to explicit printable ASCII classes)
public enum WebKitRegexTranslator {
    public enum TranslationResult: Equatable, Sendable {
        /// Expressions that together match what the pattern matches; only regular expressions with alternatives give several.
        case regexes([String])
        case unsupported(SkipReason)

        static func regex(_ expression: String) -> TranslationResult { .regexes([expression]) }
    }

    /// Standard WebKit domain anchor prefix matching `http://`, `https://`, `ws://`, `wss://`
    /// plus optional subdomains, disallowing `?` and `#` before the host boundary.
    private static let domainAnchorPrefix = "^[^:]+://+([^:/?#]+\\.)?"

    /// Separator class replacing ABP/uBO `^` (matches `:`, `/`, `?`, `#`, `&`, `=`, etc.).
    private static let separatorClass = "[^a-zA-Z0-9_.%-]"

    public static func translate(pattern: String, isRegex: Bool) -> TranslationResult {
        if pattern.isEmpty || pattern == "*" {
            return .regex(".*")
        }

        if isRegex {
            guard isPrintableASCII(pattern) else {
                return .unsupported(.nonASCIIDomainOrPattern)
            }
            let inner = String(pattern.dropFirst().dropLast())
            return sanitizeRawRegex(inner)
        }

        return translateFilterPattern(pattern)
    }

    /// Translates a bare domain (from a hosts file or `||domain^` rule) into a fast WebKit regex.
    public static func regexForDomain(_ domain: String) -> String? {
        guard let normalized = DomainNormalizer.normalizeDomain(domain, allowIPv4: true) else {
            return nil
        }
        let escaped = escapeRegexLiterals(normalized)
        // WebKit normalizes every HTTP(S) request URL to include at least `/` after host,
        // so `[:/?#]` cleanly terminates the domain without allowing `$` inside a group.
        return "\(domainAnchorPrefix)\(escaped)[:/?#]"
    }

    /// Like `regexForDomain`, for a host that is already normalized or a bare suffix (`com`).
    static func regexForHostOrSuffix(_ host: String) -> String { startOfAddress(on: host) + "[:/?#]" }

    /// Matches an address on `host` or below it, up to the end of the host's name.
    static func startOfAddress(on host: String) -> String { domainAnchorPrefix + escapeRegexLiterals(host) }

    /// Extracts a pure domain from a `||example.com^` or `||example.com` pattern when possible
    /// (used to populate the Layer 3 DNS domain set and honor DNS `@@` / `$badfilter` rules).
    public static func extractPureDomain(from pattern: String) -> String? {
        guard pattern.hasPrefix("||") else { return nil }
        var body = pattern.dropFirst(2)
        if body.hasSuffix("^") || body.hasSuffix("/") {
            body = body.dropLast()
        }
        guard !body.isEmpty,
              !body.containsAny(of: "/*^?#:"),
              body.containsAny(of: ".")
        else {
            return nil
        }
        return DomainNormalizer.normalizeDomain(String(body))
    }

    /// The host that a `||host…` pattern is about, whatever path follows it.
    static func anchoredHost(of pattern: String) -> String? {
        guard pattern.hasPrefix("||") else { return nil }
        let body = pattern.dropFirst(2)
        let end = body.firstIndex { "^/:?|*".contains($0) } ?? body.endIndex
        let host = body[..<end]
        guard host.containsAny(of: "."), end == body.endIndex || body[end] != "*" else { return nil }
        return DomainNormalizer.normalizeDomain(String(host))
    }

    // MARK: - Pattern Translation

    private static func translateFilterPattern(_ pattern: String) -> TranslationResult {
        var working = pattern[...]
        var result = ""
        let isDomainAnchored = working.hasPrefix("||")

        if isDomainAnchored {
            result += domainAnchorPrefix
            working = working.dropFirst(2)
        } else if working.hasPrefix("|") {
            result += "^"
            working = working.dropFirst()
        }

        let hasEndAnchor = working.hasSuffix("|")
        if hasEndAnchor {
            working = working.dropLast()
        }

        // Drop redundant leading/trailing `*` when not anchored
        while working.hasPrefix("*") && result.isEmpty {
            working = working.dropFirst()
        }
        while working.hasSuffix("*") && !hasEndAnchor {
            working = working.dropLast()
        }

        if working.isEmpty {
            return .regex(".*")
        }

        // Convert non-ASCII hostnames in `||münchen.example^` or `||münchen.example/ads.js` to RFC 3492 Punycode
        var effectiveWorking = String(working)
        if !isPrintableASCII(effectiveWorking) {
            guard isDomainAnchored, let punycoded = punycodeLeadingHost(in: effectiveWorking) else {
                return .unsupported(.nonASCIIDomainOrPattern)
            }
            effectiveWorking = punycoded
        }

        // Special fast-path: pure `||example.com^` (domain anchor + single domain + separator at end, no `|`/`?`/`#`)
        if isDomainAnchored, !hasEndAnchor, effectiveWorking.hasSuffix("^") {
            let candidate = effectiveWorking.dropLast()
            if !candidate.isEmpty, !candidate.containsAny(of: "*/^?#:") {
                result += escapeRegexLiterals(String(candidate))
                result += "[:/?#]"
                return validateFinalRegex(result)
            }
        }

        let bytes = Array(effectiveWorking.utf8)
        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            switch b {
            case 42: // '*'
                if !result.hasSuffix(".*") {
                    result += ".*"
                }
            case 94: // '^'
                if i == bytes.count - 1 {
                    if hasEndAnchor {
                        // `...^|` -> optional separator right at end of URL
                        result += "\(separatorClass)?$"
                        return validateFinalRegex(result)
                    } else {
                        // Trailing `^` matches a separator OR end-of-URL (e.g. `||example.com/ads.js^`
                        // must match both `https://example.com/ads.js` and `https://example.com/ads.js?v=1`)
                        result += "(\(separatorClass).*)?$"
                        return validateFinalRegex(result)
                    }
                } else {
                    result += separatorClass
                }
            case 46, 43, 63, 40, 41, 91, 93, 123, 125, 92, 36, 124:
                // . + ? ( ) [ ] { } \ $ |
                result.append("\\")
                result.append(Character(UnicodeScalar(b)))
            default:
                result.append(Character(UnicodeScalar(b)))
            }
            i += 1
        }

        if hasEndAnchor {
            result.append("$")
        }

        return validateFinalRegex(result)
    }

    /// Converts the hostname segment of a `||<host><rest>` pattern to RFC 3492 Punycode if non-ASCII.
    /// Returns `nil` if the non-ASCII characters appear in the path/query instead of the host.
    private static func punycodeLeadingHost(in patternBody: String) -> String? {
        let splitIndex = patternBody.firstIndex(where: {
            $0 == "/" || $0 == "^" || $0 == "?" || $0 == "#" || $0 == ":" || $0 == "*"
        }) ?? patternBody.endIndex

        let hostPart = String(patternBody[..<splitIndex])
        let restPart = String(patternBody[splitIndex...])

        guard !hostPart.isEmpty, isPrintableASCII(restPart) else { return nil }
        return DomainNormalizer.normalizeDomain(hostPart).map { $0 + restPart }
    }

    // MARK: - Regular Expressions

    private static func sanitizeRawRegex(_ raw: String) -> TranslationResult {
        guard !raw.isEmpty else { return .unsupported(.emptyPattern) }
        guard isPrintableASCII(raw) else { return .unsupported(.nonASCIIDomainOrPattern) }
        guard let expressions = URLRegexExpansion.expand(raw),
              expressions.allSatisfy({ validateFinalRegex($0) == .regex($0) })
        else { return .unsupported(.unsupportedRegex) }
        return .regexes(expressions)
    }

    /// Parses and validates `[...]` character classes, lowering `\d`/`\w`/`\s` safely and rejecting
    /// empty classes (`[]`, `[^]`), reversed ranges (`[z-a]`), and invalid shorthand ranges (`[a-\d]`).
    static func parseAndValidateCharClass(
        _ bytes: [UInt8],
        startingAt start: Int
    ) -> ([UInt8], Int)? {
        guard start < bytes.count, bytes[start] == 91 else { return nil }
        var out: [UInt8] = [91]
        var i = start + 1
        var itemCount = 0

        if i < bytes.count && bytes[i] == 94 { // '^'
            out.append(94)
            i += 1
        }

        enum PreviousToken {
            case none
            case singleChar(UInt8)
            case rangeOrShorthand
        }

        var prev: PreviousToken = .none

        while i < bytes.count {
            let b = bytes[i]
            if b == 93 { // ']'
                guard itemCount > 0 else { return nil } // rejects `[]` and `[^]`
                out.append(93)
                return (out, i + 1)
            }

            // Check for range `-` between two atoms (literal `-` if first item or right before `]`)
            if b == 45, case .singleChar(let lowByte) = prev, i + 1 < bytes.count, bytes[i + 1] != 93 {
                // Parse right endpoint of range
                let rightIdx = i + 1
                let highByte: UInt8
                let rightBytes: [UInt8]
                let nextAfterRight: Int

                if bytes[rightIdx] == 92 { // '\'
                    guard rightIdx + 1 < bytes.count else { return nil }
                    let esc = bytes[rightIdx + 1]
                    // Shorthand classes (`\d`, `\w`, `\s`) and unsupported escapes CANNOT be range endpoints!
                    switch esc {
                    case 100, 119, 115, 68, 87, 83, 98, 66, 112, 80, 117, 120, 99, 107,
                         48, 49, 50, 51, 52, 53, 54, 55, 56, 57,
                         110, 114, 116, 102, 118:
                        return nil
                    default:
                        highByte = esc
                        rightBytes = [92, esc]
                        nextAfterRight = rightIdx + 2
                    }
                } else {
                    highByte = bytes[rightIdx]
                    rightBytes = [highByte]
                    nextAfterRight = rightIdx + 1
                }

                // Reject reversed ranges like `[z-a]` or `[9-0]`
                guard lowByte <= highByte else { return nil }

                out.append(45) // '-'
                out.append(contentsOf: rightBytes)
                prev = .rangeOrShorthand
                i = nextAfterRight
                continue
            }

            if b == 92 { // '\'
                guard i + 1 < bytes.count else { return nil }
                let esc = bytes[i + 1]
                switch esc {
                case 100: // \d
                    out.append(contentsOf: "0-9".utf8)
                    prev = .rangeOrShorthand
                case 119: // \w
                    out.append(contentsOf: "a-zA-Z0-9_".utf8)
                    prev = .rangeOrShorthand
                case 115: // \s -> space only (printable ASCII)
                    out.append(32)
                    prev = .rangeOrShorthand
                case 68, 87, 83, 98, 66, 112, 80, 117, 120, 99, 107,
                     48, 49, 50, 51, 52, 53, 54, 55, 56, 57,
                     110, 114, 116, 102, 118:
                    return nil
                default:
                    out.append(92)
                    out.append(esc)
                    prev = .singleChar(esc)
                }
                itemCount += 1
                i += 2
                continue
            }

            // Reject invalid chained range like `[a-z-0]` where `-` follows a range/shorthand
            if b == 45, case .rangeOrShorthand = prev, i + 1 < bytes.count, bytes[i + 1] != 93 {
                return nil
            }

            out.append(b)
            prev = .singleChar(b)
            itemCount += 1
            i += 1
        }

        // Unclosed `[`
        return nil
    }

    private static func validateFinalRegex(_ regex: String) -> TranslationResult {
        guard !regex.isEmpty, regex.utf8.count <= 2_048 else {
            return .unsupported(.unsupportedRegex)
        }
        guard isPrintableASCII(regex) else {
            return .unsupported(.nonASCIIDomainOrPattern)
        }
        if regex.containsText("()") || regex.containsText("[]") || regex.containsText("[^]") {
            return .unsupported(.unsupportedRegex)
        }
        return .regex(regex)
    }

    private static func escapeRegexLiterals(_ input: String) -> String {
        var output: [UInt8] = []
        output.reserveCapacity(input.utf8.count + 8)
        for b in input.utf8 {
            switch b {
            case 46, 43, 42, 63, 94, 36, 40, 41, 91, 93, 123, 125, 124, 92:
                output.append(92)
                output.append(b)
            default:
                output.append(b)
            }
        }
        return String(decoding: output, as: UTF8.self)
    }

    public static func isPrintableASCII(_ string: String) -> Bool {
        for byte in string.utf8 {
            if byte < 0x20 || byte > 0x7E {
                return false
            }
        }
        return true
    }
}
