// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
@testable import AspisCore
@testable import AspisEngine
import JavaScriptCore
import Testing

@Suite("Scriptlets: properties")
struct PropertyScriptletTests: ScriptletSuite {
    static let group: ScriptletGroup? = .properties

    @Test("Rules that wait for the same missing object all work once the page makes it, in any order")
    func trapsOnTheSameMissingParent() throws {
        let rules = [
            ("set-constant", ["app.ads", "false"]), ("abort-on-property-read", ["app.detect"]), ("abort-on-property-write", ["app.block"])
        ]
        for order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] {
            let ctx = try context()
            for index in order { #expect(run(ctx, rules[index].0, rules[index].1)) }
            ctx.evaluateScript("""
                const attempt = (f) => { try { return String(f()); } catch (e) { return e.constructor.name; } };
                app = { ads: true, detect: 1, block: 2, other: 3 };
                const result = [() => app.ads, () => app.detect, () => { app.block = 4; }, () => app.block, () => app.other].map(attempt).join();
            """)
            #expect(ctx.evaluateScript("result")?.toString() == "false,ReferenceError,ReferenceError,2,3", "order \(order)")
        }
    }

    @Test("Two rules for the same property of a missing object never make the page fail when it makes that object")
    func trapsOnTheSameProperty() throws {
        let ctx = try context()
        #expect(run(ctx, "abort-on-property-read", ["app.detect"]))
        #expect(run(ctx, "abort-on-property-read", ["app.detect"]))
        #expect(run(ctx, "set-constant", ["app.detect.found", "false"]))
        ctx.evaluateScript("app = { detect: 1, other: 3 }; app = app || {}; let aborted = false; try { app.detect; } catch { aborted = true; }")
        #expect(ctx.evaluateScript("aborted && app.other === 3")?.toBool() == true)
    }

    @Test("A pattern with the flag g or y starts anew for each script", arguments: ["g", "y"])
    func patternsKeepNoPosition(flag: String) throws {
        let ctx = try context()
        ctx.evaluateScript("""
            globalThis.HTMLScriptElement = class { constructor(text) { this.textContent = text; this.src = "ads.js"; } };
            document.currentScript = null; globalThis.target = 1;
        """)
        #expect(run(ctx, "abort-current-script", ["target", "/ad/\(flag)", "/ads/\(flag)"]))
        ctx.evaluateScript("""
            const aborts = ["ad();", "ad();", "ad();", "fine();"].map((text) => {
                document.currentScript = new HTMLScriptElement(text);
                try { target; return 0; } catch { return 1; }
            }).join("");
        """)
        #expect(ctx.evaluateScript("aborts")?.toString() == "1110")
    }

    @Test("set-constant accepts {} and [] and refuses free strings")
    func setConstantValues() throws {
        let ctx = try context()
        #expect(run(ctx, "set-constant", ["adCfg", "{}"]))
        #expect(run(ctx, "set-constant", ["adList", "[]"]))
        #expect(run(ctx, "set-constant", ["adFn", "true", "as", "function"]))
        #expect(run(ctx, "set-constant", ["adEmpty", ""]))
        #expect(run(ctx, "set-constant", ["adCb", "1", "as", "callback"]))
        #expect(!run(ctx, "set-constant", ["free", "anything goes"]))
        #expect(!run(ctx, "set-constant", ["big", "99999"]))
        #expect(ctx.evaluateScript("typeof adCfg === 'object' && !Array.isArray(adCfg) && Array.isArray(adList) && adFn() === true")?.toBool() == true)
        #expect(ctx.evaluateScript("adEmpty === '' && adCb()() === 1")?.toBool() == true)
        #expect(ctx.evaluateScript("typeof free")?.toString() == "undefined")
    }

    @Test("In a page", .timeLimit(.minutes(5)), arguments: [
        PageCase(
            "aost aborts only for the calls the pattern names", ["abort-on-stack-trace", "Math.random", "findBlocker"],
            script: #"function findBlocker() { return typeof Math.random(); } function play() { return typeof Math.random(); } return [await attempt(() => findBlocker()), await attempt(() => play())].join();"#, expected: #"ReferenceError,number"#
        ),
        PageCase(
            "aost knows a script in the page itself", ["abort-on-stack-trace", "document.title", "inlineScript"],
            html: #"<script>try { window.title1 = document.title; } catch (error) { window.title1 = error.name; }</script>"#,
            script: #"return [window.title1, await attempt(() => document.title)].join();"#, expected: #"ReferenceError,"#
        ),
        PageCase(
            "aost with ! aborts for all other calls", ["abort-on-stack-trace", "Math.max", "!play"],
            script: #"function play() { return Math.max(1, 2) + 0; } return [await attempt(() => play()), await attempt(() => Math.max(1, 2))].join();"#, expected: #"2,ReferenceError"#
        ),
        PageCase(
            "a trap keeps the browser's own getter and setter", ["abort-on-stack-trace", "document.cookie", "neverThere"], ["abort-on-property-write", "document.body.neverThere"],
            script: #"document.cookie = "a=1"; document.cookie = "b=2"; return `${document.cookie} ${document.body.tagName}`;"#, expected: #"a=1; b=2 BODY"#
        ),
        PageCase(
            "set-constant waits as runAt says", ["set-constant", "early", "1", "runAt", "interactive"], ["set-constant", "late", "null", "3"],
            html: #"<script>var seen = String(window.early); window.early = 5; window.late = 5;</script>"#,
            script: #"return `${seen} ${early} ${late}`;"#, expected: #"undefined 1 null"#
        ),
        PageCase(
            "trusted-set-constant sets text, JSON and constants", ["trusted-set-constant", "a", "visible"], ["trusted-set-constant", "b", #"json:[{"x":0}]"#], ["trusted-set-constant", "c", #"{"value": {"y": 1}}"#], ["trusted-set-constant", "d", "noopFunc"], ["trusted-set-constant", "navigator.platform", "iPhone"],
            script: #"return [a, JSON.stringify([b, c]), typeof d, navigator.platform].join();"#, expected: #"visible,[[{"x":0}],{"y":1}],function,iPhone"#
        )
    ])
    func inPage(_ test: PageCase) async throws {
        #expect(try await result(of: test) == test.expected)
    }
}
#endif
