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
    <video id="again" muted src="\(film)" style="position:absolute;top:400px;left:0;width:200px;height:100px"></video>
    <iframe></iframe>
    <script>
      const film = (id) => document.getElementById(id);
      let answer = "played";
      // As with `autoplay`, which WebKit ignores without a window: it starts, and nobody called this page's `play()`.
      frames[0].HTMLMediaElement.prototype.play.call(film("itself")).catch(() => {});
      film("asked").play().catch(() => {});
      // The page asks before the script is there, and goes on asking. Films that already play are stopped then.
      setInterval(() => {
        if (film("again").paused) film("again").play().then(() => { answer = "played"; }, (error) => { answer = error.name; });
        document.title = [film("itself").paused, film("asked").paused, answer].join(" ");
      }, 100);
    </script></body></html>
    """

    @Test("Videos wait while it is on, not on websites without it, and play for whoever presses something")
    func stops() async throws {
        guard #available(macOS 15.4, *) else { return }
        let browser = try await ExtensionBrowser(
            snapshotRules: "", liveRules: "", pages: ["film.test": Self.page, "other.test": Self.page, "paused.test": Self.page]
        ) {
            $0.addOns[.stopAutoplay] = true
            $0.setPartsOff([.autoplay], on: "other.test")
            $0.setPaused(true, on: "paused.test")
        }
        func open(_ website: String) throws { browser.webView.load(URLRequest(url: try #require(URL(string: "http://\(website)/")))) }
        // The first pages may come before the extension is ready. Each has a few seconds, because a busy machine brings the script late.
        try await browser.eventually("films that wait", timeout: .seconds(60)) {
            try open("film.test")
            for _ in 0..<40 {
                try await Task.sleep(for: .milliseconds(100))
                if browser.webView.title == "true true NotAllowedError" { return () }
            }
            return nil
        }
        #expect(try await browser.js("(film('asked').play().catch(() => {}), film('asked').paused)") == "0")
        // What follows at the same place belongs to it, also long after the press.
        #expect(try await browser.js("(film('asked').pause(), film('after').play().catch(() => {}), film('after').paused)") == "0")

        for website in ["other.test", "paused.test"] {
            try open(website)
            try await browser.eventually("films on \(website)") {
                browser.webView.url?.host() == website && browser.webView.title == "false false played" ? () : nil
            }
            // The script would come a moment after the page.
            try await Task.sleep(for: .seconds(1))
            #expect(browser.webView.title == "false false played")
        }
        browser.close()
    }
}
#endif
