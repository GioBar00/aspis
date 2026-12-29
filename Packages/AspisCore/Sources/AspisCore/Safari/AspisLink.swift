// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
#if os(macOS)
import AppKit
#endif

/// A filter list to fill in for someone, who then decides about it.
public struct OfferedList: Identifiable, Equatable, Sendable {
    public let name: String
    public let address: String
    public var id: String { address }

    public init(name: String = "", address: String = "") {
        self.name = name
        self.address = address
    }
}

/// The links that open a page of the app. The app decides what each one does, see `AppNavigation`.
public enum AspisLink {
    /// The settings, where Advanced Mode is. `WebExtension/popup.html` has it too.
    public static let advancedMode = URL(string: "aspis://settings/advanced")!

    /// The list in a link such as `abp:subscribe?location=https%3A%2F%2Fexample.com%2Flist.txt&title=Example`. Websites with filter lists have them
    /// for all ad blockers since Adblock Plus. Nothing without the address of a public server.
    public static func offeredList(in url: URL) -> OfferedList? {
        guard let link = URLComponents(url: url, resolvingAgainstBaseURL: false), link.scheme?.lowercased() == "abp",
              (link.host ?? link.path).lowercased() == "subscribe" else { return nil }
        func value(_ name: String) -> String { link.queryItems?.first { $0.name == name }?.value ?? "" }
        guard let address = EphemeralHTTPSClient.publicURL(from: value("location"))?.absoluteString else { return nil }
        return OfferedList(name: String(value("title").split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(100)), address: address)
    }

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
