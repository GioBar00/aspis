// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
import Foundation
import WebKit

/// Single files of the extension, for tests of one part of it without the others.
@MainActor
enum WorkerFiles {
    static func source(_ name: String) throws -> String {
        try String(contentsOf: WebExtensionServiceWorkerTests.resourcesURL.appending(path: name), encoding: .utf8)
    }

    /// Runs the body of a function beside these files of the worker.
    static func run(_ names: [String], _ script: String, _ arguments: [String: Any] = [:]) async throws -> String? {
        let sources = try (["background/state.js"] + names).map(source).joined(separator: "\n")
        return try await WKWebView().callAsyncJavaScript("""
        globalThis.chrome = globalThis.browser = { storage: { onChanged: { addListener() {} } } };
        \(sources)
        \(script)
        """, arguments: arguments, contentWorld: .page) as? String
    }
}
#endif
