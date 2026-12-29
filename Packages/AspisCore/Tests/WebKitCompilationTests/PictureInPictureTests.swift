// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import Foundation
import Testing
#if canImport(JavaScriptCore)
import JavaScriptCore

@Suite("Add-ons: the button for Picture in Picture")
struct PictureInPictureTests {
    private let harness: WebExtensionServiceWorkerTests.Harness

    /// The worker with stand-ins for a tab's frames, each with a document of its own. A script runs in them as Safari would run it.
    init() async throws {
        harness = try await WebExtensionServiceWorkerTests.Harness(customRules: "")
        try harness.loadWorker()
        harness.js("""
        globalThis.setTimeout = (f) => { f(); return 1; };
        globalThis.makeVideo = (width, { paused = true, mode = "inline", refuses = false, can = true } = {}) => ({
          localName: "video", paused, webkitPresentationMode: mode, disablePictureInPicture: true,
          webkitSupportsPresentationMode: () => can,
          webkitSetPresentationMode(mode) { if (!refuses) this.webkitPresentationMode = mode; },
          getBoundingClientRect: () => ({ width, height: 100 })
        });
        globalThis.page = (...elements) => ({ querySelectorAll: () => elements });
        globalThis.__frames = {};
        chrome.scripting.executeScript = async ({ target, func, args }) => {
          const answers = [];
          for (const id of target.frameIds ?? Object.keys(__frames).map(Number)) {
            globalThis.document = __frames[id];
            answers.push({ frameId: id, result: await func(...args) });
          }
          return answers;
        };
        const load = loadCachedState;
        globalThis.__isOn = true;
        loadCachedState = async () => { const state = await load(); return { ...state, settings: { ...state.settings, popsOutVideos: __isOn } }; };
        """)
    }

    private func ask(_ call: String) -> String {
        harness.js("globalThis.__answer = null; \(call).then((r) => { __answer = JSON.stringify(r); });")
        return harness.js("__answer").toString()
    }

    @Test("The film that plays moves, not the larger advert, also in a frame and in a part with a tree of its own")
    func choosesTheFilm() {
        harness.js("""
        globalThis.film = makeVideo(300, { paused: false });
        __frames = { 0: page(makeVideo(900), makeVideo(5000, { can: false })), 7: page({ localName: "player", shadowRoot: page(film) }) };
        """)
        #expect(ask("pictureOf(1)") == #"{"frameId":7,"isOut":false}"#)
        #expect(ask("movePicture(1)") == #"{"ok":true,"hasMoved":true,"isOut":true}"#)
        #expect(harness.js("film.webkitPresentationMode").toString() == "picture-in-picture")
        #expect(ask("pictureOf(1)") == #"{"frameId":7,"isOut":true}"#)
        #expect(ask("movePicture(1)") == #"{"ok":true,"hasMoved":true,"isOut":false}"#)
    }

    @Test("The popup hears when Safari refuses, and shows no button without a video or while the add-on is off")
    func refusals() {
        harness.js("__frames = { 0: page(makeVideo(300, { refuses: true })) };")
        #expect(ask("movePicture(1)") == #"{"ok":true,"hasMoved":false,"isOut":false}"#)
        harness.js("__isOn = false;")
        #expect(ask("pictureOf(1)") == "null")
        #expect(ask("movePicture(1)") == #"{"ok":true,"hasMoved":false}"#)
        harness.js("__isOn = true; __frames = { 0: page() };")
        #expect(ask("pictureOf(1)") == "null")
    }
}
#endif
