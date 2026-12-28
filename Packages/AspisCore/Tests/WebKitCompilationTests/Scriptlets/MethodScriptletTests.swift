// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
@testable import AspisCore
import JavaScriptCore
import Testing

@Suite("Scriptlets: functions of the browser")
struct MethodScriptletTests: ScriptletSuite {
    static let group: ScriptletGroup? = .methods

    @Test("nowoif matches the URL, target and features together")
    func noWindowOpenMatchesAllArguments() throws {
        let ctx = try context()
        #expect(run(ctx, "no-window-open-if", ["_blank"]))
        ctx.evaluateScript("""
            var blocked = open("https://ads.example/", "_blank");
            var allowed = open("https://site.example/", "_self");
        """)
        #expect(ctx.evaluateScript("blocked === null && allowed !== null")?.toBool() == true)
        #expect(ctx.evaluateScript("JSON.stringify(__opened)")?.toString() == #"["https://site.example/ _self"]"#)
    }
}
#endif
