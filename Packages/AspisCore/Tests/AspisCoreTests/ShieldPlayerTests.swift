// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import Foundation
import Testing

/// The shield has to move whenever the rules are being worked on, not only after a tap on the button.
@Suite("What the shield plays")
@MainActor
struct ShieldPlayerTests {
    /// Stands in for the app: work that goes on until the test ends it.
    private final class Work {
        var isGoingOn = true
        /// How many times it still says that it is over although it is not.
        var gap = 0
        var worked = true
        var wasAskedFor: Bool?
    }

    private let player: ShieldPlayer
    private let work = Work()

    /// Never written to disk, and not shared with the tests that run at the same time.
    private final class Memory: UserDefaults, @unchecked Sendable {
        private var values: [String: Any] = [:]
        override func string(forKey key: String) -> String? { values[key] as? String }
        override func set(_ value: Any?, forKey key: String) { values[key] = value }
    }

    init() {
        player = ShieldPlayer(memory: Memory())
        player.show(.on, categories: ProtectionCategory.allCases, isWatched: true, reduceMotion: false)
    }

    private func follow(reduceMotion: Bool = false, delay: Duration = .milliseconds(20)) {
        player.follow(reduceMotion: reduceMotion, delay: delay) { [work] in
            if work.gap > 0 {
                work.gap -= 1
                return false
            }
            return work.isGoingOn
        } worked: { [work] in
            work.wasAskedFor = $0
            return work.worked
        }
    }

    /// Time enough for a busy computer; it goes on as soon as the condition is met.
    private func wait(for condition: () -> Bool) async -> Bool {
        for _ in 0..<1000 where !condition() { try? await Task.sleep(for: .milliseconds(20)) }
        return condition()
    }

    @Test("Work that nobody asked for moves the shield until it is done")
    func automatic() async {
        follow()
        #expect(await wait { player.isUpdating })
        #expect(player.motion != nil)
        #expect(player.motion?.duration == nil) // It goes on for as long as the work does.
        work.isGoingOn = false
        #expect(await wait { !player.isUpdating })
        #expect(player.motion?.to == .on)
        #expect(player.isShowingUpdate, "The words wait for the tick")
        #expect(await wait { !player.isShowingUpdate })
        #expect(player.look == .on && player.motion != nil)
        #expect(work.wasAskedFor == false)
        #expect(await wait { player.motion == nil })
        #expect(player.results == 0) // No tap on the iPhone for something nobody asked for.
    }

    @Test("Work that is over at once is not shown")
    func short() async throws {
        follow(delay: .milliseconds(200))
        work.isGoingOn = false
        try await Task.sleep(for: .milliseconds(600))
        #expect(!player.isUpdating && player.motion == nil)
    }

    @Test("A short gap between two pieces of work does not end the animation")
    func gap() async throws {
        follow()
        #expect(await wait { player.isUpdating })
        let start = player.startedAt
        work.gap = 3
        #expect(await wait { work.gap == 0 })
        try await Task.sleep(for: .milliseconds(500))
        #expect(player.isUpdating && player.startedAt == start)
        work.isGoingOn = false
        #expect(await wait { !player.isUpdating })
    }

    @Test("An update asked for during automatic work is done, in the same animation")
    func askedForMeanwhile() async {
        follow()
        #expect(await wait { player.isUpdating })
        let start = player.startedAt
        var isDone = false
        await player.update(reduceMotion: false) {
            isDone = true
            work.isGoingOn = false
            _ = await wait { work.wasAskedFor != nil }
            return true
        }
        #expect(isDone)
        #expect(work.wasAskedFor == true)
        #expect(player.startedAt == start)
    }

    @Test("Automatic work that fails shows a warning")
    func failure() async {
        work.worked = false
        follow()
        #expect(await wait { player.isUpdating })
        work.isGoingOn = false
        #expect(await wait { player.look == .updateFailed })
        #expect(!player.isShowingUpdate)
    }

    @Test("A shield that is down does not move, and does once it is up again")
    func switchedOff() async throws {
        player.show(.switchedOff, categories: [], isWatched: true, reduceMotion: true)
        #expect(await wait { player.look == .switchedOff && player.motion == nil })
        follow()
        try await Task.sleep(for: .milliseconds(300))
        #expect(!player.isUpdating)
        player.show(.on, categories: ProtectionCategory.allCases, isWatched: true, reduceMotion: true)
        #expect(await wait { player.isUpdating })
        work.isGoingOn = false
        #expect(await wait { !player.isUpdating })
    }

    private func show(_ look: ShieldLook) {
        player.show(look, categories: ProtectionCategory.allCases, isWatched: true, reduceMotion: false)
    }

    @Test("Someone who switches off and on again sees each tap at once, and the shield ends where the last one leaves it")
    func quickTaps() async throws {
        for look in [ShieldLook.switchedOff, .on, .switchedOff, .on, .switchedOff] {
            show(look)
            #expect(player.motion?.to == look)
            try await Task.sleep(for: .milliseconds(150))
        }
        #expect(await wait { player.motion == nil })
        #expect(player.look == .switchedOff)
        show(.on)
        show(.switchedOff)
        #expect(player.motion?.to == .switchedOff)
        #expect(await wait { player.motion == nil })
        #expect(player.look == .switchedOff)
    }

    @Test("Switching off does not wait for the end of an update, which goes on when the shield is up again")
    func switchedDuringUpdate() async {
        follow()
        #expect(await wait { player.isUpdating })
        show(.switchedOff)
        #expect(player.motion?.to == .switchedOff)
        #expect(await wait { player.motion == nil })
        #expect(player.isUpdating && player.look == .switchedOff)
        show(.on)
        #expect(await wait { player.motion?.isDefending == true })
        work.isGoingOn = false
        #expect(await wait { !player.isUpdating && player.motion == nil })
        #expect(player.look == .on)
    }

    @Test("Turned on while Safari still loads the rules, the shield defends at once and shows its tick only when that is done")
    func turnedOnWhileLoading() async {
        show(.switchedOff)
        #expect(await wait { player.motion == nil && player.look == .switchedOff })
        var looks: [ShieldLook] = []
        show(.on)
        follow()
        #expect(await wait {
            if let sign = player.motion?.arrivals.last?.look, player.motion?.signTime == nil { looks.append(sign) }
            return player.isUpdating
        })
        #expect(looks.isEmpty, "No tick before the rules are there")
        #expect(player.motion?.isDefending == true && player.motion?.to == .on)
        #expect(player.look == .on && player.isShowingUpdate, "The words speak of the work, and no longer of Aspis being off")
        let start = player.startedAt
        work.isGoingOn = false
        #expect(await wait { !player.isUpdating })
        #expect(player.startedAt == start, "One movement from the ground to the tick")
        #expect(player.motion?.arrivals.map(\.look) == [.on])
        #expect(await wait { player.motion == nil })
        #expect(player.look == .on && !player.isShowingUpdate && player.results == 2)
    }

    @Test("Turned on with nothing left to load, the tick comes with the shield")
    func turnedOnWithoutWork() async {
        show(.switchedOff)
        #expect(await wait { player.motion == nil })
        show(.on)
        #expect(await wait { player.motion == nil })
        #expect(player.look == .on && !player.isUpdating)
    }

    @Test("Switching off while the shield waits for the rules lays it down at once")
    func switchedOffWhileLoading() async {
        show(.switchedOff)
        #expect(await wait { player.motion == nil })
        show(.on)
        follow()
        #expect(await wait { player.motion?.isDefending == true })
        show(.switchedOff)
        #expect(player.motion?.to == .switchedOff)
        work.isGoingOn = false
        #expect(await wait { player.motion == nil && !player.isUpdating })
        #expect(player.look == .switchedOff && !player.isShowingUpdate)
    }

    @Test("With Reduce Motion the button still says that an update runs")
    func reduceMotion() async {
        follow(reduceMotion: true)
        #expect(await wait { player.isUpdating })
        #expect(player.motion == nil)
        work.isGoingOn = false
        #expect(await wait { !player.isUpdating })
        #expect(!player.isShowingUpdate)
    }
}
