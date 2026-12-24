// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation
import Testing

@Suite("What concerns several services")
@MainActor
struct AppServicesTests {
    @Test("A start builds the rules and says nothing")
    func start() async throws {
        let services = makeServices(.setupNeeded)
        await services.start()
        #expect(services.settings.configuration.lastCompilationReport != nil)
        #expect(services.settings.messages[.error] == nil)
    }

    @Test("The last tap on the switch for all blocking counts")
    func blocking() async throws {
        let services = makeServices()
        await services.start()
        services.setBlocking(false)
        services.setBlocking(true)
        services.setBlocking(false)
        try await wait { !services.settings.configuration.isBlockingOn && !services.rules.isWorking }
        #expect(ProtectionViewModel(services).look == .switchedOff)
    }

    @Test("A reset of everything is done before the lists are downloaded, and switches off what would undo it")
    func reset() async throws {
        let server = HeldServer(), notifier = FakeNotifier()
        let services = makeServices(.syncOn) {
            $0.http = server
            $0.notifier = notifier
        }
        await services.start()
        services.notice.setOn(true)
        await services.settings.save {
            $0.interfaceSettings.theme = .indigo
            $0.listStates = [:]
        }

        BackupViewModel(services).reset()
        try await wait { services.message(.resetDone) }
        let settings = services.settings.configuration
        #expect(settings.interfaceSettings.theme == .teal && settings.allowlistedDomains.isEmpty && settings.customRulesText.isEmpty)
        #expect(!services.sync.status.isOn && !services.notice.isOn)
        #expect(services.sync.problem == nil)

        try await wait("The missing lists come") { await server.requests > 0 }
        await server.open()
        await services.rules.waitUntilDone()
    }

    @Test("A list another device turned on comes even if Aspis does not update by itself")
    func listFromElsewhere() async throws {
        let services = makeServices()
        await services.start()
        await services.settings.save {
            $0.updatePolicy.backgroundRefreshEnabled = false
            $0.customSubscriptions = [CustomSubscription(id: "one", name: "One", urlString: "https://lists.example/one.txt")]
        }
        let backup = try JSONEncoder.backup.encode(AspisBackup(from: services.settings.configuration))
        await services.settings.save { $0.customSubscriptions = [] }
        try await services.restoreBackup(backup)
        try await wait { services.settings.configuration.listStates["custom-one"]?.lastUpdatedAt != nil }
    }

    @Test("Settings from another device leave a DNS Shield running that was turned on in the system's settings, and a reset stops it")
    func shieldTurnedOnElsewhere() async throws {
        var tunnel: (any DNSTunnelCoordinating)?
        let services = makeServices { tunnel = $0.dnsTunnel }
        await services.start()
        try await tunnel?.start()
        #expect(!services.settings.configuration.dnsShieldSettings.isEnabled)
        await services.sync.didReceive()
        #expect(await tunnel?.status() == .connected)
        try await services.reset(.everything)
        #expect(await tunnel?.status() == .disconnected)
    }
}

extension JSONEncoder {
    static var backup: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

@Suite("The notification when protection stops")
@MainActor
struct ProtectionNoticeTests {
    private let notifier = FakeNotifier()
    private let safari = FakeSafari()
    private let services: AppServices
    private let notice: ProtectionNoticeService

    init() {
        let safari = safari
        services = makeServices { $0.safari = safari }
        notice = ProtectionNoticeService(
            safari: services.safari, settings: services.settings, notifier: notifier, memory: services.memory, patience: .milliseconds(50)
        )
        services.safari.didCheck = { [notice] in notice.look() }
    }

    @Test("It comes once, nobody waits for it, and it goes when the switch is on again")
    func once() async throws {
        notice.setOn(true)
        await safari.turnOff([.extra])
        await services.safari.checkSwitches()
        #expect(notifier.shown == 0, "Safari is asked again first")
        await notice.finish()
        #expect(notifier.shown == 1)

        await services.safari.checkSwitches()
        await notice.finish()
        #expect(notifier.shown == 1)

        await safari.turnOff([])
        await services.safari.checkSwitches()
        #expect(notifier.removed == 1)
    }

    @Test("A switch that is off only for a moment is no news")
    func moment() async throws {
        notice.setOn(true)
        await safari.turnOff([.extra])
        await services.safari.checkSwitches()
        await safari.turnOff([])
        await notice.finish()
        #expect(notifier.shown == 0)
    }

    @Test("Nothing comes while it is off, and without permission it goes off")
    func off() async throws {
        await safari.turnOff([.extra])
        await services.safari.checkSwitches()
        await notice.finish()
        #expect(notifier.shown == 0)

        notifier.isAllowed = false
        notice.setOn(true)
        try await wait { !notice.isOn }
        #expect(services.message(.noticeDenied))
    }
}

@Suite("Sync as the app shows it")
@MainActor
struct SyncServiceTests {
    @Test("What another device chose arrives, and what was chosen here stays")
    func receive() async throws {
        let services = makeServices(.syncOn)
        await services.start()
        try await wait { services.settings.configuration.allowlistedDomains.contains("other-device.example") }
        #expect(services.settings.configuration.allowlistedDomains.contains("example.com"))
        #expect(services.settings.configuration.interfaceSettings.theme == .teal)

        SyncViewModel(services).includesTheme = true
        try await wait { services.settings.configuration.interfaceSettings.theme == .bronze }
        #expect(services.sync.problem == nil)
    }

    @Test("An old problem goes when sync is off, however it went off")
    func oldProblem() async throws {
        let services = makeServices(.updateFails)
        let model = SyncViewModel(services)
        model.isOn = true
        try await wait { model.problem != nil }
        #expect(model.problem == SyncProblem.unreachable.text)
        model.isOn = false
        #expect(model.problem == nil)

        model.isOn = true
        try await wait { model.problem != nil }
        try await services.sync.forget()
        #expect(model.problem == nil && !model.isOn)
    }
}
