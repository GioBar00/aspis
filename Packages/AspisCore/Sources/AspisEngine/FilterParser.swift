// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

public import AspisRuleSlots
import Foundation

/// Parses uBlock Origin, Adblock Plus, and Hosts-format filter lists into typed `ParsedFilterList` IR.
public struct FilterParser: Sendable {
    public let environment: PreprocessorEnvironment

    private static let proceduralOperators: [String] = [
        ":has-text(",
        ":upward(",
        ":xpath(",
        ":matches-css(",
        ":matches-css-before(",
        ":matches-css-after(",
        ":matches-path(",
        ":matches-attr(",
        ":matches-prop(",
        ":matches-media(",
        ":min-text-length(",
        ":watch-attr(",
        ":others(",
        ":nth-ancestor(",
        ":remove(",
        ":remove-attr(",
        ":remove-class(",
        ":style(",
        ":-abp-contains(",
        ":-abp-has(",
        ":-abp-properties(",
        ":contains("
    ]

    private static let ignoredHosts: Set<String> = [
        "localhost",
        "localhost.localdomain",
        "local",
        "broadcasthost",
        "ip6-localhost",
        "ip6-loopback",
        "ip6-localnet",
        "ip6-mcastprefix",
        "ip6-allnodes",
        "ip6-allrouters",
        "ip6-allhosts",
        "0.0.0.0"
    ]

    /// The options that name a resource type. With `~` in front they leave the type out.
    private static let resourceTypeOptions: [String: ResourceType] = [
        "script": .script,
        "image": .image,
        "stylesheet": .styleSheet, "css": .styleSheet,
        "xmlhttprequest": .fetch, "xhr": .fetch, "fetch": .fetch,
        "font": .font,
        "media": .media,
        "popup": .popup,
        "ping": .ping, "beacon": .ping,
        "websocket": .websocket,
        "other": .other, "object": .other, "object-subrequest": .other
    ]

    /// Every option of uBlock Origin and AdGuard, also those Aspis has no use for: they tell where the options of a rule begin.
    private static let optionNames: Set<String> = Set(resourceTypeOptions.keys).union([
        "important", "badfilter", "match-case", "reason", "all", "document", "doc", "subdocument", "frame", "popunder",
        "third-party", "3p", "first-party", "1p", "strict3p", "strict1p",
        "domain", "from", "to", "denyallow", "ipaddress", "method", "header", "app", "network",
        "inline-script", "inline-font", "empty", "mp4", "webrtc", "genericblock", "generichide", "ghide", "specifichide", "shide", "elemhide", "ehide",
        "content", "jsinject", "urlblock", "extension", "stealth", "cname", "cookie", "hls", "jsonprune", "xmlprune",
        "csp", "permissions", "redirect", "redirect-rule", "rewrite", "removeparam", "queryprune", "removeheader", "replace", "uritransform", "urlskip"
    ])

    public init(environment: PreprocessorEnvironment = .currentPlatformSafari) {
        self.environment = environment
    }

    public func parse(
        _ rawText: String,
        listID: String,
        slot: ContentBlockerSlot
    ) -> ParsedFilterList {
        let processed = FilterPreprocessor(environment: environment).process(rawText)
        var list = ParsedFilterList(listID: listID, slot: slot)

        for line in processed.lines {
            if line.isEmpty || line.hasPrefix("!") || FilterPreprocessor.isHeader(line) {
                continue
            }
            // A comment as in hosts files. `##.ad` also begins with a `#`.
            if line.hasPrefix("#"), !Self.cosmeticSeparators.contains(where: { line.hasPrefix($0.text) }) {
                continue
            }

            // 1. Check hosts-file entry (`0.0.0.0 a.com b.com` or `127.0.0.1 tracker.example`)
            if let hosts = parseHostsEntry(line) {
                list.hostRules += hosts.map { HostRule(domain: $0, slot: slot) }
                continue
            }

            // 2. Check AdGuard HTML filtering (`$$` / `$@$`) before cosmetic / network parsing
            if isAdGuardHTMLFilter(line) {
                list.skip(line, .htmlFilter)
                continue
            }

            // 3. Check cosmetic / scriptlet / HTML / AdGuard extended filters
            if let (separator, range) = findCosmeticSeparator(in: line) {
                classifyCosmeticOrScriptlet(line: line, separator: separator, range: range, into: &list)
                continue
            }

            // A line with nothing but a name is a website only in lists of names. In a filter list it is part of an address.
            if !processed.isAdblockHeader,
               let normalized = DomainNormalizer.normalizePlainDomainLine(line),
               !Self.ignoredHosts.contains(normalized)
            {
                list.hostRules.append(HostRule(domain: normalized, slot: slot))
                continue
            }

            // 5. Parse as uBO / ABP network filter
            parseNetworkRule(line: line, into: &list)
        }
        return list
    }

    // MARK: - Hosts & Domain Lines

    /// The hosts of a hosts-file line, without the ones Aspis ignores. `nil` when it is no such line.
    private func parseHostsEntry(_ line: String) -> [String]? {
        // Most lines are no hosts entry, and splitting them all takes long.
        guard let first = line.utf8.first, "01:".utf8.contains(first) else { return nil }
        let parts = line.prefix { $0 != "#" }.split(whereSeparator: \.isWhitespace)
        guard parts.count >= 2, ["0.0.0.0", "127.0.0.1", "::", "::1"].contains(parts[0]) else { return nil }

        return parts.dropFirst().compactMap { token in
            let raw = token.lowercased()
            guard !Self.ignoredHosts.contains(raw),
                  let normalized = DomainNormalizer.normalizeDomain(raw),
                  !Self.ignoredHosts.contains(normalized)
            else { return nil }
            return normalized
        }
    }

    /// Detects AdGuard HTML filtering syntax (`domain$$script[...]` / `domain$@$script[...]`)
    /// so it is never mistakenly compiled into a garbage network block rule.
    private func isAdGuardHTMLFilter(_ line: String) -> Bool {
        guard !line.hasPrefix("@@"), !line.hasPrefix("||"), !line.hasPrefix("/"),
              let dollar = line.firstIndex(of: "$")
        else { return false }
        let rest = line[dollar...]
        return (rest.hasPrefix("$$") || rest.hasPrefix("$@$")) && isValidDomainPrefix(line[..<dollar])
    }

    // MARK: - Cosmetic / Scriptlet / HTML Filtering

    private struct CosmeticSeparator {
        /// AdGuard's `#$#` always has a style in braces, or is a rule of Adblock Plus that names a script.
        enum Kind { case hide, procedural, style, script }
        let text: String
        let kind: Kind
        var isException = false
    }

    /// A separator comes before the ones it starts with.
    private static let cosmeticSeparators: [CosmeticSeparator] = [
        .init(text: "##", kind: .hide),
        .init(text: "#@#?", kind: .procedural, isException: true),
        .init(text: "#@?#", kind: .procedural, isException: true),
        .init(text: "#@$?#", kind: .style, isException: true),
        .init(text: "#@$#", kind: .style, isException: true),
        .init(text: "#@%#", kind: .script, isException: true),
        .init(text: "#@#", kind: .hide, isException: true),
        .init(text: "#?#", kind: .procedural),
        .init(text: "#$?#", kind: .style),
        .init(text: "#$#", kind: .style),
        .init(text: "#%#", kind: .script)
    ]

    private func findCosmeticSeparator(in line: String) -> (CosmeticSeparator, Range<String.Index>)? {
        // Cosmetic rules never start with network anchors or exception `@@`.
        // Note: regex-domain cosmetic rules like `/^foo\./##.banner` DO start with `/`,
        // so the characters outside a regex tell `/regex/##` from network `/regex/`.
        if line.hasPrefix("@@") || line.hasPrefix("||") {
            return nil
        }

        var idx = line.startIndex
        var inRegex = false
        var escaped = false
        var prevWasCommaOrStart = true
        while idx < line.endIndex {
            let ch = line[idx]
            if inRegex {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "/" {
                    inRegex = false
                }
                idx = line.index(after: idx)
                continue
            }
            if ch == "/" && prevWasCommaOrStart {
                inRegex = true
                prevWasCommaOrStart = false
                idx = line.index(after: idx)
                continue
            }
            if ch == "#" {
                let rest = line[idx...]
                return Self.cosmeticSeparators.first { rest.hasPrefix($0.text) }
                    .map { ($0, idx..<line.index(idx, offsetBy: $0.text.count)) }
            }
            if Self.cannotBeInDomainList(ch) { return nil }
            prevWasCommaOrStart = (ch == "," || ch == "~")
            idx = line.index(after: idx)
        }
        return nil
    }

    private static func cannotBeInDomainList(_ ch: Character) -> Bool {
        ch == "/" || ch == "?" || ch == "&" || ch == "=" || ch.isWhitespace
    }

    private func isValidDomainPrefix(_ prefix: Substring) -> Bool {
        var inRegex = false
        var escaped = false
        var prevWasCommaOrStart = true
        for ch in prefix {
            if inRegex {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "/" {
                    inRegex = false
                }
                continue
            }
            if ch == "/" && prevWasCommaOrStart {
                inRegex = true
                prevWasCommaOrStart = false
                continue
            }
            if Self.cannotBeInDomainList(ch) { return false }
            prevWasCommaOrStart = (ch == "," || ch == "~")
        }
        return !inRegex
    }

    private func classifyCosmeticOrScriptlet(
        line: String,
        separator: CosmeticSeparator,
        range: Range<String.Index>,
        into list: inout ParsedFilterList
    ) {
        if separator.kind == .script {
            return list.skip(line, .unsupportedExtendedSyntax)
        }

        let domainPart = line[..<range.lowerBound]
        let body = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
        guard !body.isEmpty else {
            return list.skip(line, .invalidSelector)
        }

        // `*##.ad` and `*,~site.com##.ad` are for every site, like `##.ad`.
        let isForEverySite = domainPart == "*" || domainPart.hasPrefix("*,")
        var domains = DomainConstraints()
        domains.append(isForEverySite ? domainPart.dropFirst() : domainPart, delimiter: ",")

        // Scriptlet: +js(...)
        if body.hasPrefix("+js("), body.hasSuffix(")") {
            let inner = body.dropFirst(4).dropLast().trimmingCharacters(in: .whitespaces)
            let parts = Self.splitScriptletArguments(inner)
            // `#@#+js()` switches every scriptlet off.
            guard !parts[0].isEmpty || (inner.isEmpty && separator.isException) else {
                return list.skip(line, .invalidSelector)
            }
            list.scriptletRules.append(
                ScriptletRule(
                    raw: line,
                    name: parts[0],
                    arguments: Array(parts.dropFirst()),
                    isException: separator.isException,
                    domains: domains
                )
            )
            return
        }

        // How scriptlets were written once
        if body.hasPrefix("script:inject(") {
            return list.skip(line, .unsupportedExtendedSyntax)
        }

        // HTML filter: ^script:has-text(...) or ^responseheader(...)
        if body.hasPrefix("^") {
            guard let arguments = HTMLFilter.scriptletArguments(for: String(body.dropFirst())) else { return list.skip(line, .htmlFilter) }
            list.scriptletRules.append(
                ScriptletRule(raw: line, name: "remove-html", arguments: arguments, isException: separator.isException, domains: domains)
            )
            return
        }

        // Inline brace action syntax seen in uAssets/EasyList:
        //   `domain##selector {remove:true;}` -> procedural `selector:remove()`
        //   `domain##selector {height: 0px !important;}` -> procedural `selector:style(height: 0px !important;)`
        let converted = convertInlineBraceCosmetic(body)
        if separator.kind == .style && converted == nil { return list.skip(line, .unsupportedExtendedSyntax) }
        let selector = Self.withoutHidingStyle(converted ?? body)
        // Someone's own rule may do it: they see what it hides.
        if !separator.isException, list.listID != ParsedFilterList.ownRulesID, CSSSelectorValidator.isPositionInBody(selector) {
            return list.skip(line, .positionOnly)
        }
        // Every operator has a `:`, and most selectors have none.
        let isProcedural = converted != nil || separator.kind == .procedural
            || (selector.containsAny(of: ":") && Self.proceduralOperators.contains(where: selector.containsText))
        if CSSSelectorValidator.isValidWebKitSelector(selector) {
            // `#?#` says that WebKit might not understand the rule. If it does, Safari itself can hide the element.
            list.cosmeticRules.append(
                CosmeticRule(raw: line, selector: selector, isException: separator.isException, domains: domains, slot: list.slot)
            )
        } else if isProcedural || ProceduralSelectorParser.chains(of: selector) != nil {
            list.proceduralRules.append(
                ProceduralCosmeticRule(raw: line, selector: selector, isException: separator.isException, domains: domains)
            )
        } else {
            list.skip(line, .invalidSelector)
        }
    }

    /// Lists for AdGuard often hide with a style. Then the selector alone is enough, and Safari itself can do it.
    private static func withoutHidingStyle(_ selector: String) -> String {
        // Swift builds the expression anew each time, which took most of the time for a list. Few selectors have a style.
        guard selector.containsText(":style("),
              let style = selector.firstRange(of: /:style\(\s*display\s*:\s*none\s*!important\s*;?\s*\)$/)
        else { return selector }
        return String(selector[..<style.lowerBound])
    }

    /// The same rule in uBlock Origin's procedural form, for Aspis: Extra. Safari's content blockers can only hide.
    private func convertInlineBraceCosmetic(_ body: String) -> String? {
        guard body.hasSuffix("}") else { return nil }
        var nesting = SelectorNesting()
        guard let openBrace = body.firstIndex(where: { nesting.isAtTopLevel($0) && $0 == "{" }) else { return nil }
        let selectorPart = body[..<openBrace].trimmingCharacters(in: .whitespaces)
        let declPart = body[body.index(after: openBrace)..<body.index(before: body.endIndex)]
            .trimmingCharacters(in: .whitespaces)
        guard !selectorPart.isEmpty, !declPart.isEmpty else { return nil }

        let compact = declPart.lowercased().replacingOccurrences(of: " ", with: "")
        if compact == "remove:true" || compact == "remove:true;" {
            return "\(selectorPart):remove()"
        }
        return "\(selectorPart):style(\(declPart))"
    }

    /// Splits the inside of `+js(...)` the way uBlock Origin's `ArglistParser` does, because the
    /// lists are written for it:
    /// - An argument wrapped in `'`, `"` or `` ` `` is one argument, commas included. The quotes are
    ///   removed and `\<quote>` inside it becomes the quote.
    /// - Elsewhere `\,` is a literal comma. Every other backslash is kept, so regular expressions
    ///   like `/\badblock\b/` reach the scriptlet unchanged.
    static func splitScriptletArguments(_ inner: String) -> [String] {
        let chars = Array(inner)
        let count = chars.count
        func isSpace(_ ch: Character) -> Bool { ch == " " || ch == "\t" }
        /// The first `target` at or after `start` that is not escaped by an odd run of backslashes.
        func nextUnescaped(_ target: Character, from start: Int) -> Int? {
            var idx = start
            while idx < count {
                if chars[idx] == target {
                    var slashes = 0
                    var back = idx - 1
                    while back >= 0, chars[back] == "\\" { slashes += 1; back -= 1 }
                    if slashes % 2 == 0 { return idx }
                }
                idx += 1
            }
            return nil
        }
        /// Drops the backslash that escapes `target`, keeping every other backslash.
        func unescape(_ slice: ArraySlice<Character>, _ target: Character) -> String {
            var out = ""
            var pendingSlashes = 0
            for ch in slice {
                if ch == "\\" { pendingSlashes += 1; continue }
                if ch == target, pendingSlashes % 2 == 1 { pendingSlashes -= 1 }
                out.append(String(repeating: "\\", count: pendingSlashes))
                pendingSlashes = 0
                out.append(ch)
            }
            out.append(String(repeating: "\\", count: pendingSlashes))
            return out
        }

        var result: [String] = []
        var position = 0
        while true {
            var begin = position
            while begin < count, isSpace(chars[begin]) { begin += 1 }

            if begin < count, chars[begin] == "'" || chars[begin] == "\"" || chars[begin] == "`" {
                let quote = chars[begin]
                if let close = nextUnescaped(quote, from: begin + 1) {
                    var after = close + 1
                    while after < count, isSpace(chars[after]) { after += 1 }
                    if after == count || chars[after] == "," {
                        result.append(unescape(chars[(begin + 1)..<close], quote))
                        if after == count { return result }
                        position = after + 1
                        continue
                    }
                }
            }

            let separator = nextUnescaped(",", from: begin) ?? count
            var end = separator
            while end > begin, isSpace(chars[end - 1]) { end -= 1 }
            result.append(unescape(chars[begin..<end], ","))
            if separator == count { return result }
            position = separator + 1
        }
    }

    // MARK: - Network Filters

    private func parseNetworkRule(line: String, into list: inout ParsedFilterList) {
        let isException = line.hasPrefix("@@")
        let (patternPart, options) = splitPatternAndOptions(isException ? line.dropFirst(2) : line[...])
        let pattern = patternPart.trimmingCharacters(in: .whitespaces)

        var rule = NetworkRule(raw: line, pattern: pattern, isException: isException, slot: list.slot)
        rule.isRegex = pattern.count >= 2 && pattern.hasPrefix("/") && pattern.hasSuffix("/")
        for token in splitOptions(options ?? "") {
            let option = token.trimmingCharacters(in: .whitespaces)
            if !option.isEmpty { Self.apply(option, to: &rule) }
        }

        // `$removeparam=gclid` alone is a rule for every address, which only the web extension applies.
        let removesParameter = rule.advancedModifiers.contains { $0.lowercased().hasPrefix("removeparam") }
        if pattern.isEmpty && !removesParameter && rule.domains == DomainConstraints() {
            return list.skip(line, .emptyPattern)
        }
        list.networkRules.append(rule)
    }

    private static func apply(_ option: String, to rule: inout NetworkRule) {
        let equals = option.firstIndex(of: "=")
        let name = option[..<(equals ?? option.endIndex)].lowercased()
        switch name {
        case "important":
            rule.isImportant = true
        case "badfilter":
            rule.isBadFilter = true
        case "match-case":
            rule.matchCase = true
        case "third-party", "3p", "~first-party", "~1p":
            if rule.loadType == .firstParty {
                rule.hasConflictingLoadType = true
            } else {
                rule.loadType = .thirdParty
            }
        case "~third-party", "first-party", "1p", "~3p":
            if rule.loadType == .thirdParty {
                rule.hasConflictingLoadType = true
            } else {
                rule.loadType = .firstParty
            }
        case "domain", "from":
            let list = equals.map { option[option.index(after: $0)...] } ?? ""
            if list.isEmpty {
                // Empty `$domain=` is malformed; preserve in advancedModifiers so that the compiler skips the rule
                rule.advancedModifiers.append(option)
            } else {
                rule.domains.append(list, delimiter: "|")
            }
        case "subdocument", "frame":
            rule.isSubdocumentRule = true
        case "~subdocument", "~frame":
            rule.isExcludedSubdocumentRule = true
        case "document", "doc":
            rule.isDocumentRule = true
        case "~document", "~doc":
            rule.isExcludedDocumentRule = true
        case "all":
            // Every type, which WebKit matches when `resource-type` is left out; for uBlock Origin
            // it also takes in pages and popups.
            rule.matchesAllTypes = true
        case "reason":
            // Informational uBO metadata modifier — safe to ignore
            break
        case _ where name.allSatisfy { $0 == "_" }:
            // `$script,_____,domain=…`: means nothing. uBlock Origin's lists keep a regular expression and what follows it apart with it.
            break
        default:
            if let type = resourceTypeOptions[name] {
                rule.resourceTypes.insert(type)
            } else if name.hasPrefix("~"), let type = resourceTypeOptions[String(name.dropFirst())] {
                rule.excludedResourceTypes.insert(type)
            } else {
                // Kept, so that the compiler can leave the rule out. Without its modifier it would block too much.
                rule.advancedModifiers.append(option)
            }
        }
    }

    /// Splits `pattern$options` carefully so `$` inside `/regex$/` is not treated as an option separator.
    private func splitPatternAndOptions(_ input: Substring) -> (Substring, Substring?) {
        if input.hasPrefix("/") {
            var idx = input.index(after: input.startIndex)
            var escaped = false
            while idx < input.endIndex {
                let ch = input[idx]
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "/" {
                    let afterSlash = input.index(after: idx)
                    if afterSlash == input.endIndex {
                        return (input, nil)
                    }
                    if input[afterSlash] == "$" {
                        let pattern = input[..<afterSlash]
                        let opts = input[input.index(after: afterSlash)...]
                        return (pattern, opts)
                    }
                    break
                }
                idx = input.index(after: idx)
            }
        }

        if let dollar = Self.startOfKnownOptions(in: input) {
            return (input[..<dollar], input[input.index(after: dollar)...])
        }
        guard let dollar = input.lastIndex(of: "$") else {
            return (input, nil)
        }
        let afterDollar = input[input.index(after: dollar)...]
        if afterDollar.isEmpty || afterDollar.hasPrefix("/") || afterDollar.hasPrefix("?") {
            return (input, nil)
        }
        return (input[..<dollar], afterDollar)
    }

    /// The first `$` with the name of an option behind it. A later one can be a part of an option's value: `$domain=/^shop[0-9]+\.com$/`.
    private static func startOfKnownOptions(in input: Substring) -> Substring.Index? {
        var rest = input
        while let dollar = rest.firstIndex(of: "$") {
            rest = rest[rest.index(after: dollar)...]
            let name = rest.drop { $0 == "~" }.prefix { $0 != "," && $0 != "=" && $0 != "$" }
            if optionNames.contains(name.lowercased()) { return dollar }
        }
        return nil
    }

    /// Splits comma-separated options while ignoring commas inside regex option values
    /// (entering regex mode strictly when `/` immediately follows `=`, e.g., `removeparam=/a,b/`
    /// or `replace=/a,b/c/`, so URLs in `$reason=https://x.com/a/1,script` do not swallow `,script`).
    private func splitOptions(_ options: Substring) -> [Substring] {
        var result: [Substring] = []
        var start = options.startIndex
        var idx = start
        var regexSlashesRemaining = 0
        var escaped = false
        var justSawEquals = false
        var currentOptionName = ""

        while idx < options.endIndex {
            let ch = options[idx]
            if escaped {
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if regexSlashesRemaining > 0 {
                if ch == "/" {
                    regexSlashesRemaining -= 1
                }
            } else if justSawEquals {
                justSawEquals = false
                if ch == "/" {
                    // `replace=/pat/rep/flags` has 2 closing slashes; `removeparam=/pat/flags` has 1.
                    regexSlashesRemaining = (currentOptionName == "replace" || currentOptionName == "uritransform") ? 2 : 1
                } else if ch == "," {
                    result.append(options[start..<idx])
                    start = options.index(after: idx)
                    currentOptionName = ""
                }
            } else if ch == "=" {
                let rawName = options[start..<idx].trimmingCharacters(in: .whitespaces).lowercased()
                currentOptionName = rawName
                justSawEquals = true
            } else if ch == "," {
                result.append(options[start..<idx])
                start = options.index(after: idx)
                currentOptionName = ""
            }
            idx = options.index(after: idx)
        }
        if start <= options.endIndex {
            result.append(options[start..<options.endIndex])
        }
        return result
    }
}

private extension ParsedFilterList {
    mutating func skip(_ line: String, _ reason: SkipReason) {
        skippedRules.append(SkippedRule(raw: line, reason: reason))
    }
}

private extension DomainConstraints {
    /// Adds the entries of a domain list. A regex (`/^foo\./`) or malformed entry is noted instead of being
    /// dropped silently, which would widen the rule.
    mutating func append(_ list: Substring, delimiter: Character) {
        for piece in Self.split(list, by: delimiter) {
            var token = piece.trimmingCharacters(in: .whitespaces)
            guard !token.isEmpty else { continue }
            let isNegated = token.hasPrefix("~")
            if isNegated { token.removeFirst() }

            if token.hasPrefix("/"), !isNegated, let pattern = DomainPattern(token: token.replacing("\\\(delimiter)", with: "\(delimiter)")) {
                patterns.append(pattern)
            } else if token.hasSuffix(">>"), !isNegated, let site = Self.key(of: String(token.dropLast(2))) {
                framesWithin.append(site)
            } else if token.containsAny(of: "*"), let entity = EntityDomain(token: token) {
                if isNegated { entities.exclude.append(entity) } else { entities.include.append(entity) }
            } else if let domain = DomainNormalizer.ruleScope(token) {
                if isNegated { exclude.append(domain) } else { include.append(domain) }
            } else {
                if isNegated { entities.hasOtherUnsupportedExclude = true } else { entities.hasOtherUnsupportedInclude = true }
            }
        }
    }

    private static func key(of site: String) -> String? {
        EntityDomain(token: site).map { $0.name + ".*" } ?? DomainNormalizer.ruleScope(site)
    }

    /// The entries of the list. A regular expression can contain the delimiter.
    private static func split(_ list: Substring, by delimiter: Character) -> [Substring] {
        guard list.containsAny(of: "/") else { return list.split(separator: delimiter) }
        var entries: [Substring] = []
        var start = list.startIndex
        var index = start
        var isInPattern = false
        while index < list.endIndex {
            let character = list[index]
            if character == "\\" {
                index = list.index(index, offsetBy: 2, limitedBy: list.endIndex) ?? list.endIndex
                continue
            }
            if character == "/" {
                isInPattern = !isInPattern && list[start..<index].allSatisfy { $0 == "~" || $0 == " " }
            } else if character == delimiter, !isInPattern {
                entries.append(list[start..<index])
                start = list.index(after: index)
            }
            index = list.index(after: index)
        }
        return (entries + [list[start...]]).filter { !$0.isEmpty }
    }
}
