// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// A uBlock Origin entity, written `name.*`: the site `name` under any public suffix (`google.*` is
/// `google.com`, `google.de`, `google.co.uk` and so on).
///
/// Aspis carries no public suffix list. It treats the one or two labels after `name` as the suffix,
/// which covers every country form (`google.com.br`) and also takes in hosts such as
/// `google.example.net`. For conditions that need concrete domains, such as WebKit's `if-domain`,
/// `expandedDomains` lists `name` under the common suffixes in `commonPublicSuffixes`.
public struct EntityDomain: Hashable, Sendable, Comparable {
    /// The part before `.*`, lowercase ASCII (`google`, `www.google`).
    public let name: String

    /// Reads a domain-list token such as `google.*`; `nil` when the token is not an entity.
    public init?(token: String) {
        guard token.hasSuffix(".*") else { return nil }
        let body = String(token.dropLast(2)).lowercased()
        guard !body.isEmpty, body.utf8.count <= 200 else { return nil }
        var labels: [String] = []
        for rawLabel in body.split(separator: ".", omittingEmptySubsequences: false) {
            guard !rawLabel.isEmpty, rawLabel.count <= 63 else { return nil }
            let label: String
            if rawLabel.utf8.allSatisfy({ $0 < 0x80 }) {
                label = String(rawLabel)
            } else {
                guard let encoded = DomainNormalizer.punycodeEncodeLabel(String(rawLabel)) else { return nil }
                label = encoded
            }
            guard !label.hasPrefix("-"), !label.hasSuffix("-"),
                  label.utf8.allSatisfy({ ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 45 || $0 == 95 })
            else { return nil }
            labels.append(label)
        }
        name = labels.joined(separator: ".")
    }

    public static func < (lhs: EntityDomain, rhs: EntityDomain) -> Bool { lhs.name < rhs.name }

    /// True when `host` is `name` under a one- or two-label suffix, or a subdomain of such a host.
    public func matches(host: String) -> Bool {
        let labels = host.split(separator: ".")
        for suffixLength in 1...2 where labels.count > suffixLength {
            let site = labels.dropLast(suffixLength).joined(separator: ".")
            if DomainNormalizer.domain(site, matchesScope: name) { return true }
        }
        return false
    }

    /// True when every host this entity matches is also matched by `other` (`www.google.*` within `google.*`).
    public func isCovered(by other: EntityDomain) -> Bool {
        DomainNormalizer.domain(name, matchesScope: other.name)
    }

    /// A WebKit `url-filter` matching URLs on this entity's hosts and their subdomains.
    public var urlFilter: String {
        startOfAddress + "[:/?#]"
    }

    /// The same up to the end of the host's name.
    var startOfAddress: String {
        let escaped = name.replacingOccurrences(of: ".", with: "\\.")
        return "^[^:]+://+([^:/?#]+\\.)?\(escaped)\\.[^:/?#.]+(\\.[^:/?#.]+)?"
    }

    /// The entities `host` belongs to, as `name.*`: `www.google.co.uk` gives `www.google.*` and `google.*`, among
    /// others. Two labels count as one suffix only in the usual country form (`co.uk`), so `google.example.net`
    /// is not `google.*`. The extension's `entityKeys` in `background/state.js` does the same.
    static func keys(ofHost host: String) -> [String] {
        let labels = host.split(separator: ".").map(String.init)
        var keys: [String] = []
        for suffixLength in 1...2 where labels.count > suffixLength {
            if suffixLength == 2, labels.last!.count != 2 || labels[labels.count - 2].count > 3 { break }
            let site = labels.dropLast(suffixLength)
            for start in site.indices { keys.append(site[start...].joined(separator: ".") + ".*") }
        }
        return keys
    }

    /// `name` under each of `commonPublicSuffixes`, for conditions that take only concrete domains.
    public var expandedDomains: [String] {
        Self.commonPublicSuffixes.map { "\(name).\($0)" }
    }

    /// The suffixes sites most often register under: the main generic top-level domains, large
    /// country-code domains and their usual second-level forms. Kept short because each entity in a
    /// network rule's domain list becomes this many domains, in every slot the rule is mirrored to.
    public static let commonPublicSuffixes: [String] = [
        "com", "net", "org", "info", "biz", "io", "co", "me", "tv", "cc", "xyz", "top", "online", "site", "club",
        "app", "dev", "pro", "eu", "asia",
        "de", "fr", "it", "es", "nl", "be", "at", "ch", "pl", "cz", "sk", "hu", "ro", "bg", "gr", "pt", "se",
        "no", "dk", "fi", "ie", "lt", "lv", "ee", "si", "hr", "rs", "ru", "ua", "by", "kz", "tr", "com.tr",
        "uk", "co.uk", "us", "ca", "mx", "com.mx", "br", "com.br", "ar", "com.ar", "cl", "com.co", "pe",
        "com.pe", "ve", "au", "com.au", "nz", "co.nz", "za", "co.za", "ng", "eg", "ma", "il", "co.il", "ae",
        "sa", "in", "co.in", "pk", "bd", "id", "co.id", "my", "com.my", "sg", "com.sg", "ph", "com.ph", "th",
        "co.th", "vn", "com.vn", "cn", "hk", "com.hk", "tw", "com.tw", "jp", "co.jp", "kr", "co.kr", "to",
        "ws", "la", "is", "lu", "li", "mn", "ir", "su"
    ]
}
