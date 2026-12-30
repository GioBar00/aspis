// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
@testable import AspisCore
@testable import AspisEngine
import Testing

@Suite("Scriptlets: functions of the browser")
struct MethodScriptletTests: ScriptletSuite {
    static let group: ScriptletGroup? = .methods

    @Test("In a page", .timeLimit(.minutes(5)), arguments: [
        PageCase(
            "prevent-canvas refuses one kind", ["prevent-canvas", "2d"],
            script: #"const canvas = () => document.createElement("canvas"); return [canvas().getContext("2d"), canvas().getContext("bitmaprenderer") !== null].join();"#, expected: #",true"#
        ),
        PageCase(
            "alert-buster", ["alert-buster"],
            script: #"return String(alert("x"));"#, expected: #"undefined"#
        ),
        PageCase(
            "prevent-clipboard-write lets other text through", ["prevent-clipboard-write", "/^mshta /", "excludeMatches", "harmless", "domAlert", "x"],
            html: #"<textarea>mshta https://bad.example</textarea>"#,
            script: #"const field = document.querySelector("textarea"); field.select(); return [document.execCommand("copy"), await attempt(() => navigator.clipboard.writeText("mshta x")), window.copied, await attempt(() => navigator.clipboard.writeText("mshta harmless")), copied].join();"#, expected: #"true,undefined,,undefined,mshta harmless"#
        ),
        PageCase(
            "spoof-css changes what the page reads, for these elements only", ["spoof-css", ".ad", "display", "block", "clip-path", "none", "_rectw", "7", "height", "9px"],
            html: #"<p class='ad' style='display: none'></p><p style='display: none'></p>"#,
            script: #"const [ad, other] = document.querySelectorAll("p"); const s = getComputedStyle(ad), r = ad.getBoundingClientRect(); return [s.display, s.getPropertyValue("clip-path"), s.clipPath, s.getPropertyValue("position"), r.width, r.height, getComputedStyle(other).display].join();"#, expected: #"block,none,none,static,7,9,none"#
        ),
        PageCase(
            "trusted-prevent-dom-bypass gives a new frame the page's functions", ["trusted-prevent-dom-bypass", "Node.prototype.appendChild", "JSON.parse HTMLFormElement.prototype.submit"],
            script: #"const frame = document.createElement("iframe"); document.body.appendChild(frame); return [frame.contentWindow.JSON.parse === JSON.parse, frame.contentWindow.HTMLFormElement.prototype.submit === HTMLFormElement.prototype.submit].join();"#, expected: #"true,true"#
        )
    ])
    func inPage(_ test: PageCase) async throws {
        #expect(try await result(of: test) == test.expected)
    }
}
#endif
