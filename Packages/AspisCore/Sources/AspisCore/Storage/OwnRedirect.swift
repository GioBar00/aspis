// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisEngine
import Foundation

/// Opens another address instead of the ones that begin with `from`. What comes after it stays the same. Aspis: Extra does it.
///
/// Both are a website, perhaps with the beginning of a path: `example.com`, `example.com/old/`. A website includes its `www.`.
/// `*.` at the beginning stands for any name, and in `to` for the one that was there: from `*.m.example.org` to `*.example.org`.
public struct OwnRedirect: Codable, Hashable, Identifiable, Sendable {
    public let from: String
    public let to: String
    public var isOn = true

    public var id: String { from }

    /// `nil` for what is no address, or leads nowhere else.
    public init?(from: String, to: String, isOn: Bool = true) {
        guard let from = Self.address(from), let to = Self.address(to), from != to, from.hasPrefix("*.") || !to.hasPrefix("*.") else { return nil }
        self.from = from
        self.to = to
        self.isOn = isOn
    }

    private static func address(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).replacing(/^https?:\/\//.ignoresCase(), with: "")
        let name = text.prefix { !"/?#".contains($0) }, path = text[name.endIndex...]
        let anyName = name.hasPrefix("*.") ? "*." : ""
        guard let website = DomainNormalizer.normalizeDomain(String(name.dropFirst(anyName.count)), allowIPv4: anyName.isEmpty),
              path.utf8.allSatisfy({ $0 > 0x20 && $0 < 0x7F }), path.utf8.count <= 2_000
        else { return nil }
        return anyName + (website.hasPrefix("www.") && anyName.isEmpty ? String(website.dropFirst(4)) : website) + (path == "/" ? "" : path)
    }
}

extension AspisConfiguration {
    /// In place of an earlier one from the same address.
    public mutating func add(_ redirect: OwnRedirect) {
        redirects = Self.cleaned(redirects.filter { $0.id != redirect.id } + [redirect])
    }

    /// Each address once, checked again, because a backup or another device may bring anything.
    static func cleaned(_ redirects: [OwnRedirect]) -> [OwnRedirect] {
        Dictionary(redirects.prefix(1_000).compactMap { OwnRedirect(from: $0.from, to: $0.to, isOn: $0.isOn) }.map { ($0.id, $0) }) { $1 }
            .values.sorted { $0.from < $1.from }
    }
}
