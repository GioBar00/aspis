// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

/// Version of what the rule compilers produce for the same filter lists.
///
/// The app stores this next to the compiled rules and recompiles when it differs, so a fix in the
/// parser, the compilers or the bundled starter lists reaches existing installs after an update.
/// `RuleCompilerRevisionTests` fails when the output changes and this number does not.
public enum RuleCompilerRevision {
    public static let current = 14
}
