// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
import AppKit
import AspisCore

/// macOS cannot switch an app to another icon, but a running app can show its own picture in the Dock. After the app
/// quits, the Dock shows the app's icon again.
@MainActor
enum DockIcon {
    private static var theme = AppTheme.teal
    private static var appearanceObserver: NSKeyValueObservation?

    /// The Dock starts with the app's own icon each time Aspis appears in it.
    static func refresh() { show(theme) }

    static func show(_ newTheme: AppTheme) {
        theme = newTheme
        // Teal is the app's icon, which macOS draws itself, in every icon style.
        let name = theme == .teal ? nil : "DockIcon-\(theme.assetName)-\(isDark ? "Dark" : "Light")"
        NSApplication.shared.applicationIconImage = name.flatMap { NSImage(named: $0) }

        guard appearanceObserver == nil else { return }
        appearanceObserver = NSApplication.shared.observe(\.effectiveAppearance) { _, _ in
            Task { @MainActor in show(theme) }
        }
    }

    /// Follows the icon style chosen in System Settings, such as `RegularDark` or `RegularAutomatic`. There is no API
    /// for it. Without the setting, icons are light also in dark mode.
    private static var isDark: Bool {
        let style = UserDefaults.standard.string(forKey: "AppleIconAppearanceTheme") ?? ""
        if style.hasSuffix("Automatic") {
            return NSApplication.shared.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        }
        return style.hasSuffix("Dark")
    }
}
#endif
