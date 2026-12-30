// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
@testable import AspisCore
@testable import AspisEngine
import Testing

@Suite("Scriptlets: calls of any function")
struct CallScriptletTests: ScriptletSuite {
    static let group: ScriptletGroup? = .calls

    @Test("In a page", .timeLimit(.minutes(5)), arguments: [
        PageCase(
            "trusted-replace-argument changes an argument if the condition fits", ["trusted-replace-argument", "document.getElementById", "0", #"json:"main""#, "condition", "/^ad-/"], ["trusted-replace-argument", "String.prototype.split", "this", "repl:/ads=1/ads=0/"],
            html: #"<p id='main'></p><p id='other'></p>"#,
            script: #"return [document.getElementById("ad-1").id, document.getElementById("other").id, "a&ads=1".split("&")].join();"#, expected: #"main,other,a,ads=0"#
        ),
        PageCase(
            "trusted-replace-argument also for new, and from the end", ["trusted-replace-argument", "Date", "0", "json:0"], ["trusted-replace-argument", "Math.min", "-1", "1"],
            script: #"return [new Date(5).getTime(), Math.min(9, 9, 9)].join();"#, expected: #"0,1"#
        ),
        PageCase(
            "trusted-replace-outbound-text changes what a function returns", ["trusted-replace-outbound-text", "atob", "/ads:(true)/", "ads:false", "condition", "ads"], ["trusted-replace-outbound-text", "String.prototype.trim", "x", #"json:"y""#],
            script: #"return [atob(btoa("ads:true")), atob(btoa("true")), " x ".trim()].join();"#, expected: #"ads:false,true,y"#
        ),
        PageCase(
            "trusted-suppress-native-method: text, patterns, objects and new", ["trusted-suppress-native-method", "Storage.prototype.setItem", #" |"count""#, "prevent"], ["trusted-suppress-native-method", "Node.prototype.contains", #"{"className":"adsbygoogle"}"#], ["trusted-suppress-native-method", "MouseEvent", "/^(click|tap)$/", "abort"], ["trusted-suppress-native-method", "DOMTokenList.prototype.add", "bad", "prevent", "neverThere"],
            script: #"const ad = document.createElement("ins"); ad.className = "adsbygoogle"; localStorage.setItem("a", "count"); localStorage.setItem("b", "1"); document.body.classList.add("bad"); return [localStorage.a, localStorage.b, await attempt(() => document.contains(ad)), await attempt(() => document.contains(document.body)), await attempt(() => new MouseEvent("click")), await attempt(() => new MouseEvent("move").type), document.body.className].join();"#, expected: #",1,ReferenceError,true,ReferenceError,move,bad"#
        ),
        PageCase(
            "trusted-override-element-method only for the elements it means", ["trusted-override-element-method", "HTMLElement.prototype.click", #"a[target="_blank"]"#], ["trusted-override-element-method", "Element.prototype.getAttribute", "p", "throw"], ["trusted-override-element-method", "Element.prototype.hasAttribute", "", "trueFunc"],
            script: #"let clicks = 0; const [a, b, p] = ["a", "b", "p"].map((n) => document.createElement(n)); a.target = "_blank"; for (const e of [a, b]) { e.onclick = () => { clicks++; }; e.click(); } return [clicks, await attempt(() => p.getAttribute("x")), b.getAttribute("x"), typeof b.hasAttribute("x")].join();"#, expected: #"1,ReferenceError,,function"#
        )
    ])
    func inPage(_ test: PageCase) async throws {
        #expect(try await result(of: test) == test.expected)
    }

    @Test("Even a trusted list cannot hand a function text to run", arguments: [
        (["eval", "0", "repl:/true/false/"], false), (["eval", "0", "json:\"alert()\""], false), (["setTimeout", "0", "alert()"], false),
        (["document.write", "0", "<p>"], false), (["Element.prototype.setAttribute", "1", "alert()"], false),
        (["Element.prototype.setAttribute", "1", "", "condition", "error-report"], true), (["Promise", "0", "noopFunc"], true),
        (["RegExp.prototype.test", "0", #"repl:/\.mp4$/.mp3/"#], true), (["RegExp.prototype.test", "0", "repl:/x"], false),
        (["document.querySelector", "0", "json:{"], false), (["document.querySelector", "x", "body"], false)
    ])
    func noCode(arguments: [String], isAccepted: Bool) {
        #expect(AuditedScriptlet.resolve("trusted-replace-argument")?.acceptsArguments(arguments) == isAccepted)
    }
}
#endif
