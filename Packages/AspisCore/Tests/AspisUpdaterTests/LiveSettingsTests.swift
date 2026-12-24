// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import Foundation
import Testing

/// What the app shows while settings are being changed.
@Suite("Settings on the screen")
@MainActor
struct LiveSettingsTests {
    private let store = makeTempStore()

    private func makeSettings() -> LiveSettings { LiveSettings(store: store, stored: nil) { _ in "repaired" } }

    @Test("A switch turned several times in a row never jumps back, and the last turn is what is stored")
    func quickSwitch() async throws {
        let settings = makeSettings()
        var seen: [Bool] = []
        for isOn in [false, true, false, true, false] {
            settings.set { $0.isBlockingOn = isOn }
            #expect(settings.configuration.isBlockingOn == isOn) // At once, not when it is stored.
        }
        for _ in 0..<200 {
            seen.append(settings.configuration.isBlockingOn)
            await Task.yield()
        }
        #expect(!seen.contains(true))
        await settings.save { $0.allowlistedDomains = ["last.example"] } // Stored after all the others.
        #expect(await !store.loadConfiguration().isBlockingOn)
        #expect(!settings.configuration.isBlockingOn)
    }

    @Test("Reading what another part of Aspis stored keeps a change that is not stored yet")
    func readingMeanwhile() async throws {
        let settings = makeSettings()
        _ = try await store.mutateConfiguration { $0.customRulesText = "||from-safari.example^" }
        settings.set { $0.interfaceSettings.theme = .bronze }
        await settings.reload()
        #expect(settings.configuration.interfaceSettings.theme == .bronze)
        #expect(settings.configuration.customRulesText == "||from-safari.example^")
    }

    @Test("A change that cannot be stored is taken back, and a message says so")
    func failure() async throws {
        let settings = makeSettings()
        await settings.save { $0.interfaceSettings.theme = .indigo }
        let path = store.container.configurationFileURL.path
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: path) }
        let isSaved = await settings.save { $0.interfaceSettings.theme = .crimson }
        #expect(!isSaved)
        #expect(settings.configuration.interfaceSettings.theme == .indigo)
        #expect(settings.messages[.error] != nil)
    }

    @Test("A repair is said until it is dismissed, also after the next start")
    func repair() async throws {
        try store.container.ensureDirectoriesExist()
        try Data("{".utf8).write(to: store.container.configurationFileURL)
        let settings = makeSettings()
        try await settings.load()
        #expect(settings.messages[.repair] == "repaired")
        let next = LiveSettings(store: store, stored: store.configurationForFirstScreen()) { _ in "repaired" }
        #expect(next.messages[.repair] == "repaired")
        next.dismiss(.repair)
        await next.save { _ in }
        #expect(await store.loadConfiguration().pendingRecovery == nil)
    }

    @Test("Rules saved while someone types are added below what they typed")
    func rulesDraft() throws {
        #expect(RulesDraft("||a^", saved: "||a^") == nil)
        let draft = try #require(RulesDraft("||a^\n||typed^", saved: "||a^"))
        #expect(draft.text(saved: "||a^") == "||a^\n||typed^")
        #expect(draft.text(saved: "||a^\n||picked^") == "||a^\n||typed^\n||picked^")
        #expect(draft.text(saved: "") == "||a^\n||typed^")
        #expect(try #require(RulesDraft("a.example##+js(set, “x”, ‘y’)", saved: "")).rules(saved: "") == "a.example##+js(set, \"x\", 'y')")
        // Everything was deleted, which counts as typed too.
        #expect(try #require(RulesDraft("", saved: "||a^")).text(saved: "||a^\n||picked^") == "||picked^")
    }
}
