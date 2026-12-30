// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
@testable import AspisCore
@testable import AspisEngine
import JavaScriptCore
import Testing

@Suite("Scriptlets: requests")
struct RequestScriptletTests: ScriptletSuite {
    static let group: ScriptletGroup? = .requests

    @Test("no-fetch-if matches request properties such as method:HEAD")
    func fetchPropertyNeedles() throws {
        let ctx = try context()
        ctx.evaluateScript("""
            globalThis.__fetched = [];
            globalThis.Response = class { constructor(body, init) { this.body = body; this.status = init.status; } };
            globalThis.fetch = function fetch(url, init) { __fetched.push((init && init.method || "GET") + " " + url); return Promise.resolve(new Response("real", { status: 200 })); };
        """)
        #expect(run(ctx, "no-fetch-if", ["method:HEAD"]))
        ctx.evaluateScript("""
            fetch("https://www.example.com/probe", { method: "head" });
            fetch("https://www.example.com/probe");
        """)
        #expect(ctx.evaluateScript("JSON.stringify(__fetched)")?.toString() == #"["GET https://www.example.com/probe"]"#)
    }

    @Test("In a page", .timeLimit(.minutes(5)), arguments: [
        PageCase(
            "Answers of a length, with options", ["no-fetch-if", "ads.js", "length:10", #"{"type":"cors"}"#], ["no-fetch-if", "gone.js", "length:20-30", #"{"ok":false,"statusText":"Not Found"}"#],
            script: #"const a = await fetch("https://ads.example/ads.js"), b = await fetch("/gone.js"); const n = (await b.text()).length; return [(await a.text()).length, a.type, a.ok, b.ok, b.statusText, n >= 20 && n <= 30].join();"#, expected: #"10,cors,true,false,Not Found,true"#
        ),
        PageCase(
            "The same request, opened again for another address, has its own answer", ["no-xhr-if", "ads.js", "true"],
            script: #"const x = new XMLHttpRequest(); const get = (url) => new Promise((done) => { x.onload = () => done(x.responseText); x.open("GET", url); x.send(); }); const first = await get("/ads.js"); return [first.length, await get("data:text/plain,real"), x.status].join();"#, expected: "30,real,200"
        ),
        PageCase(
            "Trusted answers are any text", ["trusted-prevent-fetch", "vast", #"<VAST version="3.0"></VAST>"#], ["trusted-prevent-xhr", "outbrain", #"{"a":1}"#],
            script: #"const xhr = (type) => new Promise((done) => { const x = new XMLHttpRequest(); x.open("GET", "https://outbrain.example/"); x.responseType = type; x.onload = () => done(JSON.stringify(x.response)); x.send(); }); return [await (await fetch("/vast")).text(), await xhr(""), await xhr("json")].join(" ");"#, expected: #"<VAST version="3.0"></VAST> "{\"a\":1}" {"a":1}"#
        )
    ])
    func inPage(_ test: PageCase) async throws {
        #expect(try await result(of: test) == test.expected)
    }
}
#endif
