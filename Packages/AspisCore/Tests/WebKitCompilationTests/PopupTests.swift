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

        /// - Parameters:
        ///   - answers: JavaScript with an answer for each type of message.
        ///   - stored: JavaScript with what the extension stored before.
        ///   - picture: JavaScript with what the page says about its video.
        ///   - isPatient: Whether the popup waits far longer for an answer than any test, instead of a tenth of its time.
        ///   - host: What the popup shows as the website's name once it is ready.
        init(answers: String, stored: String = "{}", picture: String = "null", isPatient: Bool = true, host: String = "shop.test") async throws {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            configuration.userContentController.addUserScript(WKUserScript(source: """
            const answers = \(answers), stored = \(stored);
            const wait = setTimeout;
            globalThis.setTimeout = (run, delay) => wait(run, delay * \(isPatient ? 10 : 0.1));
            globalThis.chrome = {
              i18n: { getMessage: (key, values = []) => [key, ...values].join(" "), getUILanguage: () => "en" },
              tabs: { query: async () => [{ id: 1, url: "https://www.shop.test/" }], reload: async () => {} },
              storage: { local: { get: async () => stored }, session: { get: async () => ({}) }, onChanged: { addListener: (tell) => { globalThis.tellStored = tell; } } },
              scripting: { executeScript: async () => [{ frameId: 0, result: \(picture) }] },
              runtime: { sendMessage: async ({ type }) => answers[type] ?? { ok: false } }
            };
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 600), configuration: configuration)
            let folder = WebExtensionServiceWorkerTests.resourcesURL
            webView.loadFileURL(folder.appending(path: "popup.html"), allowingReadAccessTo: folder)
            try await wait(for: "document.getElementById('site-host')?.textContent === '\(host)'")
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
    { hostname: "www.shop.test", isWebPage: true, isAllowlisted: false, settings: { isBlockingOn: true }, hiddenParts: [],
      partsInUse: ["ads"], partsOff: [], addons: [], addonParts: [], logs: [], meta: {} }
    """

    private static let nobody = "new Promise(() => {})"

    /// What the app told at the last sync, with something for each part of the popup.
    private static func stored(paused: String = "[]", settings: String = "") -> String {
        """
        { aspisMeta: {}, aspisAllowlist: \(paused), aspisSettings: { isBlockingOn: true, skipsSponsors: true, \(settings) },
          aspisPartsOff: { trackers: ["shop.test"], ads: ["other.test"] },
          aspisWebsites: { partsInUse: ["ads", "trackers", "autoplay"], pauseEnds: {},
            hiddenParts: [{ website: "shop.test", rule: "shop.test##.x1", selector: ".x1", title: "Banner", detail: "Image" }] } }
        """
    }

    private static let toggle = "(({ ariaChecked, disabled }) => [ariaChecked, disabled].join())(document.getElementById('site-toggle'))"

    @Test("The popup is complete before anybody answers")
    func ready() async throws {
        let popup = try await Popup(answers: "{ GET_POPUP_STATUS: \(Self.nobody) }", stored: Self.stored())
        #expect(try await popup.webView.evaluateJavaScript(Self.toggle) as? String == "true,false")
        #expect(try await values(of: popup) == "parts-section count_off 1,addons-section 1,hidden-section 1")
        #expect(try await switches(in: "parts-list", of: popup) == "part_trackers false")
        for id in ["picker-btn", "link-btn", "fix-btn", "advanced-hint"] { #expect(try await popup.isShown(id), "\(id)") }
    }

    @Test("If nobody answers, the popup says so, and what it shows stays true", arguments: [("[]", "true"), ("['shop.test']", "false")])
    func withoutAnswer(paused: String, isOn: String) async throws {
        let popup = try await Popup(answers: "{ GET_POPUP_STATUS: \(Self.nobody) }", stored: Self.stored(paused: paused), isPatient: false)
        try await popup.wait(for: "document.getElementById('status-banner').textContent === 'no_answer'")
        #expect(try await popup.webView.evaluateJavaScript(Self.toggle) as? String == "\(isOn),true")
        #expect(try await popup.isShown("site-toggle"))
    }

    @Test("The ring around what has the focus waits for the first key, because Safari puts the focus on a group by itself")
    func focusRing() async throws {
        let popup = try await Popup(answers: "{ GET_POPUP_STATUS: \(Self.nobody) }", stored: Self.stored())
        func usesKeys(after script: String) async throws -> Bool? {
            try await popup.webView.evaluateJavaScript("\(script); document.body.classList.contains('uses-keys')") as? Bool
        }
        #expect(try await usesKeys(after: "document.querySelector('#parts-section summary').focus()") == false)
        #expect(try await usesKeys(after: "document.activeElement.dispatchEvent(new KeyboardEvent('keydown', { key: 'Tab', bubbles: true }))") == true)
    }

    @Test("Without anything stored there is no switch before the answer")
    func nothingKnown() async throws {
        let popup = try await Popup(answers: "{ GET_POPUP_STATUS: \(Self.nobody) }", isPatient: false, host: "Aspis")
        for id in ["site-toggle", "picker-btn"] { #expect(try await !popup.isShown(id)) }
        try await popup.wait(for: "document.getElementById('status-banner').textContent === 'no_answer'")
        #expect(try await !popup.isShown("site-toggle"))
    }

    private static let later = "{ GET_POPUP_STATUS: new Promise((resolve) => { answer = resolve; }), TOGGLE_ALLOWLIST: { ok: true, isAllowlisted: true } }"

    @Test("The answer replaces what is stored, also when it comes late")
    func lateAnswer() async throws {
        let popup = try await Popup(answers: Self.later, stored: Self.stored(), isPatient: false)
        try await popup.wait(for: "document.getElementById('status-banner').textContent === 'no_answer'")
        _ = try await popup.webView.evaluateJavaScript("answer({ ...\(Self.shop), isAllowlisted: true }); 0")
        try await popup.wait(for: "!document.getElementById('site-toggle').disabled")
        #expect(try await popup.webView.evaluateJavaScript(Self.toggle) as? String == "false,false")
        #expect(try await popup.webView.evaluateJavaScript("document.getElementById('status-banner').textContent") as? String == "")
    }

    @Test("An answer to an older question does not undo what someone pressed meanwhile")
    func pressedMeanwhile() async throws {
        let popup = try await Popup(answers: Self.later, stored: Self.stored())
        _ = try await popup.webView.evaluateJavaScript("document.getElementById('site-toggle').click()")
        try await popup.wait(for: "document.getElementById('site-state').textContent === 'state_paused'")
        _ = try await popup.webView.evaluateJavaScript("answer(\(Self.shop)); 0")
        try await Task.sleep(for: .milliseconds(100))
        #expect(try await popup.webView.evaluateJavaScript(Self.toggle) as? String == "false,false")
    }

    @Test("The switch moves at once while Safari loads the change, and back if that fails")
    func movesAtOnce() async throws {
        let popup = try await Popup(answers: "{ GET_POPUP_STATUS: \(Self.shop), TOGGLE_ALLOWLIST: new Promise((resolve) => { answer = resolve; }) }")
        func state() async throws -> String? {
            try await popup.webView.evaluateJavaScript("\(Self.toggle) + document.getElementById('status-banner').textContent") as? String
        }
        try await popup.wait(for: "!document.getElementById('site-toggle').disabled")
        _ = try await popup.webView.evaluateJavaScript("document.getElementById('site-toggle').click()")
        #expect(try await state() == "false,trueswitching")
        _ = try await popup.webView.evaluateJavaScript("answer({ ok: false }); 0")
        try await popup.wait(for: "!document.getElementById('site-toggle').disabled")
        #expect(try await state() == "true,falsefailed")
    }

    @Test("A change that was loading before the popup opened is mentioned until it ends")
    func changeFromBefore() async throws {
        let popup = try await Popup(answers: "{ GET_POPUP_STATUS: { ...\(Self.shop), isChanging: true } }")
        try await popup.wait(for: "document.getElementById('status-banner').textContent === 'switching'")
        _ = try await popup.webView.evaluateJavaScript("answers.GET_POPUP_STATUS = \(Self.shop); tellStored({ aspisChange: {} }, 'session'); 0")
        try await popup.wait(for: "document.getElementById('status-banner').textContent === ''")
    }

    @Test("A video gets its button without an answer, and only while the add-on is on", arguments: [true, false])
    func picture(isOn: Bool) async throws {
        let popup = try await Popup(answers: "{ GET_POPUP_STATUS: \(Self.nobody) }", stored: Self.stored(settings: "popsOutVideos: \(isOn)"),
                                    picture: "{ weight: 1, isOut: false }", isPatient: false)
        try await popup.wait(for: "document.getElementById('status-banner').textContent === 'no_answer'")
        #expect(try await popup.isShown("picture-btn") == isOn)
    }

    @Test("The question whether the website works comes alone, and screen readers go to it")
    func question() async throws {
        let popup = try await Popup(answers: "{ GET_POPUP_STATUS: \(Self.shop), START_FIX: { ok: true, step: 'page' } }")
        #expect(try await popup.isShown("fix-btn"))
        #expect(try await !popup.isShown("fix-section"))
        _ = try await popup.webView.evaluateJavaScript("document.getElementById('fix-btn').focus(); document.getElementById('fix-btn').click()")
        try await popup.wait(for: "document.activeElement.id === 'fix-section'")
        #expect(try await popup.isShown("fix-section"))
        for id in ["fix-btn", "site-toggle", "picker-btn", "link-btn", "groups"] { #expect(try await !popup.isShown(id)) }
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
        try await popup.wait(for: "document.getElementById('status-banner').textContent === 'fix_found part_ads'")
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

    /// The switches in a list, each with its name and state.
    private func switches(in list: String, of popup: Popup) async throws -> String? {
        try await popup.webView.evaluateJavaScript("""
        Array.from(document.querySelectorAll("#\(list) [role=switch]"), (row) => row.textContent + " " + row.getAttribute("aria-checked")).join()
        """) as? String
    }

    /// What the lines of the groups say: how much is in them, or how much of it is off.
    private func values(of popup: Popup) async throws -> String? {
        try await popup.webView.evaluateJavaScript("""
        Array.from(document.querySelectorAll("#groups details:not([hidden])"), (group) => group.id + " " + group.querySelector(".value").textContent).join()
        """) as? String
    }

    @Test("Groups are closed at first, say how much is in them or off, and only one is open at a time")
    func groups() async throws {
        let popup = try await Popup(answers: """
        { GET_POPUP_STATUS: { \(Self.withAddons), settings: { isBlockingOn: true, isAdvanced: true }, logs: [],
            hiddenParts: [{ rule: "shop.test##.x1", selector: ".x1", title: "Banner", detail: "Image" }] }, SET_PARTS_OFF: { ok: true } }
        """)
        try await popup.wait(for: "document.getElementById('hidden-section').checkVisibility()")
        #expect(try await values(of: popup) == "parts-section count_off 1,addons-section count_off 1,hidden-section 1,advanced-section 0")
        func open() async throws -> String? {
            try await popup.webView.evaluateJavaScript("Array.from(document.querySelectorAll('details[open]'), ({ id }) => id).join()") as? String
        }
        #expect(try await open() == "")
        for id in ["parts-section", "hidden-section"] {
            _ = try await popup.webView.evaluateJavaScript("document.querySelector('#\(id) summary').click()")
            #expect(try await open() == id)
        }
        // The line follows its switches.
        _ = try await popup.webView.evaluateJavaScript("document.querySelectorAll('#parts-list [role=switch]')[1].click()")
        try await popup.wait(for: "document.querySelector('#parts-section .value').textContent === '2'")
    }

    @Test("Without a website there is only its card, and no empty frame for tools or groups")
    func withoutWebsite() async throws {
        let popup = try await Popup(answers: "{ GET_POPUP_STATUS: { ...\(Self.shop), isWebPage: false, settings: { isBlockingOn: true } } }", host: "Aspis")
        try await popup.wait(for: "document.getElementById('site-state').textContent === 'no_website'")
        #expect(try await popup.webView.evaluateJavaScript("['.tools', '.groups'].some((name) => document.querySelector(name).checkVisibility())") as? Bool == false)
    }

    @Test("The tools stand beside each other, also in the narrowest window")
    func tools() async throws {
        let popup = try await Popup(answers: "{ GET_POPUP_STATUS: { ...\(Self.shop), settings: { isBlockingOn: true, popsOutVideos: true } } }",
                                    picture: "{ weight: 1, isOut: false }")
        try await popup.wait(for: "document.getElementById('picture-btn').checkVisibility()")
        let rows = try await popup.webView.evaluateJavaScript("""
        new Set(Array.from(document.querySelectorAll(".tool:not([hidden])"), (tool) => tool.getBoundingClientRect().top)).size
        """) as? Int
        #expect(rows == 1)
    }

    /// The website has an add-on of its own, and two for all websites are on. One of them is off here, as are the trackers and an add-on that is off everywhere.
    private static let withAddons = """
    ...\(shop), addons: ["skipsSponsors"], addonParts: ["autoplay", "videoControls", "copyAndPaste", "doNotSell"],
    partsInUse: ["ads", "trackers", "autoplay", "doNotSell"], partsOff: ["trackers", "doNotSell", "copyAndPaste"]
    """

    @Test("Switches for parts are for Advanced Mode, except those that are off. The add-ons that are on have a list of their own in both modes")
    func parts() async throws {
        for (isAdvanced, expected) in [(true, "part_ads true,part_trackers false"), (false, "part_trackers false")] {
            let popup = try await Popup(answers: "{ GET_POPUP_STATUS: { \(Self.withAddons), settings: { isBlockingOn: true, isAdvanced: \(isAdvanced) } } }")
            try await popup.wait(for: "document.getElementById('parts-section').checkVisibility()")
            #expect(try await switches(in: "parts-list", of: popup) == expected)
            #expect(try await switches(in: "addons-list", of: popup) == "addon_sponsors true,part_autoplay true,part_do_not_sell false")
        }
    }

    @Test("A switch for one website sends everything that is off there, from both lists")
    func partsTogether() async throws {
        let popup = try await Popup(answers: "{ GET_POPUP_STATUS: { \(Self.withAddons) }, SET_PARTS_OFF: { ok: true } }")
        try await popup.wait(for: "document.getElementById('parts-section').checkVisibility()")
        _ = try await popup.webView.evaluateJavaScript("""
        sent = []; send = chrome.runtime.sendMessage; chrome.runtime.sendMessage = (message) => { sent.push(message); return send(message); };
        document.querySelectorAll("#addons-list [role=switch]")[1].click(); document.querySelector("#parts-list [role=switch]").click();
        """)
        try await popup.wait(for: "sent.length === 2")
        let sent = try await popup.webView.evaluateJavaScript("sent.map(({ type, domain, parts }) => [type, domain, ...parts.toSorted()].join(' ')).join()") as? String
        #expect(sent == "SET_PARTS_OFF www.shop.test autoplay copyAndPaste doNotSell trackers,SET_PARTS_OFF www.shop.test autoplay copyAndPaste doNotSell")
    }

    @Test("Add-ons go on while blocking is off, but not where Aspis is paused, and make room for the question of what breaks a website", arguments: [
        ("settings: { isBlockingOn: false }", true), ("isAllowlisted: true", false), ("fixStep: 'page'", false),
    ])
    func whenAddonsAreShown(state: String, isShown: Bool) async throws {
        let popup = try await Popup(answers: "{ GET_POPUP_STATUS: { \(Self.withAddons), \(state) } }")
        #expect(try await popup.isShown("addons-section") == isShown)
    }
}
#endif
