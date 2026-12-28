// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
@testable import AspisCore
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
}
#endif
