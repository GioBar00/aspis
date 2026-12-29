// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import AspisModel
import Foundation
import Testing
#if canImport(WebKit) && os(macOS)
import WebKit

/// The page's title says what happened, because asking the page with a script counts as someone pressing something.
@Suite("Add-ons: the script that stops videos from starting by themselves", .serialized)
@MainActor
struct AutoplayScriptTests {
    /// Ten seconds of silence, which a video element plays like a film.
    private static let film: String = {
        let samples = Data(repeating: 128, count: 80_000)
        func bytes(_ value: Int, _ count: Int) -> Data { Data((0..<count).map { UInt8(value >> (8 * $0) & 0xFF) }) }
        let format = bytes(16, 4) + bytes(1, 2) + bytes(1, 2) + bytes(8_000, 4) + bytes(8_000, 4) + bytes(1, 2) + bytes(8, 2)
        let file = Data("RIFF".utf8) + bytes(36 + samples.count, 4) + Data("WAVEfmt ".utf8) + format + Data("data".utf8) + bytes(samples.count, 4) + samples
        return "data:audio/wav;base64," + file.base64EncodedString()
    }()

    private static let page = """
    <html><body>
    <video id="itself" muted src="\(film)" style="position:absolute;top:0;left:0;width:200px;height:100px"></video>
    <video id="asked" muted src="\(film)" style="position:absolute;top:200px;left:0;width:200px;height:100px"></video>
    <video id="after" muted src="\(film)" style="position:absolute;top:200px;left:0;width:200px;height:100px"></video>
    <iframe></iframe>
    <script>
      const film = (id) => document.getElementById(id);
      let answer = "played";
      // As with `autoplay`, which WebKit ignores without a window: it starts, and nobody called this page's `play()`.
      frames[0].HTMLMediaElement.prototype.play.call(film("itself")).catch(() => {});
      film("asked").play().catch((error) => { answer = error.name; });
      setTimeout(() => { document.title = [film("itself").paused, answer, film("asked").paused].join(" "); }, 1200);
    </script></body></html>
    """

    @available(macOS 15.4, *)
    private func title(of website: String, in browser: ExtensionBrowser, isAnyOf expected: [String]) async throws -> String? {
        browser.webView.load(URLRequest(url: try #require(URL(string: "http://\(website)/"))))
        try await Task.sleep(for: .seconds(1.6))
        return browser.webView.title.flatMap { expected.contains($0) ? $0 : nil }
    }

    @Test("Videos wait while it is on, not on websites without it, and play for whoever presses something")
    func stops() async throws {
        guard #available(macOS 15.4, *) else { return }
        let browser = try await ExtensionBrowser(
            snapshotRules: "", liveRules: "", pages: ["film.test": Self.page, "other.test": Self.page, "paused.test": Self.page]
        ) {
            $0.addOns.stopsAutoplay = true
            $0.setPartsOff([.autoplay], on: "other.test")
            $0.setPaused(true, on: "paused.test")
        }
        // A page this small asks before the script is there. Then its film is stopped at once instead.
        let waits = ["true NotAllowedError true", "true AbortError true"]
        _ = try await browser.eventually("films that wait") { try await title(of: "film.test", in: browser, isAnyOf: waits) }
        #expect(try await browser.js("(film('asked').play().catch(() => {}), film('asked').paused)") == "0")
        // What follows at the same place belongs to it, also long after the press.
        #expect(try await browser.js("(film('asked').pause(), film('after').play().catch(() => {}), film('after').paused)") == "0")

        for website in ["other.test", "paused.test"] {
            _ = try await browser.eventually("films on \(website)") { try await title(of: website, in: browser, isAnyOf: ["false played false"]) }
        }
        browser.close()
    }
}
#endif
