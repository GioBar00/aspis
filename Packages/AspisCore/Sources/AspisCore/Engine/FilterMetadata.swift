// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@_exported import AspisModel
import Foundation

/// Metadata extracted from standard uBlock Origin / Adblock Plus filter list headers.
public struct FilterListMetadata: Equatable, Sendable {
    public var title: String?
    public var version: String?
    public var expiresSeconds: TimeInterval?
    public var diffPath: String?
    public var diffExpiresSeconds: TimeInterval?

    /// Parses `! Expires: 5 days`, `! Expires: 12 hours`, `! Expires: 4d`, etc.
    public static func parseExpires(_ rawValue: String) -> TimeInterval? {
        let lower = rawValue.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = lower.split(whereSeparator: { $0.isWhitespace || $0 == "(" || $0 == ")" })
        guard let first = tokens.first else { return nil }

        // Handle compact forms like "5d", "12h", or "30m"
        for (suffix, seconds) in [("d", 86_400.0), ("h", 3_600), ("m", 60)] where first.hasSuffix(suffix) {
            if let value = Double(first.dropLast()) { return clampExpiry(value * seconds) }
        }

        guard let number = Double(first), number.isFinite, number > 0 else { return nil }
        let unit = tokens.dropFirst().first ?? "days"

        if unit.hasPrefix("hour") || unit.hasPrefix("hr") {
            return clampExpiry(number * 3_600)
        } else if unit.hasPrefix("min") {
            return clampExpiry(number * 60)
        } else if unit.hasPrefix("week") {
            return clampExpiry(number * 7 * 86_400)
        }
        return clampExpiry(number * 86_400)
    }

    private static func clampExpiry(_ seconds: TimeInterval) -> TimeInterval? {
        guard seconds.isFinite, seconds > 0 else { return nil }
        // Clamp between 1 hour and 14 days to avoid abusive or stale upstream headers.
        return min(max(seconds, 3_600), 14 * 86_400)
    }
}
