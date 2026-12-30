// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
@testable import AspisCore
@testable import AspisEngine
import Testing

@Suite("Scriptlets: policies")
struct PolicyScriptletTests: ScriptletSuite {
    static let group: ScriptletGroup? = .policies

    @Test("In a page", .timeLimit(.minutes(5)), arguments: [
        PageCase(
            "Without workers", ["forbid", "workers"],
            script: """
            const address = URL.createObjectURL(new Blob([""]));
            return [
              await attempt(() => new Worker(address)), await attempt(() => new SharedWorker(address)),
              await attempt(() => navigator.serviceWorker ? navigator.serviceWorker.register("/s.js") : Promise.reject(new DOMException("", "SecurityError"))),
              await attempt(() => Worker("a"))
            ].join();
            """,
            expected: "SecurityError,SecurityError,SecurityError,SecurityError"
        ),
        PageCase(
            "Without new windows, while links in the same one work", ["forbid", "windows"],
            html: "<a id=new target=_blank href='#new'><b>x</b></a><a id=same target=_self href='#same'>x</a><a id=plain href='#plain'>x</a>",
            script: """
            const follows = (selector) => {
              let isFollowed;
              document.addEventListener("click", (event) => { isFollowed = !event.defaultPrevented; event.preventDefault(); }, { once: true });
              document.querySelector(selector).click();
              return isFollowed;
            };
            return [open("https://ad.example/"), follows("#new b"), follows("#same"), follows("#plain")].map(String).join();
            """,
            expected: "null,false,true,true"
        )
    ])
    func inPage(_ test: PageCase) async throws {
        #expect(try await result(of: test) == test.expected)
    }
}
#endif
