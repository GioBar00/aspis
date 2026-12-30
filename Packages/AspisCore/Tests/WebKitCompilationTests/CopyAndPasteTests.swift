// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
import AspisWebKitTesting
import Foundation
import Testing
import WebKit

/// The events are made here and carry a clipboard of their own, so the tests never touch that of the Mac.
@Suite("Add-on: Allow Copy and Paste")
@MainActor
struct CopyAndPasteTests {
    private static let page = """
    <style>* { -webkit-user-select: none }</style>
    <p id=text>Some <span id=inside>text</span></p><nav><li id=menu>x</li></nav><div role=button><span id=button>x</span></div>
    <input id=field><input id=second><input id=secret type=password value=hidden><textarea id=area></textarea><div id=editor contenteditable>x</div>
    """

    private func page(_ script: String) async throws -> String? {
        let webView = WKWebView()
        try await webView.show("<body>\(Self.page)</body>", at: "http://copy.example/")
        return try await webView.callAsyncJavaScript("""
        (0, eval)(addon);
        const byId = (id) => document.getElementById(id);
        const send = (type, target, text) => {
          const clipboardData = new DataTransfer();
          if (text) clipboardData.setData("text/plain", text);
          const event = new ClipboardEvent(type, { clipboardData, bubbles: true, cancelable: true, composed: true });
          target.dispatchEvent(event);
          return event.clipboardData.getData("text/plain");
        };
        const paste = async (id, text) => { byId(id).focus(); send("paste", byId(id), text); await new Promise((done) => setTimeout(done, 200)); return byId(id).value; };
        const key = (target, key, more) => !target.dispatchEvent(new KeyboardEvent("keydown", { key, metaKey: true, bubbles: true, cancelable: true, ...more }));
        \(script)
        """, arguments: ["addon": try WorkerFiles.source("addon-copy.js")], contentWorld: .page) as? String
    }

    @Test("Text can be selected, but not what is pressed")
    func select() async throws {
        #expect(try await page("""
        document.onselectstart = () => false;
        const starts = (id) => byId(id).firstChild.dispatchEvent(new Event("selectstart", { bubbles: true, cancelable: true }));
        return ["text", "inside", "menu", "button"].map((id) => `${getComputedStyle(byId(id)).webkitUserSelect} ${starts(id)}`).join();
        """) == "text true,text true,none false,none false")
    }

    @Test("What is selected is copied although the website stops it, never a password, and a website may still copy its own")
    func copy() async throws {
        #expect(try await page("""
        document.oncopy = () => false;
        getSelection().selectAllChildren(byId("text"));
        const text = send("copy", byId("text"));
        byId("area").value = "abcdef"; byId("area").setSelectionRange(1, 3);
        const part = send("copy", byId("area"));
        byId("secret").focus(); byId("secret").select();
        const secret = send("copy", byId("secret"));
        document.oncopy = (event) => { event.clipboardData.setData("text/plain", "own"); return false; };
        getSelection().selectAllChildren(byId("text"));
        return [text, part, secret, send("copy", byId("text"))].join();
        """) == "Some text,bc,,own")
    }

    @Test("A field gets the text that the website refuses, and what it takes itself is not there twice")
    func paste() async throws {
        let found = try await page("""
        const allowed = await paste("field", "1");
        document.onpaste = () => false;
        const refused = [await paste("field", " 1 "), await paste("secret", "2"), await paste("area", "3")];
        byId("field").value = "";
        document.onpaste = (event) => { [byId("field").value, byId("second").value] = event.clipboardData.getData("text/plain"); return false; };
        return [allowed, ...refused, await paste("field", "45"), byId("second").value].join();
        """)
        #expect(found == ",1,2,,4,5")
    }

    @Test("The website does not get the keys for copying and pasting text, but all others")
    func keys() async throws {
        #expect(try await page("""
        document.onkeydown = () => false;
        const without = key(byId("editor"), "c");
        getSelection().selectAllChildren(byId("text"));
        return [without, key(byId("text"), "c"), key(byId("text"), "C", { shiftKey: true }), key(byId("text"), "s"), key(byId("field"), "v"), key(byId("editor"), "v")].join();
        """) == "true,false,true,true,false,true")
    }
}
#endif
