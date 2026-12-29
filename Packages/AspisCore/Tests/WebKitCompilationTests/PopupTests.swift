// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
import Testing
#if canImport(WebKit) && os(macOS)
import WebKit

/// The page behind the Aspis button in Safari, with a stand-in for the background script.
@MainActor
@Suite("Aspis: Extra: the popup")
struct PopupTests {
    @MainActor
    private struct Popup {
        let webView: WKWebView

        /// - Parameter answers: JavaScript with an answer for each type of message.
        init(answers: String) async throws {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            configuration.userContentController.addUserScript(WKUserScript(source: """
            const answers = \(answers);
            globalThis.chrome = {
              i18n: { getMessage: (key, values = []) => [key, ...values].join(" "), getUILanguage: () => "en" },
              tabs: { query: async () => [{ id: 1, url: "https://www.shop.test/" }], reload: async () => {} },
              runtime: { sendMessage: async ({ type }) => answers[type] ?? { ok: false } }
            };
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 600), configuration: configuration)
            let folder = WebExtensionServiceWorkerTests.resourcesURL
            webView.loadFileURL(folder.appending(path: "popup.html"), allowingReadAccessTo: folder)
            try await wait(for: "document.getElementById('site-host')?.textContent === 'www.shop.test'")
        }

        func wait(for condition: String) async throws {
            for _ in 0..<200 {
                if try await webView.evaluateJavaScript("Boolean(\(condition))") as? Bool == true { return }
                try await Task.sleep(for: .milliseconds(25))
            }
            Issue.record("Never came true: \(condition)")
        }

        func isShown(_ id: String) async throws -> Bool {
            try await webView.evaluateJavaScript("document.getElementById('\(id)').checkVisibility()") as? Bool == true
        }
    }

    private static let shop = """
    { hostname: "www.shop.test", isWebPage: true, isAllowlisted: false, settings: { isBlockingOn: true }, hiddenParts: [], partsInUse: ["ads"], partsOff: [] }
    """

    @Test("The question whether the website works comes alone, and screen readers go to it")
    func question() async throws {
        let popup = try await Popup(answers: "{ GET_POPUP_STATUS: \(Self.shop), START_FIX: { ok: true, step: 'page' } }")
        #expect(try await popup.isShown("fix-btn"))
        #expect(try await !popup.isShown("fix-section"))
        _ = try await popup.webView.evaluateJavaScript("document.getElementById('fix-btn').focus(); document.getElementById('fix-btn').click()")
        try await popup.wait(for: "document.activeElement.id === 'fix-section'")
        #expect(try await popup.isShown("fix-section"))
        for id in ["fix-btn", "site-toggle", "picker-btn"] { #expect(try await !popup.isShown(id)) }
        // It has to stay there once the button that was pressed is done.
        try await popup.wait(for: "!document.querySelector('[aria-busy]')")
        #expect(try await popup.webView.evaluateJavaScript("document.activeElement.id") as? String == "fix-section")
    }

    @Test("A report is offered once the part is found, and only in builds that have reports", arguments: [true, false])
    func report(isOffered: Bool) async throws {
        let popup = try await Popup(answers: """
        { GET_POPUP_STATUS: { ...\(Self.shop), settings: { isBlockingOn: true, offersReports: \(isOffered) }, fixStep: "ads" },
          ANSWER_FIX: { ok: true, isFixed: true, found: "ads" } }
        """)
        #expect(try await !popup.isShown("report-section"))
        _ = try await popup.webView.evaluateJavaScript("document.getElementById('fix-yes').click()")
        try await popup.wait(for: "document.getElementById('status-banner').textContent === 'fix_found'")
        #expect(try await popup.isShown("report-section") == isOffered)
    }

    @Test("What was hidden is there in the app's words, and its selector only in Advanced Mode", arguments: [false, true])
    func hiddenParts(isAdvanced: Bool) async throws {
        let popup = try await Popup(answers: """
        { GET_POPUP_STATUS: { ...\(Self.shop), settings: { isBlockingOn: true, isAdvanced: \(isAdvanced) },
            hiddenParts: [{ rule: "shop.test##.x1", selector: ".x1", title: "“Get our app”", detail: "Image · Hidden today" }] },
          SHOW_HIDDEN_PART: { ok: true } }
        """)
        let list = "document.getElementById('hidden-list')"
        try await popup.wait(for: "\(list).children.length === 1")
        #expect(try await popup.webView.evaluateJavaScript("[...\(list).querySelectorAll('span, .muted, code')].map((e) => e.textContent).join('|')") as? String
            == "“Get our app”|Image · Hidden today" + (isAdvanced ? "|.x1" : ""))
        #expect(try await popup.webView.evaluateJavaScript("\(list).querySelector('button').ariaLabel") as? String == "show_again_label “Get our app”")
        _ = try await popup.webView.evaluateJavaScript("\(list).querySelector('button').click()")
        try await popup.wait(for: "!document.getElementById('hidden-section').checkVisibility()")
    }

    @Test("The shield is grey where nothing is blocked")
    func logo() async throws {
        func logo(isPaused: Bool, isBlockingOn: Bool = true) async throws -> String? {
            let popup = try await Popup(answers: """
            { GET_POPUP_STATUS: { ...\(Self.shop), isAllowlisted: \(isPaused), settings: { isBlockingOn: \(isBlockingOn), theme: "crimson" } } }
            """)
            return try await popup.webView.evaluateJavaScript("document.getElementById('logo').getAttribute('src')") as? String
        }
        #expect(try await logo(isPaused: false) == "icons/crimson-96.png")
        #expect(try await logo(isPaused: true) == "icons/icon-96.png")
        #expect(try await logo(isPaused: false, isBlockingOn: false) == "icons/icon-96.png")
    }

    @Test("A pause can get an end, and the popup says when it is")
    func pauseLength() async throws {
        let popup = try await Popup(answers: """
        { GET_POPUP_STATUS: \(Self.shop), TOGGLE_ALLOWLIST: { ok: true, isAllowlisted: true },
          SET_PAUSE_LENGTH: { ok: true, pauseEnd: new Date().setHours(23, 59, 0, 0) } }
        """)
        func press(_ button: String) async throws { _ = try await popup.webView.evaluateJavaScript("document.querySelector('\(button)').click()") }
        func isAlwaysShown() async throws -> Bool? {
            try await popup.webView.evaluateJavaScript("document.querySelector('[data-length=always]').checkVisibility()") as? Bool
        }
        #expect(try await !popup.isShown("pause-section"))
        try await press("#site-toggle")
        try await popup.wait(for: "document.getElementById('site-state').textContent === 'state_paused'")
        #expect(try await popup.isShown("pause-section"))
        #expect(try await isAlwaysShown() == false) // It has no end yet.
        try await press("[data-length=hour]")
        try await popup.wait(for: "document.getElementById('site-state').textContent.startsWith('state_paused_until 11:59')")
        #expect(try await isAlwaysShown() == true)
    }

    @Test("The page's link is copied without its codes, or the popup says that it failed")
    func cleanLink() async throws {
        for (answer, expected) in [("{ ok: true, link: 'https://www.shop.test/item' }", "link_copied https://www.shop.test/item"), ("{ ok: false }", "failed ")] {
            let popup = try await Popup(answers: "{ GET_POPUP_STATUS: \(Self.shop), CLEAN_LINK: \(answer) }")
            // Never the Mac's own clipboard.
            _ = try await popup.webView.evaluateJavaScript("""
            copied = "";
            globalThis.ClipboardItem = class { constructor(items) { this.items = items; } };
            Object.defineProperty(navigator, "clipboard", { value: { write: async ([item]) => { copied = await (await item.items["text/plain"]).text(); } } });
            document.getElementById("link-btn").click();
            """)
            try await popup.wait(for: "document.getElementById('status-banner').textContent + ' ' + copied === '\(expected)'")
        }
    }

    @Test("Switches for parts are for Advanced Mode, except those that are off and those of add-ons")
    func parts() async throws {
        func titles(isAdvanced: Bool) async throws -> String? {
            let popup = try await Popup(answers: """
            { GET_POPUP_STATUS: { ...\(Self.shop), settings: { isBlockingOn: true, isAdvanced: \(isAdvanced) }, partsInUse: ["ads", "trackers", "autoplay", "videoControls"], partsOff: ["trackers"] } }
            """)
            return try await popup.webView.evaluateJavaScript("""
            Array.from(document.querySelectorAll("#parts-list [role=switch]"), (row) => row.textContent + row.getAttribute("aria-checked")).join()
            """) as? String
        }
        #expect(try await titles(isAdvanced: true) == "part_adstrue,part_trackersfalse,part_autoplaytrue,part_video_controlstrue")
        #expect(try await titles(isAdvanced: false) == "part_autoplaytrue,part_video_controlstrue,part_trackersfalse")
    }
}
#endif
