// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
@testable import AspisCore
@testable import AspisEngine
import Testing

@Suite("Scriptlets: the page itself")
struct ContentScriptletTests: ScriptletSuite {
    static let group: ScriptletGroup? = .content

    @Test("In a page", .timeLimit(.minutes(5)), arguments: [
        PageCase(
            "remove-attr goes on after the page has loaded", ["remove-attr", "onclick", "a", "stay"], ["remove-class", "locked", "div"],
            script: #"const until = async (f) => { for (let i = 0; i < 500 && !f(); i++) await new Promise((done) => setTimeout(done, 20)); }; document.body.insertAdjacentHTML("beforeend", "<a onclick=1></a><div class='locked x'></div>"); await until(() => !document.querySelector("[onclick], .locked")); return document.querySelector("div").className;"#, expected: #"x"#
        ),
        PageCase(
            "remove-attr with asap runs before the next picture", ["remove-attr", "onerror", "script", "asap"],
            script: #"document.body.insertAdjacentHTML("beforeend", "<script onerror=1 id=s><\/script>"); await null; return String(s.hasAttribute("onerror"));"#, expected: #"false"#
        ),
        PageCase(
            "remove-attr with complete runs once, when all has loaded", ["remove-attr", "style", "p", "complete"],
            html: #"<p style='color: red'></p><script>document.addEventListener('DOMContentLoaded', () => { window.early = document.querySelector('p').hasAttribute('style'); });</script>"#,
            script: #"const until = async (f) => { for (let i = 0; i < 500 && !f(); i++) await new Promise((done) => setTimeout(done, 20)); }; await until(() => !document.querySelector("p").hasAttribute("style")); document.querySelector("p").style.color = "red"; await new Promise((done) => requestAnimationFrame(() => requestAnimationFrame(done))); return `${early} ${document.querySelector("p").hasAttribute("style")}`;"#, expected: #"true true"#
        ),
        PageCase(
            "set-attr writes values and copies attributes, but no script", ["set-attr", "img", "src", "[data-src]"], ["set-attr", "i", "done", "1"], ["trusted-set-attr", "b", "style", "top: 1px"],
            html: #"<img data-src='/a.png'><img data-src='javascript:alert(1)'><i></i><b></b>"#,
            script: #"const until = async (f) => { for (let i = 0; i < 500 && !f(); i++) await new Promise((done) => setTimeout(done, 20)); }; await until(() => document.querySelector("b[style]") && document.querySelector("i[done]") && document.querySelector("img[src]")); return [...document.querySelectorAll("img")].map((e) => e.getAttribute("src")).join();"#, expected: #"/a.png,"#
        ),
        PageCase(
            "prevent-innerHTML refuses what the pattern names", ["prevent-innerHTML", "div", "Werbeblocker"],
            script: #"const [d, p] = ["div", "p"].map((n) => document.createElement(n)); d.innerHTML = "a"; d.innerHTML = "Werbeblocker!"; p.innerHTML = "Werbeblocker!"; return `${d.innerHTML} ${p.innerHTML}`;"#, expected: #"a Werbeblocker!"#
        ),
        PageCase(
            "remove-html stops scripts before they run, and only those that fit", ["remove-html", "script", "/ad(blocker|shield)/", "check"], ["remove-html", "i[ad]"],
            html: """
            <script>window.ran = ["first"];</script><script>/* adblocker check */ ran.push("bad");</script>
            <script>/* adblocker */ ran.push("last");</script><i ad>x</i><i>y</i><script>/* \(String(repeating: "long ", count: 40_000)) */
            ran.push("long"); /* adshield check */</script>
            """,
            script: #"return `${ran} ${document.querySelectorAll("i").length} ${document.scripts.length}`;"#, expected: "first,last 1 2"
        ),
        PageCase(
            "prevent-dialog closes the dialogs the selector fits", ["prevent-dialog", ".wall"],
            html: #"<dialog class='wall'></dialog><dialog></dialog>"#,
            script: #"const until = async (f) => { for (let i = 0; i < 500 && !f(); i++) await new Promise((done) => setTimeout(done, 20)); }; const [wall, other] = document.querySelectorAll("dialog"); wall.showModal(); other.show(); await until(() => !wall.open); return `${wall.open} ${other.open}`;"#, expected: #"false true"#
        )
    ])
    func inPage(_ test: PageCase) async throws {
        #expect(try await result(of: test) == test.expected)
    }

    @Test("No list may write an attribute that holds a script, and only a trusted one writes free text", arguments: ["set-attr", "trusted-set-attr"])
    func attributesWithScripts(name: String) throws {
        let scriptlet = try #require(AuditedScriptlet.resolve(name))
        for attribute in ["onclick", "OnLoad", "srcdoc"] { #expect(!scriptlet.acceptsArguments(["a", attribute, "true"])) }
        #expect(scriptlet.acceptsArguments(["a", "title", "true"]))
        #expect(scriptlet.acceptsArguments(["a", "title", "free text"]) == scriptlet.isTrustedOnly)
        #expect(scriptlet.acceptsArguments(["a", "title", "99999"]) == scriptlet.isTrustedOnly)
    }
}
#endif
