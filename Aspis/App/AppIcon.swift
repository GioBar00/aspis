// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// The app's icon in the colour of the theme.
@MainActor
enum AppIcon {
    /// iOS keeps the icon by itself, so it can differ from the theme, for example after a backup was restored.
    static func show(_ theme: AppTheme) async throws {
        #if os(iOS)
        // iOS tells the user about every change, so ask only for a real one.
        let icon = theme == .teal ? nil : "AppIcon-\(theme.assetName)"
        let app = UIApplication.shared
        guard app.applicationState == .active, app.supportsAlternateIcons, app.alternateIconName != icon else { return }
        try await app.setAlternateIconName(icon)
        #else
        DockIcon.show(theme)
        #endif
    }
}
