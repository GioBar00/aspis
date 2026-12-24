// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
#if os(macOS)
import AppKit
#endif

/// The links that open a page of the app. The app decides what each one does, see `AppNavigation`.
public enum AspisLink {
    /// The settings, where Advanced Mode is. `WebExtension/popup.html` has it too.
    public static let advancedMode = URL(string: "aspis://settings/advanced")!

    #if os(macOS)
    /// Opens a link from an extension inside the app, in that very app, although other copies may be on this Mac.
    static func openInContainingApp(_ url: URL, extensionURL: URL = Bundle.main.bundleURL) async -> Bool {
        guard let app = containingApp(of: extensionURL) else { return false }
        return (try? await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: .init())) != nil
    }

    /// `Aspis.app` for `Aspis.app/Contents/PlugIns/AspisWebExtension.appex`.
    static func containingApp(of extensionURL: URL) -> URL? {
        let app = extensionURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return extensionURL.pathExtension == "appex" && app.pathExtension == "app" ? app : nil
    }
    #endif
}
