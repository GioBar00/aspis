// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Runtime-resolved build flavor distinguishing full-power builds from
/// an App Store–compliant distribution subset.
///
/// Resolved from the host/extension bundle's `Info.plist` key `AspisBuildFlavor`
/// (populated by `Config/Personal.xcconfig` vs `Config/AppStore.xcconfig`), rather than
/// `#if` flags inside SwiftPM targets (which do not inherit Xcode target compilation conditions).
public enum BuildFlavor: String, Codable, Sendable, Equatable {
    case personal
    case appStore

    public static let infoPlistKey = "AspisBuildFlavor"

    public static var current: BuildFlavor {
        from(infoDictionary: Bundle.main.infoDictionary)
    }

    public static func from(infoDictionary: [String: Any]?) -> BuildFlavor {
        if let raw = infoDictionary?[infoPlistKey] as? String {
            let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if let parsed = BuildFlavor(rawValue: normalized) {
                return parsed
            }
            if normalized.lowercased() == "appstore" {
                return .appStore
            }
        }
        return .personal
    }
}
