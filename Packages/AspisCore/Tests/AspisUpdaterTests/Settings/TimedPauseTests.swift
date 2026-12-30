// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
@testable import AspisEngine
import AspisModel
import Foundation
import Testing

@Suite("Pauses of a website that end by themselves")
struct TimedPauseTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var later: Date { now.addingTimeInterval(3_600) }

    @Test("Until tomorrow is until four in the morning, also for someone who is up after midnight")
    func lengths() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Rome"))
        func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date? {
            calendar.date(from: DateComponents(year: 2027, month: 3, day: day, hour: hour, minute: minute))
        }
        // On the 28th the clocks go forward.
        for (start, end) in [((27, 23, 50), (28, 4)), ((28, 0, 30), (28, 4)), ((28, 4, 0), (29, 4))] {
            #expect(PauseLength.untilTomorrow.end(from: try #require(date(start.0, start.1, start.2)), in: calendar) == date(end.0, end.1))
        }
        #expect(PauseLength.hour.end(from: now) == later)
        #expect(PauseLength.always.end(from: now) == nil)
    }

    @Test("A pause gets an end, another one and none again, and is over when its time is up")
    func ending() {
        var config = AspisConfiguration()
        config.setPaused(true, on: "bank.test")
        config.setPauseEnd(later, on: "shop.test")
        #expect(config.pauses == [PausedWebsite(website: "bank.test", end: nil), PausedWebsite(website: "shop.test", end: later)])
        #expect(config.exemptions.paused == ["bank.test", "shop.test"])
        #expect(config.nextPauseEnd == later)

        let didEndEarly = config.endPauses(at: now), didEnd = config.endPauses(at: later)
        #expect(!didEndEarly && didEnd)
        #expect(config.pausedWebsites == ["bank.test"])

        config.setPauseEnd(later, on: "bank.test")
        #expect(config.allowlistedDomains.isEmpty && config.pauseEnd(on: "bank.test") == later)
        config.setPauseEnd(nil, on: "bank.test")
        #expect(config.pauseEnds.isEmpty && config.allowlistedDomains == ["bank.test"])
    }

    @Test("On a part of a paused website, the length is that of the pause there, and resuming ends it")
    func subdomains() {
        var config = AspisConfiguration()
        config.setPaused(true, on: "example.com")
        config.setPauseEnd(later, on: "news.example.com")
        #expect(config.pauses == [PausedWebsite(website: "example.com", end: later)])
        #expect(config.isPaused(on: "news.example.com") && config.pauseEnd(on: "news.example.com") == later)
        config.setPaused(false, on: "news.example.com")
        #expect(config.pausedWebsites.isEmpty)
    }

    @Test("It is stored, stays when only the advanced settings are reset, and goes neither into a backup nor to iCloud")
    func storing() async throws {
        let store = makeTempStore()
        var config = AspisConfiguration()
        config.setPauseEnd(later, on: "shop.test")
        try await store.saveConfiguration(config)
        let stored = await store.loadConfiguration()
        #expect(stored.pauseEnds == ["shop.test": later])
        #expect(stored.resetting(.advanced).pauseEnds == stored.pauseEnds && stored.resetting(.everything).pauseEnds.isEmpty)
        #expect(AspisBackup(from: stored).allowlistedDomains.isEmpty)
        #expect(SyncedPart.websites.value(of: stored) == SyncedPart.websites.value(of: AspisConfiguration()))

        // What comes from elsewhere leaves it alone, unless it pauses the website for good.
        var other = AspisConfiguration()
        for (websites, ends) in [(["bank.test"], ["shop.test": later]), (["shop.test"], [:])] {
            other.allowlistedDomains = websites
            let adopted = try SyncedPart.adopt([.websites: SyncedPart.websites.value(of: other)], in: stored)
            #expect(adopted.allowlistedDomains == websites && adopted.pauseEnds == ends)
        }
    }

    /// The websites Safari's blocker for ads leaves alone.
    private func leftAlone(_ store: AspisStore) async throws -> [String]? {
        let rules = try Data(contentsOf: await store.compiledSlotURL(for: .ads))
        return try JSONDecoder().decode([SafariContentBlockerRule].self, from: rules).last?.trigger.ifDomain
    }

    @Test("The app's next look at the rules ends it, in Safari's rules too, and not before its time")
    func inTheApp() async throws {
        let store = makeTempStore(), updater = SmartListUpdater(store: store, catalog: [])
        try await store.mutateConfiguration { [later] in
            $0.customRulesText = "||ad.test^"
            $0.setPauseEnd(later, on: "shop.test")
        }
        _ = try await updater.compileIfNeeded(now: now)
        #expect(try await leftAlone(store) == ["*shop.test"])
        #expect(try await updater.compileIfNeeded(now: later.addingTimeInterval(-1)) == nil)
        #expect(try await updater.compileIfNeeded(now: later) != nil)
        #expect(try await leftAlone(store) == nil)
        #expect(await store.loadConfiguration().pauseEnds.isEmpty)
    }

    @Test("Aspis: Extra gives a pause its length, and ends it when the time is up while the app is closed")
    func inAspisExtra() async throws {
        let store = makeTempStore()
        let handler = WebExtensionNativeMessageHandler(store: store, safariCoordinator: SafariServicesBlockerCoordinator(), buildFlavor: .personal)
        func ask(_ message: [String: String]) async -> [String: Any] { await handler.handleMessageResponse(message).dictionary }
        _ = await ask(["action": "getBundle", "currentHash": ""])

        let length = ["action": "setPauseLength", "domain": "www.shop.test", "length": "hour"]
        #expect(await ask(length)["ok"] as? Bool == false) // Not paused.
        _ = await ask(["action": "toggleAllowlist", "domain": "www.shop.test"])
        let end = try #require(await ask(length)["pauseEnd"] as? Double)
        #expect(abs(end / 1_000 - Date.now.timeIntervalSince1970 - 3_600) < 60)
        #expect(await ask(length.merging(["length": "forever"]) { $1 })["ok"] as? Bool == false)

        let during = await ask(["action": "getBundle", "currentHash": ""])
        #expect(during["allowlistedDomains"] as? [String] == ["shop.test"] && during["nextPauseEnd"] as? Double != nil)
        #expect(during["pauseEnds"] as? [String: Double] == ["shop.test": try #require(during["nextPauseEnd"] as? Double)])
        #expect(try await leftAlone(store) == ["*shop.test"])

        try await store.mutateConfiguration { $0.setPauseEnd(.now.addingTimeInterval(-1), on: "shop.test") }
        let after = await ask(["action": "getBundle", "currentHash": ""])
        #expect(after["allowlistedDomains"] as? [String] == [] && after["nextPauseEnd"] is NSNull)
        #expect(try await leftAlone(store) != ["*shop.test"])
    }
}
