// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import Foundation
import Testing

/// Several devices of one person, and an iCloud that is only a dictionary.
@Suite("Settings through iCloud")
struct SettingsSyncTests {
    private let cloud = FakeCloud()

    private struct Device {
        let store = makeTempStore()
        let sync: SettingsSync

        init(_ cloud: FakeCloud, copyInterval: TimeInterval) { sync = SettingsSync(store: store, cloud: cloud, copyInterval: copyInterval) }

        func change(_ change: @escaping @Sendable (inout AspisConfiguration) -> Void) async throws {
            try await store.mutateConfiguration { change(&$0) }
        }

        var settings: AspisConfiguration { get async { await store.loadConfiguration() } }
        var earlier: [EarlierSettings] { EarlierSettings.all(in: store.container) }
    }

    /// Two devices that are in sync.
    private func twoDevices(
        copyInterval: TimeInterval = 0, _ start: @escaping @Sendable (inout AspisConfiguration) -> Void = { _ in }
    ) async throws -> (Device, Device) {
        let a = Device(cloud, copyInterval: copyInterval), b = Device(cloud, copyInterval: copyInterval)
        try await a.change(start)
        for device in [a, b] {
            try await device.sync.setOn(true)
            try await device.sync.setIncludesWebsites(true)
            try await device.sync.setIncludesTheme(true)
            try await device.sync.sync()
        }
        return (a, b)
    }

    // MARK: Joining

    @Test("Nothing leaves the device while sync is off")
    func off() async throws {
        let device = Device(cloud, copyInterval: 0)
        #expect(try await !device.sync.sync())
        #expect(await cloud.calls == 0)
    }

    @Test("A new device takes the settings and brings along what was chosen on it")
    func joining() async throws {
        let a = Device(cloud, copyInterval: 0), b = Device(cloud, copyInterval: 0)
        try await a.change {
            $0.customRulesText = "||a.example^"
            $0.enabledListIDs.remove("easylist")
        }
        try await b.change { $0.customRulesText = "||b.example^"; $0.addOns[.skipSponsors] = true }
        for device in [a, b] { try await device.sync.setOn(true) }
        try await a.sync.sync()
        #expect(try await b.sync.sync())
        #expect(try await a.sync.sync())
        #expect(try await !b.sync.sync())

        for device in [a, b] {
            let settings = await device.settings
            #expect(settings.customRulesText == "||a.example^\n||b.example^")
            #expect(settings.addOns[.skipSponsors])
            #expect(!settings.enabledListIDs.contains("easylist"))
        }
    }

    @Test("What belongs to one device stays there")
    func ownThings() async throws {
        let (a, b) = try await twoDevices()
        try await a.change {
            $0.isBlockingOn = false
            $0.dnsShieldSettings.isEnabled = true
            $0.dnsShieldSettings.networkDNSDomains = ["home.example"]
            $0.dnsShieldSettings.upstreamPreset = .quad9DoH
            $0.interfaceSettings.isAdvanced = true
            $0.updatePolicy.lastSuccessfulSyncAt = .now
        }
        try await a.sync.sync()
        try await b.sync.sync()
        let settings = await b.settings
        #expect(settings.isBlockingOn && !settings.dnsShieldSettings.isEnabled && !settings.interfaceSettings.isAdvanced)
        #expect(settings.dnsShieldSettings.networkDNSDomains.isEmpty && settings.updatePolicy.lastSuccessfulSyncAt == nil)
        #expect(settings.dnsShieldSettings.upstreamPreset == .quad9DoH)
    }

    @Test("Paused websites go only with their own switch")
    func websites() async throws {
        let device = Device(cloud, copyInterval: 0)
        try await device.change { $0.allowlistedDomains = ["private.example"] }
        try await device.sync.setOn(true)
        try await device.sync.sync()
        let saved = try #require(await cloud.value(of: .choices))
        #expect(saved["allowlistedDomains"] == nil)
        #expect(await cloud.value(of: .websites) == nil)

        try await device.sync.setIncludesWebsites(true)
        try await device.sync.sync()
        #expect(await cloud.value(of: .websites)?["allowlistedDomains"] == .array([.string("private.example")]))
    }

    @Test("The theme goes only between devices that have its switch on")
    func theme() async throws {
        let a = Device(cloud, copyInterval: 0), b = Device(cloud, copyInterval: 0)
        try await a.change { $0.interfaceSettings.theme = .bronze }
        for device in [a, b] {
            try await device.sync.setOn(true)
            #expect(await !device.sync.status.includesTheme)
            try await device.sync.sync()
        }
        #expect(await cloud.value(of: .theme) == nil)
        #expect(await cloud.value(of: .choices)?["interfaceSettings"]?["theme"] == nil)

        try await a.sync.setIncludesTheme(true)
        try await a.sync.sync()
        try await b.sync.sync()
        #expect(await b.settings.interfaceSettings.theme == .teal)

        try await b.sync.setIncludesTheme(true)
        #expect(try await b.sync.sync())
        #expect(await b.settings.interfaceSettings.theme == .bronze)

        // Off again: each device has its own from now on.
        try await b.sync.setIncludesTheme(false)
        try await b.change { $0.interfaceSettings.theme = .indigo }
        try await b.sync.sync()
        try await a.sync.sync()
        #expect(await a.settings.interfaceSettings.theme == .bronze)
    }

    @Test("A theme that a test version put among the other settings is not taken over, and sync stays on")
    func themeFromBefore() async throws {
        let device = Device(cloud, copyInterval: 0)
        try await device.sync.setOn(true)
        try await device.sync.sync()
        await cloud.edit(.choices) { $0["interfaceSettings"]?["theme"] = .string("crimson") }
        try await device.sync.sync()
        #expect(await device.settings.interfaceSettings.theme == .teal)

        // Its file does not know the switch.
        let file = device.store.container.baseURL.appending(path: "icloud.json")
        var state = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        state["includesTheme"] = nil
        try JSONSerialization.data(withJSONObject: state).write(to: file)
        let status = SettingsSync.storedStatus(in: device.store.container)
        #expect(status.isOn && !status.includesTheme && status.lastSyncedAt != nil)
    }

    // MARK: Changes on several devices

    @Test("Changes of different things on two devices both count")
    func differentThings() async throws {
        let list = CustomSubscription(id: "one", name: "One", urlString: "https://lists.example/one.txt")
        let (a, b) = try await twoDevices {
            $0.allowlistedDomains = ["old.example", "shop.example"]
            $0.customSubscriptions = [list]
        }
        try await a.change {
            $0.allowlistedDomains = ["a.example", "shop.example"]
            $0.customSubscriptions[0].isEnabled = false
            $0.interfaceSettings.theme = .indigo
        }
        try await b.change {
            $0.allowlistedDomains.append("b.example")
            $0.customSubscriptions[0].name = "Renamed"
            $0.customSubscriptions.append(CustomSubscription(id: "two", name: "Two", urlString: "https://lists.example/two.txt"))
            $0.updatePolicy.minimumRefreshIntervalHours = 48
        }
        try await a.sync.sync()
        try await b.sync.sync()
        try await a.sync.sync()
        for device in [a, b] {
            let settings = await device.settings
            #expect(settings.allowlistedDomains == ["a.example", "b.example", "shop.example"])
            #expect(settings.customSubscriptions.map(\.name) == ["Renamed", "Two"])
            #expect(settings.customSubscriptions.map(\.isEnabled) == [false, true])
            #expect(settings.interfaceSettings.theme == .indigo)
            #expect(settings.updatePolicy.minimumRefreshIntervalHours == 48)
        }
    }

    @Test("Own rules are merged line by line", arguments: [
        // (before, here, in iCloud, result)
        ("a\nb", "a\nb\nc", "a\nb\nd", "a\nb\nd\nc"),
        ("a\nb", "b", "a\nb\nd", "b\nd"),
        ("a", "a\n!#if ios\nc\n!#endif", "a\n!#if mac\nd\n!#endif", "a\n!#if mac\nd\n!#endif\n!#if ios\nc\n!#endif"),
        ("", "x", "x", "x"),
        ("a", "", "a\nb", "b"),
        ("a", "a\nb", "a\nb\nc", "a\nb\nc"),
    ])
    func rules(before: String, here: String, inCloud: String, result: String) {
        #expect(SyncedValue.rebaseLines(here, from: before, onto: inCloud) == result)
    }

    @Test("Two devices that save at the same moment lose nothing")
    func sameMoment() async throws {
        let (a, b) = try await twoDevices()
        try await a.change { $0.allowlistedDomains = ["a.example"] }
        try await b.change { $0.allowlistedDomains = ["b.example"] }
        await cloud.beforeNextSave { _ = try? await a.sync.sync() }
        try await b.sync.sync()
        #expect(await b.settings.allowlistedDomains == ["a.example", "b.example"])
        try await a.sync.sync()
        #expect(await a.settings.allowlistedDomains == ["a.example", "b.example"])
    }

    @Test("Syncs that are asked for while one runs come after it", .timeLimit(.minutes(1)))
    func atOnce() async throws {
        let (a, _) = try await twoDevices()
        try await a.change { $0.interfaceSettings.theme = .bronze }
        await cloud.beforeNextSave { try? await Task.sleep(for: .milliseconds(200)) }
        try await withThrowingTaskGroup(of: Bool.self) { group in
            for _ in 0..<4 { group.addTask { try await a.sync.sync() } }
            try await group.waitForAll()
        }
        #expect(await cloud.value(of: .theme)?["interfaceSettings"]?["theme"] == .string("bronze"))
    }

    @Test("A change made while iCloud answers stays, and goes out next time")
    func changeMeanwhile() async throws {
        let (a, b) = try await twoDevices()
        try await a.change { $0.interfaceSettings.theme = .crimson }
        await cloud.beforeNextSave { try? await a.change { $0.allowlistedDomains = ["late.example"] } }
        try await a.sync.sync()
        #expect(await a.settings.allowlistedDomains == ["late.example"])
        try await a.sync.sync()
        try await b.sync.sync()
        #expect(await b.settings.allowlistedDomains == ["late.example"])
        #expect(await b.settings.interfaceSettings.theme == .crimson)
    }

    // MARK: Other versions of Aspis

    @Test("What a newer version added survives this one")
    func unknownFields() async throws {
        let (a, _) = try await twoDevices()
        await cloud.edit(.choices) { $0["newThing"] = .string("kept") }
        await cloud.edit(.theme) { $0["interfaceSettings"]?["theme"] = .string("gold") }
        try await a.sync.sync()
        try await a.change { $0.addOns[.showDislikes] = true }
        try await a.sync.sync()
        let saved = try #require(await cloud.value(of: .choices))
        #expect(saved["newThing"] == .string("kept"))
        #expect(await cloud.value(of: .theme)?["interfaceSettings"]?["theme"] == .string("gold"))
        #expect(saved["addOns"]?["showsDislikes"] == .bool(true))
    }

    @Test("What this version cannot read changes nothing, here and there")
    func unreadable() async throws {
        let (a, _) = try await twoDevices()
        await cloud.edit(.choices) { $0["dnsShieldSettings"]?["upstreamPreset"] = .string("newService") }
        try await a.change { $0.interfaceSettings.theme = .bronze }
        let before = await cloud.value(of: .choices)
        await #expect(throws: SyncProblem.needsNewerVersion) { try await a.sync.sync() }
        #expect(await cloud.value(of: .choices) == before)
        #expect(await a.settings.interfaceSettings.theme == .bronze)
        #expect(await a.sync.status.isOn)
    }

    // MARK: Going back and leaving

    @Test("The settings from before a received change can be restored, and only the newest are kept")
    func earlierSettings() async throws {
        let (a, b) = try await twoDevices()
        #expect(b.earlier.isEmpty)
        for number in 1...7 {
            try await a.change { $0.customRulesText = "||\(number).example^" }
            try await a.sync.sync()
            try await b.sync.sync()
        }
        #expect(b.earlier.count == 5)
        let newest = try #require(b.earlier.first)
        #expect(try await b.store.importBackup(newest.backup()).customRulesText == "||6.example^")
        try await b.sync.sync()
        try await a.sync.sync()
        #expect(await a.settings.customRulesText == "||6.example^")
    }

    @Test("Many changes from another device in one day use up one copy, so that older ones stay")
    func copiesPerDay() async throws {
        let (a, b) = try await twoDevices(copyInterval: 60 * 60)
        try await b.change { $0.customRulesText = "||before.example^" }
        for number in 1...3 {
            try await a.change { $0.customSubscriptions = [CustomSubscription(id: "\(number)", name: "List", urlString: "https://lists.example/a.txt")] }
            try await a.sync.sync()
            try await b.sync.sync()
        }
        #expect(await b.settings.customSubscriptions.map(\.id) == ["3"])
        #expect(b.earlier.count == 1)
        #expect(try await b.store.importBackup(#require(b.earlier.first).backup()).customRulesText == "||before.example^")
        #expect(b.earlier.count == 2) // Restoring always makes one.
    }

    @Test("Deleting the copy in iCloud turns sync off on every device, and each keeps its settings")
    func deleting() async throws {
        let (a, b) = try await twoDevices { $0.interfaceSettings.theme = .indigo }
        try await a.sync.deleteFromCloud()
        #expect(await !a.sync.status.isOn)
        await #expect(throws: SyncProblem.turnedOff) { try await b.sync.sync() }
        #expect(await !b.sync.status.isOn)
        #expect(await b.settings.interfaceSettings.theme == .indigo)
        #expect(await cloud.value(of: .choices) == nil)

        try await b.sync.setOn(true)
        try await b.sync.sync()
        #expect(await cloud.value(of: .choices) != nil)
    }

    @Test("A device that is reset leaves sync, changes nothing for the others, and gets everything back when it joins again")
    func resetting() async throws {
        let (a, b) = try await twoDevices { $0.customRulesText = "||mine.example^"; $0.allowlistedDomains = ["example.com"] }
        try await a.sync.forget()
        _ = try await a.store.reset(.everything)
        try await a.sync.sync()
        #expect(try await !b.sync.sync())
        #expect(await b.settings.customRulesText == "||mine.example^")

        try await a.sync.setOn(true)
        try await a.sync.setIncludesWebsites(true)
        try await a.sync.sync()
        #expect(await a.settings.customRulesText == "||mine.example^")
        #expect(await a.settings.allowlistedDomains == ["example.com"])
        #expect(try await !b.sync.sync())
    }

    @Test("Another account gets nothing by itself")
    func otherAccount() async throws {
        let (a, _) = try await twoDevices { $0.customRulesText = "||mine.example^" }
        await cloud.signIn(as: "someone else")
        await #expect(throws: SyncProblem.turnedOff) { try await a.sync.sync() }
        #expect(await cloud.value(of: .choices) == nil)
    }

    @Test("What was removed while sync was off stays removed, and a restart forgets nothing")
    func offAndOn() async throws {
        let (a, b) = try await twoDevices { $0.allowlistedDomains = ["one.example", "two.example"] }
        try await a.sync.setOn(false)
        try await a.change { $0.allowlistedDomains = ["one.example"] }
        let restarted = SettingsSync(store: a.store, cloud: cloud)
        try await restarted.setOn(true)
        try await restarted.sync()
        try await b.sync.sync()
        #expect(await b.settings.allowlistedDomains == ["one.example"])
        #expect(SettingsSync.storedStatus(in: a.store.container).lastSyncedAt != nil)
    }

    @Test("Without a connection everything stays as it is")
    func unreachable() async throws {
        let (a, _) = try await twoDevices()
        try await a.change { $0.interfaceSettings.theme = .bronze }
        await cloud.setReachable(false)
        await #expect(throws: SyncProblem.unreachable) { try await a.sync.sync() }
        await cloud.setReachable(true)
        try await a.sync.sync()
        #expect(await cloud.value(of: .theme)?["interfaceSettings"]?["theme"] == .string("bronze"))
    }
}

private actor FakeCloud: SettingsCloud {
    private var user = "someone"
    private var places: [String: [SyncedPart: CloudCopy]] = [:]
    private var isReachable = true
    private var interruption: (@Sendable () async -> Void)?
    private(set) var calls = 0

    func signIn(as name: String) { user = name }
    func setReachable(_ reachable: Bool) { isReachable = reachable }
    func beforeNextSave(_ action: @escaping @Sendable () async -> Void) { interruption = action }
    func value(of part: SyncedPart) -> SyncedValue? { places[user]?[part].flatMap { try? SyncedPart.unpack($0.data) } }

    func edit(_ part: SyncedPart, _ change: (inout SyncedValue) -> Void) {
        guard var value = value(of: part), change(&value) == (), let data = try? SyncedPart.pack(value) else { return }
        places[user]?[part] = CloudCopy(data: data, version: newVersion())
    }

    func account() throws -> String {
        calls += 1
        guard isReachable else { throw SyncProblem.unreachable }
        return user
    }

    func load(_ parts: [SyncedPart]) -> [SyncedPart: CloudCopy]? { places[user]?.filter { parts.contains($0.key) } }
    func createPlace() { places[user] = [:] }
    func deleteEverything() { places[user] = nil }

    func save(_ data: Data, as part: SyncedPart, replacing old: CloudCopy?) async -> Bool {
        if let interruption {
            self.interruption = nil
            await interruption()
        }
        guard places[user]?[part]?.version == old?.version else { return false }
        places[user]?[part] = CloudCopy(data: data, version: newVersion())
        return true
    }

    private func newVersion() -> Data { Data(UUID().uuidString.utf8) }
}
