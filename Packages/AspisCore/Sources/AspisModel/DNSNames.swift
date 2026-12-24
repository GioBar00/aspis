// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/// Names of servers. Each stands for all names below it too, and a `*` in it for any characters.
public struct DNSNames: Equatable, Sendable {
    private let names: Set<String>
    /// Only the user writes these, so there are few.
    private let patterns: [[UInt8]]

    public init(_ domains: some Sequence<String>) {
        let all = DNSDomainListCodec.normalizedSet(domains)
        let patterns = all.filter(Self.isPattern)
        names = patterns.isEmpty ? all : all.subtracting(patterns)
        self.patterns = patterns.sorted().map { Array($0.utf8) }
    }

    public static func isPattern(_ name: String) -> Bool { name.utf8.contains(UInt8(ascii: "*")) }

    public var isEmpty: Bool { names.isEmpty && patterns.isEmpty }
    public var count: Int { names.count + patterns.count }

    /// Whether this very name is meant, and not one above it.
    public func contains(_ name: String) -> Bool {
        if names.contains(name) { return true }
        guard !patterns.isEmpty else { return false }
        let bytes = Array(name.utf8)
        return patterns.contains { Self.matches(bytes, $0) }
    }

    /// Whether the name or one above it is meant.
    public func covers(_ name: String) -> Bool {
        guard !isEmpty else { return false }
        var rest = name[...]
        while true {
            if contains(String(rest)) { return true }
            guard let dot = rest.firstIndex(of: ".") else { return false }
            rest = rest[rest.index(after: dot)...]
        }
    }

    /// Never takes longer than the length of both multiplied, whatever the pattern.
    private static func matches(_ name: [UInt8], _ pattern: [UInt8]) -> Bool {
        var n = 0, p = 0
        var star: (pattern: Int, name: Int)?
        while n < name.count {
            if p < pattern.count, pattern[p] == UInt8(ascii: "*") {
                star = (p, n)
                p += 1
            } else if p < pattern.count, pattern[p] == name[n] {
                n += 1
                p += 1
            } else if let last = star {
                // The star takes one character more.
                star = (last.pattern, last.name + 1)
                p = last.pattern + 1
                n = last.name + 1
            } else {
                return false
            }
        }
        return pattern[p...].allSatisfy { $0 == UInt8(ascii: "*") }
    }
}
