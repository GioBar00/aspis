// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(iOS)
import AspisCore
import SwiftUI

/// The theme for what the system draws and SwiftUI's tint does not reach.
@MainActor
enum UIKitTheme {
    static func show(_ theme: AppTheme) {
        let color = UIColor(theme.color)
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        for window in windows { window.tintColor = color } // The buttons of alerts and questions.
        guard #available(iOS 26, *) else { return }
        // The back button is black or white there, although the buttons beside it follow the tint. Only its picture can bring
        // a colour.
        let arrow = UIImage(systemName: "chevron.backward")?.withTintColor(color, renderingMode: .alwaysOriginal)
        // Without a background of its own the bar keeps the look of the system, which blurs what scrolls below it.
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.setBackIndicatorImage(arrow, transitionMaskImage: arrow)
        // For the bars to come, and those that are already on the screen when the theme changes.
        for bar in [UINavigationBar.appearance()] + windows.flatMap(\.navigationBars) {
            bar.standardAppearance = appearance
            bar.scrollEdgeAppearance = appearance
        }
    }
}

private extension UIView {
    var navigationBars: [UINavigationBar] {
        subviews.flatMap { ($0 as? UINavigationBar).map { [$0] } ?? $0.navigationBars }
    }
}
#endif
