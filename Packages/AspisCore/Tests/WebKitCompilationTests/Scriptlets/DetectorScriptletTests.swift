// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
@testable import AspisCore
@testable import AspisEngine
import Testing

@Suite("Scriptlets: ad blocker detectors")
struct DetectorScriptletTests: ScriptletSuite {
    static let group: ScriptletGroup? = .detectors

    @Test("In a page", .timeLimit(.minutes(5)), arguments: [
        PageCase(
            "popads-dummy is there, popads.net stops its script", ["popads-dummy"],
            script: #"return [typeof PopAds, typeof popns].join();"#, expected: #"object,object"#
        ),
        PageCase(
            "popads.net stops the script of PopAds", ["popads.net"],
            script: #"return [await attempt(() => { window.PopAds = {}; }), await attempt(() => { window.popns = {}; })].join();"#, expected: #"ReferenceError,ReferenceError"#
        )
    ])
    func inPage(_ test: PageCase) async throws {
        #expect(try await result(of: test) == test.expected)
    }
}
#endif
