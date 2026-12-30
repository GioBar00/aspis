// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/// The five semantic Safari Content Blocker extension slots used by Aspis.
///
/// Apple limits each Safari Content Blocker extension to 150,000 rules, and an iPhone also its memory.
/// Sharding across five semantic slots yields up to 750,000 native WebKit
/// rules and allows Aspis to reload only slots whose compiled SHA-256 changed.
public enum ContentBlockerSlot: String, CaseIterable, Codable, Sendable, Identifiable, Hashable {
    case ads
    case privacy
    case security
    case annoyances
    case custom

    public static let maxRulesPerSlot = 150_000
    /// How large the file of a blocker may be. An iPhone stops a blocker that uses more than 40 MB, and handing Safari a file takes
    /// twice its size, however it is done (measured on an iPhone 12 Pro Max with iOS 27.2: 2 MB and two copies). Neither the Mac nor
    /// the simulator has this limit. The rest is for older iPhones and for what is added to a finished file.
    public static let maxBytesPerSlot = 16_000_000

    public var id: String { rawValue }
}
