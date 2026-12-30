// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import AspisModel
import Foundation
import Testing

private func switches(off: Set<SafariSwitch> = [], unknown: Set<SafariSwitch> = [], withExtra: Bool = true) -> SafariSwitches {
    SafariSwitches(Dictionary(uniqueKeysWithValues: SafariSwitch.allCases.filter { withExtra || $0 != .extra }.map {
        ($0, unknown.contains($0) ? .unknown("no answer") : off.contains($0) ? .disabled : .enabled)
    }))
}

@Suite("What Safari's answers mean")
struct SafariSwitchesTests {
    @Test("Aspis is on only if Safari said so for every switch it was asked about", arguments: [
        (switches(), SafariProtection.on),
        (switches(withExtra: false), .on),
        (switches(off: [.extra]), .partlyOn),
        (switches(off: [.ads]), .partlyOn),
        (switches(off: Set(SafariSwitch.allCases)), .off),
        (switches(off: Set(SafariSwitch.allCases).subtracting([.extra])), .off),
        (switches(unknown: [.extra]), .unknown),
        (switches(unknown: [.custom]), .unknown),
        (SafariSwitches([:]), .unknown)
    ])
    func protection(switches: SafariSwitches, expected: SafariProtection) {
        #expect(switches.protection == expected)
    }

    @Test("A switch that was on and is off now is named, one that was never on is not")
    func goneOff() {
        var configuration = AspisConfiguration()
        let changed = configuration.remember(switches(off: [.custom]))
        #expect(changed)
        #expect(configuration.switchesGoneOff(in: switches(off: [.custom])).isEmpty)

        // An update of Aspis turned two off. Looking again does not make Aspis forget it.
        let updated = switches(off: [.ads, .extra, .custom])
        configuration.remember(updated)
        let changedAgain = configuration.remember(updated)
        #expect(!changedAgain)
        #expect(configuration.switchesGoneOff(in: updated) == [.ads, .extra])
        #expect(configuration.switchesGoneOff(in: switches(off: [.extra, .custom])) == [.extra])
        #expect(configuration.switchesGoneOff(in: switches()).isEmpty)
        #expect(configuration.switchesGoneOff(in: nil).isEmpty)
    }

    @Test("No answer from Safari is not a switch that is off")
    func unknownIsNotOff() {
        var configuration = AspisConfiguration()
        configuration.remember(switches())
        let changed = configuration.remember(switches(unknown: Set(SafariSwitch.allCases)))
        #expect(!changed)
        #expect(configuration.switchesGoneOff(in: switches(unknown: Set(SafariSwitch.allCases))).isEmpty)
    }

    @Test("Once Aspis: Extra is off, it no longer counts as allowed on every website")
    func extraOffForgetsWebsites() {
        var configuration = AspisConfiguration()
        configuration.extraRunsOnEveryWebsite = true
        configuration.remember(switches(unknown: [.extra]))
        configuration.remember(switches(withExtra: false))
        #expect(configuration.extraRunsOnEveryWebsite)
        let changed = configuration.remember(switches(off: [.extra]))
        #expect(changed)
        #expect(!configuration.extraRunsOnEveryWebsite)
    }

    @Test("What was on is kept beside the compiled rules, not with the user's settings")
    func isStoredAsDerivedState() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aspis-switches-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = AspisStore(container: AppGroupContainer(baseURL: dir))
        try await store.mutateConfiguration { _ = $0.remember(switches(off: [.custom])) }
        #expect(await store.loadConfiguration().safariSwitchesSeenOn == Set(SafariSwitch.allCases).subtracting([.custom]))
        #expect(try !String(contentsOf: store.container.configurationFileURL, encoding: .utf8).contains("safariSwitches"))
        // A device restored from a backup starts without it: there the switches really have to be set up again.
        try FileManager.default.removeItem(at: store.container.derivedStateFileURL)
        #expect(await store.loadConfiguration().safariSwitchesSeenOn.isEmpty)
    }
}

@Suite("Safari's switches as the app shows them")
@MainActor
struct SafariSwitchMonitorTests {
    /// Answers only when the test says so.
    private actor SlowSafari {
        private var waiting: [CheckedContinuation<[ContentBlockerSlot: SlotExtensionState], Never>] = []
        private(set) var questions = 0

        func ask() async -> [ContentBlockerSlot: SlotExtensionState] {
            questions += 1
            return await withCheckedContinuation { waiting.append($0) }
        }

        /// Answers the question with this number, counted from 0.
        func answer(_ question: Int, _ state: SlotExtensionState) async {
            while waiting.count <= question { try? await Task.sleep(for: .milliseconds(5)) }
            waiting[question].resume(returning: Dictionary(uniqueKeysWithValues: ContentBlockerSlot.allCases.map { ($0, state) }))
        }
    }

    private struct Coordinator: SafariBlockerCoordinating {
        let safari: SlowSafari
        var canAskAboutWebExtension: Bool { false }
        func state(for slot: ContentBlockerSlot) async -> SlotExtensionState { .enabled }
        func allStates() async -> [ContentBlockerSlot: SlotExtensionState] { await safari.ask() }
        func webExtensionState() async -> SlotExtensionState { .enabled }
        func reload(slots: [ContentBlockerSlot]) async -> [ContentBlockerSlot: String] { [:] }
        @MainActor func openExtensionSettings(for slots: [ContentBlockerSlot]) async -> Bool { true }
        @MainActor func openWebExtensionSettings() async -> Bool { true }
    }

    private func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<1000 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    @Test("Says that it is checking until Safari has answered")
    func startsWithChecking() async {
        let safari = SlowSafari()
        let monitor = SafariSwitchMonitor(coordinator: Coordinator(safari: safari))
        #expect(monitor.protection == .checking)
        let check = Task { await monitor.check() }
        await safari.answer(0, .enabled)
        _ = await check.value
        #expect(monitor.protection == .on)
        #expect(monitor.switches?.saysWhetherExtraIsOn == false)
    }

    private func timing(validity: Duration = .zero, patience: Duration = .milliseconds(30), limit: Duration) -> SafariSwitchMonitor.Timing {
        var timing = SafariSwitchMonitor.Timing()
        (timing.validity, timing.patience, timing.limit, timing.pause) = (validity, patience, limit, .milliseconds(5))
        return timing
    }

    /// Asked once, and Safari said that everything is on.
    private func monitorThatSaidOn(_ safari: SlowSafari, limit: Duration, memory: UserDefaults? = nil) async -> SafariSwitchMonitor {
        let monitor = SafariSwitchMonitor(coordinator: Coordinator(safari: safari), memory: memory, timing: timing(limit: limit))
        let check = Task { await monitor.check() }
        await safari.answer(0, .enabled)
        #expect(await check.value?.protection == .on)
        #expect(monitor.protection == .on && !monitor.isAsking)
        return monitor
    }

    @Test("The last answer stays while Aspis asks again, with a sign that it does")
    func keepsLastAnswer() async {
        let safari = SlowSafari()
        let monitor = await monitorThatSaidOn(safari, limit: .seconds(600))
        let second = Task { await monitor.check() }
        #expect(await waitUntil { monitor.isAsking })
        #expect(monitor.protection == .on)
        await safari.answer(1, .disabled)
        _ = await second.value
        #expect(monitor.protection == .off && !monitor.isAsking)
    }

    @Test("An error from Safari changes nothing on the screen, and Aspis asks again")
    func errorIsNoAnswer() async {
        let safari = SlowSafari()
        let monitor = await monitorThatSaidOn(safari, limit: .seconds(600))
        let second = Task { await monitor.check() }
        await safari.answer(1, .unknown("Interrupted"))
        #expect(await waitForQuestions(3, safari))
        #expect(monitor.protection == .on)
        await safari.answer(2, .enabled)
        #expect(await second.value?.protection == .on)
    }

    @Test("Aspis does not say for long that everything is on when Safari is silent, and recovers")
    func silence() async {
        let safari = SlowSafari()
        let monitor = await monitorThatSaidOn(safari, limit: .milliseconds(50))
        let second = Task { await monitor.check() }
        #expect(await waitUntil { monitor.isSilent })
        #expect(monitor.protection == .unknown && monitor.switches == nil && !monitor.isAsking)
        await safari.answer(1, .unknown("Too late"))
        #expect(await second.value == nil)
        #expect(monitor.protection == .unknown)

        let third = Task { await monitor.check() }
        await safari.answer(2, .enabled)
        _ = await third.value
        #expect(monitor.protection == .on && !monitor.isSilent)
    }

    @Test("Coming back starts with the last answer, not with the silence from before")
    func startsOver() async {
        let safari = SlowSafari()
        let monitor = await monitorThatSaidOn(safari, limit: .milliseconds(50))
        let second = Task { await monitor.check() }
        #expect(await waitUntil { monitor.isSilent })
        monitor.startOver()
        #expect(monitor.protection == .on)
        // The answer to a question from before does not count.
        await safari.answer(1, .disabled)
        #expect(await second.value == nil)
        #expect(monitor.protection == .on)
    }

    @Test("A check nobody waits for any more does not end in silence")
    func cancelled() async throws {
        let safari = SlowSafari()
        let monitor = await monitorThatSaidOn(safari, limit: .seconds(15))
        let second = Task { await monitor.check() }
        #expect(await waitUntil { monitor.isAsking })
        second.cancel()
        await safari.answer(1, .unknown("Interrupted"))
        #expect(await second.value == nil)
        try await Task.sleep(for: .seconds(16))
        #expect(monitor.protection == .on && !monitor.isAsking)
    }

    @Test("The next launch starts with the last answer")
    func remembersAnswer() async throws {
        let name = "SafariSwitchMonitorTests-\(UUID().uuidString)"
        let memory = try #require(UserDefaults(suiteName: name))
        defer { memory.removePersistentDomain(forName: name) }
        let first = await monitorThatSaidOn(SlowSafari(), limit: .seconds(600), memory: memory)
        let next = SafariSwitchMonitor(coordinator: Coordinator(safari: SlowSafari()), memory: memory)
        #expect(next.switches == first.switches)
        #expect(next.protection == .on)
    }

    @Test("Of two checks at once, the one that started last counts")
    func lastCheckCounts() async {
        let safari = SlowSafari()
        let monitor = SafariSwitchMonitor(coordinator: Coordinator(safari: safari))
        let before = Task { await monitor.check() }
        #expect(await waitForQuestions(1, safari))
        let after = Task { await monitor.check() }
        await safari.answer(1, .disabled)
        _ = await after.value
        await safari.answer(0, .enabled)
        _ = await before.value
        #expect(monitor.protection == .off)
    }

    private func waitForQuestions(_ count: Int, _ safari: SlowSafari) async -> Bool {
        for _ in 0..<1000 {
            if await safari.questions >= count { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    @Test("A question Safari never answers ends as unknown, and a late answer does no harm")
    func silenceIsUnknown() async {
        let state = await firstAnswer(within: .milliseconds(20), otherwise: SlotExtensionState.unknown("silent")) { answer in
            Task {
                try? await Task.sleep(for: .milliseconds(200))
                answer(.enabled)
            }
        }
        #expect(state != .enabled && state != .disabled)
        try? await Task.sleep(for: .milliseconds(400))

        let quick = await firstAnswer(within: .seconds(30), otherwise: SlotExtensionState.disabled) { $0(.enabled) }
        #expect(quick == .enabled)
    }
}
