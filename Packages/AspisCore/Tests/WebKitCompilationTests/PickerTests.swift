// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
import AspisWebKitTesting
import Foundation
import Testing
import WebKit

/// `picker.js` in a real page. Only the app behind it is a stand-in.
@Suite("Layer 2 — hiding parts of a page")
@MainActor
struct PickerTests {
    @Test("Hides an ad inside a frame, and the page can still scroll and notices neither the press nor the click")
    func frames() async throws {
        let result = try await picker(over: """
        <iframe id="ad" style="width:300px;height:200px;border:0" srcdoc="ad"></iframe><p id="text">t</p>
        <script>
        window.noticed = [];
        for (const type of ["pointerdown", "mousedown", "click"])
          document.addEventListener(type, () => noticed.push(type), true);
        </script>
        """, """
        const text = document.getElementById("text").getBoundingClientRect();
        const onTop = document.elementFromPoint(text.left + 1, text.top + 1).id;
        for (const type of ["pointerdown", "mousedown", "click"]) press(100, 100, type);
        const seenByPage = noticed.length;
        await click(primary);
        return [sent.map(({ rule }) => rule), onTop, seenByPage, displayOf("ad")];
        """)
        #expect(result == #"[["picker.example###ad"],"text",0,"none"]"#)
    }

    @Test("Hides one part after another, brings them back one by one, and leaves nothing behind")
    func several() async throws {
        let result = try await picker(over: """
        <p id="one">1</p><p class="ad" style="display:flex">2</p><p class="ad">3</p><p id="four">4</p>
        """, """
        const state = () => [closeButton.textContent, undo.hidden, primary.disabled,
          [...document.querySelectorAll("p")].map((p) => getComputedStyle(p).display).join(" ")];
        const steps = [state()];
        chooseMiddle(document.getElementById("one")); await click(primary); steps.push(state());
        // The rule is about both, so both go at once, as they will when the page loads again.
        chooseMiddle(document.querySelector(".ad")); await click(primary); steps.push(state());
        await click(undo); steps.push(state());
        await click(undo); steps.push(state());
        chooseMiddle(document.getElementById("four")); await click(primary);
        await click(closeButton);
        return [steps, sent.map(({ type, rule }) => `${type} ${rule}`), displayOf("four"), document.adoptedStyleSheets.length, panel.host.isConnected];
        """)
        #expect(result == ##"[[["picker_cancel",true,true,"block flex block block"],"##
            + ##"["done",false,true,"none flex block block"],["done",false,true,"none none none block"],"##
            + ##"["done",false,true,"none flex block block"],["picker_cancel",true,true,"block flex block block"]],"##
            + ##"["ADD_CUSTOM_RULE picker.example###one","ADD_CUSTOM_RULE picker.example##p.ad","##
            + ##""UNDO_HIDDEN_PART picker.example##p.ad","UNDO_HIDDEN_PART picker.example###one","ADD_CUSTOM_RULE picker.example###four"],"none",0,false]"##)
    }

    @Test("What the app did not save stays on the page, and what it did not undo stays hidden")
    func failures() async throws {
        let result = try await picker(over: "<p id='one'>1</p>", """
        const status = () => panel.querySelector(".status").textContent;
        const seen = [];
        for (const answer of [{ ok: false }, { ok: false, refused: true }, null, { ok: true, reloadFailed: true }]) {
          answers.push(answer);
          chooseMiddle(document.getElementById("one")); await click(primary);
          seen.push([status(), displayOf("one"), primary.disabled]);
        }
        answers.push({ ok: false }); await click(undo);
        seen.push([status(), displayOf("one"), undo.disabled]);
        return seen;
        """)
        #expect(result == #"[["failed","block",false],["refused","block",false],["failed","block",false],["old_rules","none",true],["failed","none",false]]"#)
    }

    @Test("Can be used with the keyboard alone")
    func keyboard() async throws {
        let result = try await picker(over: """
        <button id="before">b</button>
        <div id="box" style="height:500px"><p id="one">1</p><p id="hidden" style="display:none">h</p><p id="two">2</p></div>
        <script>document.getElementById("before").focus()</script>
        """, """
        const chosen = [panel.activeElement?.className];
        const type = (key) => panel.activeElement.dispatchEvent(new KeyboardEvent("keydown", { key, bubbles: true, composed: true, cancelable: true }));
        const choose = (key) => { type(key); chosen.push(panel.querySelector(".rule-box").textContent.split("##")[1]); };
        // Something to start with, then down into it, past what is not visible, back, and up again.
        for (const key of ["ArrowDown", "ArrowDown", "ArrowRight", "ArrowRight", "ArrowLeft", "ArrowUp"]) choose(key);
        // And again after a part is hidden, although its button had the focus.
        choose("ArrowDown"); primary.focus(); await click(primary); choose("ArrowDown");
        type("Escape");
        return [...chosen, document.activeElement.id];
        """)
        #expect(result == ##"["hud","#box","#one","#two","#two","#one","#box","#one","#box","before"]"##)
    }

    @Test("Finds a rule for every part, and it matches that part alone")
    func rulesMatchOnePart() async throws {
        let result = try await picker(over: """
        <style>* { margin: 0 } p, a, iframe { display: block; width: 300px; height: 40px; border: 0 }</style>
        <p>first</p><p>second</p><iframe srcdoc="ad"></iframe>
        <div class="card"><p>one</p><p>two</p></div><div class="card"><p>three</p><p>four</p></div>
        <div id="named"><section><a>link</a></section></div>
        """, """
        const parts = [...document.querySelectorAll("p, a, iframe")], wrong = [];
        for (const part of parts) {
          answers.push({ ok: false });
          chooseMiddle(part);
          press(700, 590); // An empty spot changes nothing.
          await click(primary);
          const selector = sent.at(-1)?.rule.split("##")[1];
          const found = selector ? [...document.querySelectorAll(selector)] : [];
          if (found.length !== 1 || found[0] !== part) wrong.push(`${part.outerHTML} ${selector}`);
        }
        const accent = getComputedStyle(panel.querySelector(".hud")).getPropertyValue("--accent");
        const isThemed = accent.includes("8A4F17") || accent.includes("138, 79, 23");
        return [sent.length === parts.length, wrong, isThemed, getComputedStyle(panel.host).colorScheme];
        """)
        #expect(result == #"[true,[],true,"light dark"]"#)
    }

    @Test("Says in words what was hidden, as it was when it was chosen, and never what someone typed")
    func words() async throws {
        let result = try await picker(over: """
        <style>* { margin: 0 } body > * { display: block; width: 300px; height: 40px; border: 0; overflow: hidden }</style>
        <p id="p">Read <b>this</b>
          now<span style="display:none">secret</span></p>
        <img id="img" alt=" A shoe " src="data:,"><a id="a" href="#">More</a><video id="video"></video>
        <div id="ad"><iframe title="Advertisement" srcdoc="ad"></iframe></div>
        <div id="box"><h2>News</h2><p>for you</p></div><div id="empty"><i></i></div>
        <div id="form">Sign in <input value="me@mail.test" aria-label="Mail"><textarea>typed</textarea><i contenteditable>also typed</i></div>
        <input id="password" type="password" value="hunter2" aria-label="hunter2"><div id="editor" contenteditable><i>my letter</i></div>
        """, """
        const words = [];
        for (const id of ["p", "img", "a", "video", "ad", "box", "empty", "form", "password", "editor"]) {
          const part = document.getElementById(id), box = part.getBoundingClientRect();
          press(box.right - 5, box.bottom - 5);
          while (panel.querySelector(".rule-box").textContent.split("##")[1] !== `#${id}`) panel.querySelector(".actions button").click();
          part.setAttribute("aria-label", "changed"); // Too late.
          if (id === "p") part.textContent = "changed";
          await click(primary);
          words.push([id, sent.at(-1).kind, sent.at(-1).text]);
        }
        await click(undo);
        return [words, Object.keys(sent.at(-1))];
        """)
        #expect(result == ##"[[["p","text","Read this now"],["img","image","A shoe"],["a","button","More"],["video","video",""],"##
            + ##"["ad","frame","Advertisement"],["box","area","News for you"],["empty","area",""],["form","area","Sign in"],"##
            + ##"["password","area",""],["editor","area",""]],["type","rule"]]"##)
    }

    /// Opens the picker over a page and runs `script`, which finds the panel's parts by name. The app answers with the next of `answers`,
    /// or that all went well.
    private func picker(over body: String, _ script: String) async throws -> String? {
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        try await webView.show("<body style='margin:0'>\(body)</body>", at: "http://picker.example/")
        return try await webView.callAsyncJavaScript("""
        const sent = [], answers = [];
        globalThis.browser = {
          i18n: { getMessage: (key) => key },
          storage: { local: { get: async () => ({ aspisSettings: { theme: "bronze" } }) } },
          runtime: { sendMessage: async (message) => { sent.push(message); return answers.length > 0 ? answers.shift() : { ok: true }; } }
        };
        let panel;
        const attach = Element.prototype.attachShadow;
        Element.prototype.attachShadow = function (options) { return panel = attach.call(this, options); };
        (0, eval)(picker);
        const primary = panel.querySelector("button.primary"), closeButton = panel.querySelector(".header button"), undo = panel.querySelector(".result button");
        const click = async (button) => { button.click(); await new Promise((resolve) => setTimeout(resolve, 0)); };
        const displayOf = (id) => getComputedStyle(document.getElementById(id)).display;
        const press = (x, y, type = "click") => document.elementFromPoint(x, y).dispatchEvent(
          new MouseEvent(type, { bubbles: true, composed: true, cancelable: true, clientX: x, clientY: y }));
        const chooseMiddle = (part) => { const box = part.getBoundingClientRect(); press(box.left + 5, box.top + 5); };
        return JSON.stringify(await (async () => { \(script) })());
        """, arguments: ["picker": try WorkerFiles.source("picker.js")], contentWorld: .page) as? String
    }
}
#endif
