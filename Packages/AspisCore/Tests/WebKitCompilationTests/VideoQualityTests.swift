// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
import AspisWebKitTesting
import Foundation
import Testing
import WebKit

@Suite("Add-on: Fixed Video Quality")
@MainActor
struct VideoQualityTests {
    @Test("Leaves the quality where YouTube's player looks for it, for an hour, and only while the add-on is on", arguments: [
        ("{ fixesVideoQuality: true, videoQuality: 1440 }", #"[1440,1440,60]"#),
        ("{ fixesVideoQuality: false, videoQuality: 1440 }", "null"), ("{ fixesVideoQuality: true }", "null"), ("undefined", "null"),
    ])
    func remembered(settings: String, expected: String) async throws {
        let webView = WKWebView()
        try await webView.show("<body></body>", at: "http://quality.example/")
        let found = try await webView.callAsyncJavaScript("""
        localStorage.clear();
        globalThis.browser = { storage: { local: { get: async () => ({ aspisSettings: \(settings) }) } } };
        await (0, eval)(script);
        const saved = JSON.parse(localStorage.getItem("yt-player-quality"));
        const { quality, previousQuality } = JSON.parse(saved?.data ?? "{}");
        return JSON.stringify(saved && [quality, previousQuality, (saved.expiration - saved.creation) / 60000]);
        """, arguments: ["script": try WorkerFiles.source("addon-quality.js")], contentWorld: .page) as? String
        #expect(found == expected)
    }
}
#endif
