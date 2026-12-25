// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
import AppKit
import AspisCore
import SwiftUI
import Synchronization

/// The theme for the chosen entry of a menu, which SwiftUI's tint does not reach.
///
/// AppKit takes its colour from `NSColor.controlAccentColor`, the one accent colour an app can have, and has no way to set
/// another while the app runs. So that property answers with the theme's colour while a menu is open, and everything else stays as
/// it is. Should AppKit stop asking the property, menus are teal again.
@MainActor
enum AppKitTheme {
    private static var theme = AppTheme.teal
    private static var openMenus = 0
    private static var observers: [any NSObjectProtocol] = []
    /// AppKit may ask for it from any thread.
    private nonisolated static let menuColor = Mutex<NSColor?>(nil)

    static func show(_ newTheme: AppTheme) {
        theme = newTheme
        guard observers.isEmpty else { return }
        replaceAccentColor()
        observers = [(NSMenu.didBeginTrackingNotification, 1), (NSMenu.didEndTrackingNotification, -1)].map { name, change in
            // Without a queue it is called at once, before the menu is drawn.
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in
                MainActor.assumeIsolated { menusChanged(by: change) }
            }
        }
    }

    private static func menusChanged(by change: Int) {
        openMenus = max(0, openMenus + change)
        // A colour someone chose for all apps in System Settings goes first, as everywhere on the Mac.
        let isChosen = UserDefaults.standard.object(forKey: "AppleAccentColor") != nil
        let color = openMenus > 0 && !isChosen ? menuColor(of: theme) : nil
        menuColor.withLock { $0 = color }
    }

    /// Looks like the theme's colour but is not equal to it. AppKit draws a switch whose tint equals the accent colour as if it
    /// had no tint, so the switches behind an open menu would turn teal.
    private static func menuColor(of theme: AppTheme) -> NSColor {
        let color = NSColor(theme.color)
        return NSColor(name: "AspisMenu") { _ in color }
    }

    private static func replaceAccentColor() {
        let selector = #selector(getter: NSColor.controlAccentColor)
        guard let method = class_getClassMethod(NSColor.self, selector) else { return }
        typealias Getter = @convention(c) (AnyObject, Selector) -> NSColor
        let original = unsafeBitCast(method_getImplementation(method), to: Getter.self)
        let answer: @convention(block) @Sendable (AnyObject) -> NSColor = { type in
            menuColor.withLock { $0 } ?? original(type, selector)
        }
        method_setImplementation(method, imp_implementationWithBlock(answer))
    }
}
#endif
