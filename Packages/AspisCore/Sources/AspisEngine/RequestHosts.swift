// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/// The hosts a request may go to, from `$to=a.com|~b.a.com` and `$denyallow=b.com` (which means `$to=~b.com`).
///
/// WebKit has no condition for them besides the address itself. So Aspis writes the hosts of `$to=` into the
/// address filter, and follows a block with an `ignore-previous-rules` rule for the hosts it leaves out.
struct RequestHosts: Equatable, Sendable {
    /// Domains, or bare suffixes such as `com`. Empty means every host.
    var include: [String] = []
    var includeEntities: [EntityDomain] = []
    var exclude: [String] = []

    init() {}

    /// `nil` when the modifiers hold anything else, or a host Aspis cannot express.
    init?(modifiers: [String]) {
        guard !modifiers.isEmpty else { return nil }
        for modifier in modifiers {
            guard let equals = modifier.firstIndex(of: "=") else { return nil }
            let isDenyAllow: Bool
            switch modifier[..<equals].lowercased() {
            case "to": isDenyAllow = false
            case "denyallow": isDenyAllow = true
            default: return nil
            }
            for token in modifier[modifier.index(after: equals)...].split(separator: "|", omittingEmptySubsequences: false) {
                let isNegated = token.hasPrefix("~")
                let name = String(isNegated ? token.dropFirst() : token)
                if isDenyAllow || isNegated {
                    // An entity has no complete list of hosts, so leaving one out would block some of them.
                    guard !(isDenyAllow && isNegated), let host = DomainNormalizer.ruleScope(name) else { return nil }
                    exclude.append(host)
                } else if let entity = EntityDomain(token: name) {
                    includeEntities.append(entity)
                } else {
                    guard let host = DomainNormalizer.ruleScope(name) else { return nil }
                    include.append(host)
                }
            }
        }
    }

    /// The address filters for `pattern` on the included hosts, or `nil` when Aspis cannot tell the two together.
    func urlFilters(pattern: String, isRegex: Bool) -> [String]? {
        guard case .regexes(let filters) = WebKitRegexTranslator.translate(pattern: pattern, isRegex: isRegex) else { return nil }
        if include.isEmpty && includeEntities.isEmpty { return filters }
        if pattern.isEmpty || pattern == "*" {
            return include.map(WebKitRegexTranslator.regexForDomain) + includeEntities.map(\.urlFilter)
        }
        if isRegex { return includeEntities.isEmpty ? filtersOnIncludedHosts(filters) : nil }
        if let host = WebKitRegexTranslator.anchoredHost(of: pattern) {
            // `||a.com/x$to=a.com|~b.a.com` names its own host again.
            return include.contains { DomainNormalizer.domain(host, matchesScope: $0) } ? filters : nil
        }
        // Part of a path or file name: it stands anywhere behind the host, or right after it if it begins with a slash.
        guard !pattern.hasPrefix("|"), !filters.contains(where: { $0.hasPrefix("^") }) else { return nil }
        let starts = include.map(WebKitRegexTranslator.startOfAddress) + includeEntities.map(\.startOfAddress)
        return starts.flatMap { start in
            filters.flatMap { (pattern.hasPrefix("/") ? [start + $0] : []) + [start + "[:/].*" + $0] }
        }
    }

    /// Lists name the hosts of their regular expressions again in `$to=`, to find the rule faster
    /// (`/^https:\/\/[a-z]{8}\.(?:xyz|top)\//$to=xyz|top`). Keeps the filters whose host ends as `$to=` asks.
    private func filtersOnIncludedHosts(_ filters: [String]) -> [String]? {
        var kept: [String] = []
        for filter in filters {
            guard let ending = Self.literalHostEnding(of: filter) else { return nil }
            if include.contains(where: { DomainNormalizer.domain(ending, matchesScope: $0) }) {
                kept.append(filter)
            } else if include.contains(where: { DomainNormalizer.domain($0, matchesScope: ending) }) {
                return nil // `$to=` is narrower than what the expression shows
            }
        }
        return kept.isEmpty ? nil : kept
    }

    /// The labels every host that matches `filter` ends in: `example.com` for `^https:\/\/[a-z]+\.example\.com\/`.
    static func literalHostEnding(of filter: String) -> String? {
        let plain = filter.replacingOccurrences(of: "\\/", with: "/")
        guard let scheme = ["^https?://", "^https://", "^http://"].first(where: plain.hasPrefix) else { return nil }
        var host = ""
        var charClass: String?
        var end: String.Index?
        var index = plain.index(plain.startIndex, offsetBy: scheme.count)
        while index < plain.endIndex {
            let character = plain[index]
            if let open = charClass {
                charClass = character == "]" ? nil : open + String(character)
                // Anything that can hold a `/` or `.` leaves open where the host ends.
                if character == "/" || character == "." || (open.isEmpty && character == "^") { return nil }
                if character == "]" { host += "[]" }
            } else {
                switch character {
                case "[": charClass = ""
                case "/": end = index
                case "\\":
                    index = plain.index(after: index)
                    guard index < plain.endIndex, plain[index] == "." || plain[index] == "-" else { return nil }
                    host += plain[index] == "." ? "." : "-"
                case "a"..."z", "0"..."9", "-", "(", ")", "+", "*", "?": host.append(character)
                default: return nil
                }
            }
            if end != nil { break }
            index = plain.index(after: index)
        }
        guard let end else { return nil }
        let next = plain.index(after: end)
        if next < plain.endIndex, "?*".contains(plain[next]) { return nil }
        // A group could hold only part of the ending, or be left out.
        var labels: [Substring] = []
        for label in host.split(separator: ".", omittingEmptySubsequences: false).reversed() {
            guard !label.isEmpty, label.utf8.allSatisfy({ ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 45 }) else { break }
            labels.insert(label, at: 0)
        }
        return labels.isEmpty ? nil : labels.joined(separator: ".")
    }
}
