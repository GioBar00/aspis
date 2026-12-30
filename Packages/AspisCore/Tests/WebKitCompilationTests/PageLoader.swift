// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
import Foundation
import Testing
import WebKit

/// Loads pages in a web view, one after another, and waits for each. The wait always ends: WebKit has been seen to give no answer at all on a
/// busy machine, and a test that waits for it would hold up all others until the whole run is cancelled.
@MainActor
final class PageLoader: NSObject, WKNavigationDelegate {
    struct NoPage: Error, CustomStringConvertible {
        let description: String
    }

    private let webView: WKWebView
    /// The page `load` waits for; a late callback of an earlier one must not end it.
    private var current: WKNavigation?
    private var waiting: CheckedContinuation<Bool, any Error>?

    init(_ webView: WKWebView) {
        self.webView = webView
        super.init()
        webView.navigationDelegate = self
    }

    /// False if the page could not be loaded, as when a rule blocks it. The limit is long, because all pages of a run share one thread:
    /// on GitHub's machines one may wait a minute for its turn.
    func load(within limit: Duration = .seconds(180), _ start: (WKWebView) -> WKNavigation?) async throws -> Bool {
        let watch = Task {
            try await Task.sleep(for: limit)
            end(.failure(NoPage(description: "WebKit said nothing about the page for \(limit)")))
        }
        defer { watch.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            waiting = continuation
            current = start(webView)
        }
    }

    private func end(_ result: Result<Bool, any Error>) {
        waiting?.resume(with: result)
        waiting = nil
        current = nil
    }

    private func end(_ navigation: WKNavigation?, loaded: Bool) {
        if navigation === current { end(.success(loaded)) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { end(navigation, loaded: true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { end(navigation, loaded: false) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { end(navigation, loaded: false) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { end(.failure(NoPage(description: "WebKit's process for the page ended"))) }
}

extension WKWebView {
    /// Shows `html` as if it came from `address`, and waits until it is there.
    func show(_ html: String, at address: String) async throws {
        let url = try #require(URL(string: address))
        try #require(try await PageLoader(self).load { $0.loadHTMLString(html, baseURL: url) })
    }
}

/// Ten seconds of silence, which a video element plays like a film.
let silentFilm: String = {
    let samples = Data(repeating: 128, count: 80_000)
    func bytes(_ value: Int, _ count: Int) -> Data { Data((0..<count).map { UInt8(value >> (8 * $0) & 0xFF) }) }
    let format = bytes(16, 4) + bytes(1, 2) + bytes(1, 2) + bytes(8_000, 4) + bytes(8_000, 4) + bytes(1, 2) + bytes(8, 2)
    let file = Data("RIFF".utf8) + bytes(36 + samples.count, 4) + Data("WAVEfmt ".utf8) + format + Data("data".utf8) + bytes(samples.count, 4) + samples
    return "data:audio/wav;base64," + file.base64EncodedString()
}()

@Suite("The tests' own page loader")
@MainActor
struct PageLoaderTests {
    @Test("A page that never comes ends the wait, and the next one loads")
    func neverComes() async throws {
        let loader = PageLoader(WKWebView())
        // Nothing starts, so WebKit has nothing to say.
        await #expect(throws: PageLoader.NoPage.self) { try await loader.load(within: .milliseconds(50)) { _ in nil } }
        #expect(try await loader.load { $0.loadHTMLString("<p>x</p>", baseURL: nil) })
    }
}
#endif
