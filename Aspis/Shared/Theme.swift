// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// Each theme has a colour set, an Icon Composer document and a preview picture. The last two are made by
/// `scripts/generate-app-icon.swift`.
extension AppTheme {
    var assetName: String { rawValue.capitalized }

    var color: Color { Color("Theme-\(assetName)") }

    var title: LocalizedStringResource {
        switch self {
        case .teal: .themeTeal
        case .bronze: .themeBronze
        case .indigo: .themeIndigo
        case .crimson: .themeCrimson
        }
    }
}

extension EnvironmentValues {
    /// For views that draw with the theme itself. Everything else uses `.tint`.
    @Entry var theme = AppTheme.teal
}

extension View {
    /// For the content of each window: everything in it takes the colour from there, sheets included. A sheet with a
    /// form needs `formStyle` again.
    func theme(_ theme: AppTheme) -> some View {
        environment(\.theme, theme)
            .tint(theme.color)
            .formStyle(.grouped)
    }
}

/// The surface of something that is chosen or on: a breath of the theme's colour that dark text stays readable on. Darkness
/// needs more of it to show at all.
struct ThemedSurface: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> some ShapeStyle {
        environment.theme.color.opacity(environment.colorScheme == .dark ? 0.3 : 0.14)
    }
}

extension ShapeStyle where Self == ThemedSurface {
    static var themedSurface: ThemedSurface { ThemedSurface() }
}
