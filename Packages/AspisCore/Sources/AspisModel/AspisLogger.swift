// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
import OSLog

/// Privacy-preserving, strictly local structured logging categories for Aspis (`os.Logger`).
///
/// Never transmits logs off-device. All user-specific strings (domains, URLs, paths) must be
/// logged with default `.private` privacy so they are redacted in Console outside attached debugging.
public enum AspisLog {
    private static let subsystem = ContentBlockerSlot.appBundleIdentifier

    public static let storage = Logger(subsystem: subsystem, category: "storage")
    public static let updater = Logger(subsystem: subsystem, category: "updater")
    public static let background = Logger(subsystem: subsystem, category: "background")
    public static let safari = Logger(subsystem: subsystem, category: "safari")
    public static let ai = Logger(subsystem: subsystem, category: "ai")
}
