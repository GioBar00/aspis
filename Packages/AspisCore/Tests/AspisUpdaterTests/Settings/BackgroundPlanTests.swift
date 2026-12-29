// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import Foundation
import Testing

@Suite("What iOS runs while Aspis is not open")
struct BackgroundPlanTests {
    private static let hour: TimeInterval = 3_600

    private func plan(updates: Bool, hours: Int = 12, checksSafari: Bool) -> BackgroundPlan {
        var policy = UpdatePolicy()
        policy.backgroundRefreshEnabled = updates
        policy.minimumRefreshIntervalHours = hours
        return BackgroundPlan(policy, checksSafari: checksSafari)
    }

    @Test("Automatic updates come as often as chosen, and the short task at least every six hours", arguments: [true, false])
    func updates(checksSafari: Bool) {
        let usual = plan(updates: true, checksSafari: checksSafari)
        #expect(usual.refresh == 6 * Self.hour && usual.processing == 12 * Self.hour)
        let often = plan(updates: true, hours: 2, checksSafari: checksSafari)
        #expect(often.refresh == 2 * Self.hour && often.processing == 2 * Self.hour)
    }

    @Test("Without automatic updates, only the look at Safari is left, and only for whoever wants the notification")
    func noUpdates() {
        let check = plan(updates: false, checksSafari: true)
        #expect(check.refresh == 6 * Self.hour && check.processing == nil)
        let nothing = plan(updates: false, checksSafari: false)
        #expect(nothing.refresh == nil && nothing.processing == nil)
    }

    @Test("The end of a pause brings the short task forward, and is a reason of its own for it")
    func pauseEnd() {
        var policy = UpdatePolicy()
        policy.backgroundRefreshEnabled = false
        let only = BackgroundPlan(policy, checksSafari: false, pauseEnd: Self.hour)
        #expect(only.refresh == Self.hour && only.processing == nil)
        #expect(BackgroundPlan(policy, checksSafari: true, pauseEnd: 16 * Self.hour).refresh == 6 * Self.hour)
        #expect(BackgroundPlan(policy, checksSafari: true, pauseEnd: -5).refresh == 0)
    }
}
