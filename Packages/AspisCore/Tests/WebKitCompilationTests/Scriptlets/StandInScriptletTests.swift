// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
@testable import AspisCore
@testable import AspisEngine
import Testing

@Suite("Scriptlets: stand-ins")
struct StandInScriptletTests: ScriptletSuite {
    static let group: ScriptletGroup? = .standIns

    @Test("In a page where a content blocker is at work", .timeLimit(.minutes(5)), arguments: [
        PageCase(
            "A blocked script seems to load, and only the one of the rule", ["stand-in", "script", "/ads\\.js/i"], blocked: "blocked",
            script: """
            const load = (src) => new Promise((done) => {
              const script = document.createElement("script");
              script.onload = () => done("load"); script.onerror = () => done("error");
              script.src = src; document.head.append(script);
            });
            return [await load("https://blocked.example/ads.js"), await load("https://blocked.example/other.js")].join();
            """,
            expected: "load,error"
        ),
        PageCase(
            "A blocked image is an empty one", ["stand-in", "image", "/pixel/"], html: "<img src='https://blocked.example/pixel.png'>", blocked: "blocked",
            script: """
            const load = (src) => new Promise((done) => {
              const image = new Image();
              image.onload = () => done(`load ${image.naturalWidth}`); image.onerror = () => done("error");
              image.src = src;
            });
            return [await load("https://blocked.example/pixel.gif"), await load("https://blocked.example/other.gif"), document.images[0].naturalWidth].join();
            """,
            expected: "load 1,error,1"
        ),
        PageCase(
            "A blocked request is answered with nothing, and one the page ended stays ended", ["stand-in", "request", "/ads/"], blocked: "blocked",
            script: """
            const xhr = (src, request = new XMLHttpRequest()) => new Promise((done) => {
              request.onload = () => done(`load ${request.status} [${request.responseText}]`); request.onerror = () => done("error");
              request.open("GET", src); request.send();
            });
            const get = async (src, init) => { const answer = await fetch(src, init); return `${answer.status} [${await answer.text()}] ${answer.url}`; };
            const ended = new AbortController(); ended.abort();
            const twice = new XMLHttpRequest();
            return [
              await xhr("https://blocked.example/ads"), await xhr("https://blocked.example/other"),
              await attempt(() => get("https://blocked.example/ads")), await attempt(() => get("https://blocked.example/other")),
              await attempt(() => get("https://blocked.example/ads", { signal: ended.signal })),
              await xhr("https://blocked.example/ads", twice), await xhr("https://blocked.example/other", twice), twice.status
            ].join();
            """,
            expected: "load 200 [],error,200 [] https://blocked.example/ads,TypeError,AbortError,load 200 [],error,0"
        ),
        PageCase(
            "A blocked request for a list of ads is answered with an empty list", ["stand-in", "request", "/ads/", "vast-3"], blocked: "blocked",
            script: """
            const list = new DOMParser().parseFromString(await (await fetch("https://blocked.example/ads")).text(), "text/xml").documentElement;
            return [list.localName, list.getAttribute("version"), list.children.length].join();
            """,
            expected: "VAST,3.0,0"
        ),
        PageCase(
            "A blocked video is a moment of silence", ["stand-in", "media", "/ad\\./"],
            html: "<video id='tag'><source src='https://blocked.example/ad.mp4'></video>", blocked: "blocked",
            script: """
            // WebKit loads no video in a page without a window, so its error is made here.
            const heard = [], fail = (media, element = media) => {
              media.onerror = () => heard.push("error");
              element.dispatchEvent(new Event("error"));
              return media.src.slice(0, 27);
            };
            const video = (name) => Object.assign(document.createElement("video"), { src: `https://blocked.example/${name}.mp4` });
            const tag = document.getElementById("tag");
            return [fail(video("ad")), fail(video("other")), fail(tag, tag.firstChild), heard].join();
            """,
            expected: "data:audio/wav;base64,UklGR,https://blocked.example/oth,data:audio/wav;base64,UklGR,error"
        ),
        PageCase(
            "A video that the rule itself blocks is never asked for", ["stand-in", "media", "/ad\\./", "always"],
            script: """
            const video = document.createElement("video");
            video.src = "https://open.example/ad.mp4";
            const ad = video.src.slice(0, 14);
            video.src = "https://open.example/film.mp4";
            return [ad, video.src].join();
            """,
            expected: "data:audio/wav,https://open.example/film.mp4"
        )
    ])
    func inPage(_ test: PageCase) async throws {
        #expect(try await result(of: test) == test.expected)
    }
}
#endif
