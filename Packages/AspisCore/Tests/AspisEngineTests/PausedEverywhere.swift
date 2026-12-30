// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisEngine

extension [ContentBlockerSlot: [String]] {
    /// Websites on which no blocker does anything.
    static func everywhere(_ websites: [String]) -> Self {
        Dictionary(uniqueKeysWithValues: ContentBlockerSlot.allCases.map { ($0, websites) })
    }
}
