// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// The filter lists that come with the app, so that it blocks before the first update.
public enum BundledStarterLists {
    public static func load(named resourceName: String) -> String? {
        guard let url = Bundle.module.url(
            forResource: resourceName,
            withExtension: "txt",
            subdirectory: "BundledLists"
        ) ?? Bundle.module.url(forResource: resourceName, withExtension: "txt") else {
            return nil
        }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    public static func webExtensionStarterBaseline() -> String? {
        load(named: "starter-extra")
    }
}
