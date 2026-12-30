// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
@testable import AspisCore
@testable import AspisEngine
import JavaScriptCore
import Testing

@Suite("Scriptlets: timers")
struct TimerScriptletTests: ScriptletSuite {
    static let group: ScriptletGroup? = .timers

    @Test("nano boosters: omitted delay means 1000 ms, `*` any delay, boost clamped to 0.001–50")
    func nanoBoosterDefaults() throws {
        let ctx = try context()
        #expect(run(ctx, "nano-setTimeout-booster", ["countdown"]))
        ctx.evaluateScript("""
            setTimeout(function countdown() {}, 1000);
            setTimeout(function countdown() {}, 5000);
            setTimeout(function other() {}, 1000);
        """)
        #expect(ctx.evaluateScript("JSON.stringify(__timeouts)")?.toString() == "[50,5000,1000]")

        let any = try context()
        #expect(run(any, "nano-setInterval-booster", ["tick", "*", "100"]))
        any.evaluateScript("setInterval(function tick() {}, 30); setInterval(function tick() {}, 7);")
        #expect(any.evaluateScript("JSON.stringify(__timeouts)")?.toString() == "[1500,350]")

        let tiny = try context()
        #expect(run(tiny, "nano-setTimeout-booster", ["", "2000", "0"]))
        tiny.evaluateScript("setTimeout(function () {}, 2000);")
        #expect(tiny.evaluateScript("__timeouts[0]")?.toDouble() == 2)
    }

    @Test("In a page", .timeLimit(.minutes(5)), arguments: [
        PageCase(
            "norafif holds back one callback", ["no-requestAnimationFrame-if", "paywall"],
            script: #"let ran = []; const paywall = () => ran.push("paywall"); const id = requestAnimationFrame(() => paywall()); await new Promise((done) => requestAnimationFrame(() => { ran.push("other"); done(); })); return `${ran} ${id > 0}`;"#, expected: #"other true"#
        )
    ])
    func inPage(_ test: PageCase) async throws {
        #expect(try await result(of: test) == test.expected)
    }
}
#endif
