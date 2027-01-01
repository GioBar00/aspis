// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisEngine

/// Changes whenever the same filter lists give other rules: with an engine that compiles them differently, and with what Aspis itself adds,
/// such as the lists it ships.
///
/// Aspis stores it next to the compiled rules and compiles them again when it differs, so a fix reaches existing installs with an update.
/// `CompiledRulesRevisionTests` fails when the rules change and this number does not.
enum CompiledRulesRevision {
    /// Aspis's own part. Raise it when the rules change although the engine stays the same.
    private static let ownPart = 1

    static let current = RuleCompilerRevision.current * 100 + ownPart
}
