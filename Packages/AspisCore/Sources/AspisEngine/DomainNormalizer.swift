// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Single source of truth for domain normalization, validation, RFC 3492 Punycode encoding,
/// and subdomain scope matching across Aspis layers.
public enum DomainNormalizer {
    /// Endings of files, not of websites: a line `ad.js` in a list is not a name.
    /// Prevents bare ABP URL-substring rules like `ad.js` or `pixel.png` from ever being
    /// misclassified as `HostRule` domain entries.
    private static let nonTLDFileExtensions: Set<String> = [
        "js", "mjs", "cjs", "css", "scss", "less", "map",
        "png", "jpg", "jpeg", "gif", "webp", "avif", "svg", "ico", "bmp", "tiff",
        "html", "htm", "shtml", "xhtml",
        "php", "phtml", "asp", "aspx", "jsp", "jspx", "cgi", "cfm", "ashx", "axd",
        "json", "jsonp", "xml", "rss", "atom", "txt", "csv", "log",
        "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx",
        "swf", "flv", "mp4", "mp3", "webm", "m3u8", "ts", "ogg", "wav", "m4a", "m4v",
        "woff", "woff2", "ttf", "otf", "eot",
        "wasm", "zip", "gz", "tar", "rar", "7z", "exe", "dmg", "apk", "dll", "bin"
    ]

    /// The website in what someone typed, said or shared: "https://www.example.com/news" is "example.com".
    public static func website(from text: String) -> String? {
        guard let domain = normalizeDomain(text, stripSchemeAndPath: true, allowIPv4: true) else { return nil }
        let withoutWWW = domain.hasPrefix("www.") ? String(domain.dropFirst(4)) : domain
        return withoutWWW.contains(".") ? withoutWWW : domain
    }

    /// The name of a server as someone typed it, for the DNS Shield. A `*` stands for any characters, but not in the last two parts,
    /// where it would mean half the internet. A name includes those below it, so `*.example.com` is `example.com`.
    public static func serverName(from text: String) -> String? {
        if let name = normalizeDomain(text, stripSchemeAndPath: true) { return name }
        var value = withoutSchemeAndPath(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()).replacing(/\*+/, with: "*")
        while value.hasPrefix("*.") { value.removeFirst(2) }
        let labels = value.split(separator: ".", omittingEmptySubsequences: false)
        guard let last = labels.lastIndex(where: { $0.contains("*") }) else { return normalizeDomain(value) }
        guard let end = normalizeDomain(labels[(last + 1)...].joined(separator: ".")),
              labels[...last].allSatisfy({ $0.count <= 63 && $0.wholeMatch(of: /[a-z0-9*_-]+/) != nil })
        else { return nil }
        let name = (labels[...last].map(String.init) + [end]).joined(separator: ".")
        return name.utf8.count <= 253 ? name : nil
    }

    private static func withoutSchemeAndPath(_ text: String) -> String {
        var value = text[...]
        for scheme in ["https://", "http://"] where value.lowercased().hasPrefix(scheme) {
            value = value.dropFirst(scheme.count)
            break
        }
        return String(value.prefix { !"/?#".contains($0) })
    }

    /// Normalizes and validates a hostname/domain into lowercase ASCII (with RFC 3492 Punycode
    /// encoding for non-ASCII IDN labels).
    ///
    /// Returns `nil` for empty strings, ports (`example.com:8080`), embedded wildcards
    /// (`**example.com`, `foo*bar.com`, `google.*`), invalid characters, malformed labels,
    /// or single-label names without a dot.
    public static func normalizeDomain(
        _ raw: String,
        stripSchemeAndPath: Bool = false,
        allowIPv4: Bool = false
    ) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }

        if stripSchemeAndPath {
            value = withoutSchemeAndPath(value)
            if value.hasPrefix("*.") {
                value = String(value.dropFirst(2))
            }
        }

        // Strip a single trailing DNS root dot (e.g., `example.com.`)
        if value.hasSuffix(".") {
            value = String(value.dropLast())
        }

        guard !value.isEmpty, value.count <= 253 else { return nil }
        guard !value.hasPrefix("."), !value.hasSuffix("."), !value.containsText("..") else { return nil }

        // Reject forbidden host characters upfront (ports, wildcards, paths, whitespace, regex)
        for scalar in value.unicodeScalars {
            let v = scalar.value
            if v <= 0x20 || v == 0x7F { return nil }
            switch scalar {
            case ":", "*", "/", "?", "#", "@", "\\", "[", "]", "(", ")", "$", "^", "|", ",", ";", "=", "!", "~":
                return nil
            default:
                break
            }
        }

        let rawLabels = value.split(separator: ".", omittingEmptySubsequences: false)
        guard rawLabels.count >= 2 else { return nil }

        // Check IPv4 dotted-quad first
        if isIPv4Address(rawLabels) {
            return allowIPv4 ? rawLabels.joined(separator: ".") : nil
        }

        var encodedLabels: [String] = []
        encodedLabels.reserveCapacity(rawLabels.count)

        for rawLabel in rawLabels {
            guard let label = encodedLabel(rawLabel) else { return nil }
            encodedLabels.append(label)
        }
        guard let tld = encodedLabels.last, isEnding(tld) else { return nil }

        let normalized = encodedLabels.joined(separator: ".")
        guard normalized.utf8.count <= 253 else { return nil }
        return normalized
    }

    /// One part of a name, in lowercase ASCII.
    private static func encodedLabel(_ raw: Substring) -> String? {
        guard !raw.isEmpty, raw.count <= 63 else { return nil }
        let lowered = raw.lowercased()
        guard let label = lowered.utf8.allSatisfy({ $0 < 0x80 }) ? lowered : punycodeEncodeLabel(lowered),
              label.utf8.count <= 63, !label.hasPrefix("-"), !label.hasSuffix("-"),
              label.utf8.allSatisfy({ ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 45 }) // a-z, 0-9, -
        else { return nil }
        return label
    }

    /// No name ends in a number or in a single letter.
    private static func isEnding(_ label: String) -> Bool {
        label.count >= 2 && !label.utf8.allSatisfy { $0 >= 48 && $0 <= 57 }
    }

    /// What a rule may name as a place: a website, an address (`127.0.0.1`, `[::1]`), or the ending of many names (`pl`, `local`).
    /// WebKit takes an IPv6 address, but never matches it (tried on macOS 27.3), so `~[::1]` leaves nothing out. Only pages on this device
    /// have that address, and no list names another. Only for rules: what a person types as a website needs `normalizeDomain`, because an ending there is a mistake.
    static func ruleScope(_ raw: String) -> String? {
        if let domain = normalizeDomain(raw, allowIPv4: true) { return domain }
        if raw.hasPrefix("[") { return raw.wholeMatch(of: /\[[0-9A-Fa-f:.]+\]/) == nil ? nil : raw.lowercased() }
        return encodedLabel(raw[...]).flatMap { isEnding($0) ? $0 : nil }
    }

    /// Normalizes a domain into Safari Content Blocker `if-domain` / `unless-domain` syntax
    /// (`*example.com`), strictly rejecting malformed domains, wildcards, or ports that would
    /// cause WebKit to reject the entire rule slot.
    public static func normalizeWebKitDomain(_ raw: String) -> String? {
        guard let normalized = normalizeDomain(raw, stripSchemeAndPath: true, allowIPv4: true) else {
            return nil
        }
        return "*\(normalized)"
    }

    /// Validates a bare line from a plain-domain list (e.g., Peter Lowe's plain domain format),
    /// rejecting URL syntax, IPv4 addresses, and common non-TLD web asset filenames (`ad.js`, `pixel.png`).
    public static func normalizePlainDomainLine(_ line: String) -> String? {
        guard !line.containsAny(of: "/*^$|@: \t"),
              line.containsAny(of: ".")
        else {
            return nil
        }
        guard let domain = normalizeDomain(line) else {
            return nil
        }
        if let lastDot = domain.lastIndex(of: ".") {
            let tld = String(domain[domain.index(after: lastDot)...])
            if nonTLDFileExtensions.contains(tld) {
                return nil
            }
        }
        return domain
    }

    /// Returns `true` when `host` equals `scope` or is a subdomain of `scope` (e.g. `sub.example.com` matches `example.com`).
    public static func domain(_ host: String, matchesScope scope: String) -> Bool {
        host == scope
            || (host.hasSuffix(scope) && host.utf8.dropLast(scope.utf8.count).last == UInt8(ascii: "."))
    }

    // MARK: - RFC 3492 Punycode Encoder

    /// Encodes a single lowercased non-ASCII DNS label into an RFC 3492 ACE label (`xn--...`).
    /// Returns `nil` if the label is empty, contains invalid control characters, or exceeds 63 ASCII bytes.
    public static func punycodeEncodeLabel(_ label: String) -> String? {
        let scalars = label.unicodeScalars.map(\.value)
        guard !scalars.isEmpty else { return nil }

        let base = 36
        let tmin = 1
        let tmax = 26
        let skew = 38
        let damp = 700
        let initialBias = 72
        let initialN = 0x80

        var output: [UInt8] = [120, 110, 45, 45] // "xn--"
        var basicCount = 0

        for scalar in scalars {
            if scalar < 0x80 {
                // Only valid LDH characters permitted in basic part of a DNS label
                let b = UInt8(scalar)
                let ok = (b >= 97 && b <= 122) || (b >= 48 && b <= 57) || b == 45
                guard ok else { return nil }
                output.append(b)
                basicCount += 1
            } else if scalar == 0x7F {
                return nil
            }
        }

        // If all scalars were basic ASCII, return without `xn--`
        if basicCount == scalars.count {
            return label
        }

        if basicCount > 0 {
            output.append(45) // '-'
        }

        var n = initialN
        var delta = 0
        var bias = initialBias
        var h = basicCount

        while h < scalars.count {
            var m = Int.max
            for scalar in scalars {
                let s = Int(scalar)
                if s >= n && s < m {
                    m = s
                }
            }
            guard m != Int.max else { return nil }

            let (mul, mulOverflow) = (m - n).multipliedReportingOverflow(by: h + 1)
            guard !mulOverflow else { return nil }
            let (nextDelta, addOverflow) = delta.addingReportingOverflow(mul)
            guard !addOverflow else { return nil }
            delta = nextDelta
            n = m

            for scalar in scalars {
                let c = Int(scalar)
                if c < n {
                    let (inc, overflow) = delta.addingReportingOverflow(1)
                    guard !overflow else { return nil }
                    delta = inc
                } else if c == n {
                    var q = delta
                    var k = base
                    while true {
                        let t: Int
                        if k <= bias {
                            t = tmin
                        } else if k >= bias + tmax {
                            t = tmax
                        } else {
                            t = k - bias
                        }
                        if q < t { break }
                        let digit = t + (q - t) % (base - t)
                        guard let encoded = encodePunycodeDigit(digit) else { return nil }
                        output.append(encoded)
                        q = (q - t) / (base - t)
                        k += base
                    }
                    guard let finalDigit = encodePunycodeDigit(q) else { return nil }
                    output.append(finalDigit)

                    bias = adaptPunycodeBias(
                        delta: delta,
                        numPoints: h + 1,
                        firstTime: h == basicCount,
                        base: base,
                        tmin: tmin,
                        tmax: tmax,
                        skew: skew,
                        damp: damp
                    )
                    delta = 0
                    h += 1
                }
            }

            let (d2, ov1) = delta.addingReportingOverflow(1)
            let (n2, ov2) = n.addingReportingOverflow(1)
            guard !ov1, !ov2 else { return nil }
            delta = d2
            n = n2

            if output.count > 63 {
                return nil
            }
        }

        guard output.count <= 63 else { return nil }
        return String(decoding: output, as: UTF8.self)
    }

    private static func encodePunycodeDigit(_ digit: Int) -> UInt8? {
        if digit >= 0 && digit <= 25 {
            return UInt8(97 + digit) // 'a'...'z'
        }
        if digit >= 26 && digit <= 35 {
            return UInt8(48 + (digit - 26)) // '0'...'9'
        }
        return nil
    }

    private static func adaptPunycodeBias(
        delta: Int,
        numPoints: Int,
        firstTime: Bool,
        base: Int,
        tmin: Int,
        tmax: Int,
        skew: Int,
        damp: Int
    ) -> Int {
        var d = firstTime ? (delta / damp) : (delta / 2)
        d += d / numPoints
        var k = 0
        let threshold = ((base - tmin) * tmax) / 2
        while d > threshold {
            d /= (base - tmin)
            k += base
        }
        return k + ((base - tmin + 1) * d) / (d + skew)
    }

    private static func isIPv4Address(_ labels: [Substring]) -> Bool {
        guard labels.count == 4 else { return false }
        for label in labels {
            guard !label.isEmpty, label.count <= 3,
                  label.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }),
                  let octet = Int(label), octet >= 0, octet <= 255
            else {
                return false
            }
        }
        return true
    }
}
