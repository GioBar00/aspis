// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
import AppKit
import Carbon.HIToolbox
import Observation

/// Aspis lives in the menu bar (`LSUIElement`). It is in the Dock and the app switcher only while one of its windows is
/// open, and opens its window when someone opens the app, but not when macOS starts it at login.
@Observable
@MainActor
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    /// Counted up to open the main window, which only SwiftUI can do.
    private(set) var mainWindowRequests = 0
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    /// A link started Aspis, so what it leads to opens instead of the main window.
    @ObservationIgnored private var openedLink = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        observeWindows()
        if !Self.wasStartedAtLogin, !openedLink { mainWindowRequests += 1 }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        openedLink = true
        urls.forEach(AppNavigation.shared.open)
    }

    /// Someone opened Aspis again, for example in the Finder, while it was only in the menu bar.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if hasVisibleWindows { return true }
        mainWindowRequests += 1
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Call before opening a window: an app that is not in the Dock opens it behind the others.
    static func comeForward() {
        if NSApplication.shared.activationPolicy() != .regular {
            NSApplication.shared.setActivationPolicy(.regular)
            DockIcon.refresh()
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    private func observeWindows() {
        observers = [NSWindow.didBecomeMainNotification, NSWindow.willCloseNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                // Afterwards, because a window that is closing still counts as open.
                Task { @MainActor in Self.matchDockToWindows() }
            }
        }
    }

    private static func matchDockToWindows() {
        let app = NSApplication.shared
        // Not the menu bar panel or an open dialog. A window in the Dock is open too.
        let hasWindow = app.windows.contains { window in
            !(window is NSPanel) && window.styleMask.contains(.titled) && (window.isVisible || window.isMiniaturized)
        }
        if hasWindow {
            if app.activationPolicy() != .regular { comeForward() }
        } else if app.activationPolicy() != .accessory {
            app.setActivationPolicy(.accessory)
        }
    }

    /// Only known while the app launches.
    private static var wasStartedAtLogin: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == AEEventID(kAEOpenApplication)
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }
}
#endif
