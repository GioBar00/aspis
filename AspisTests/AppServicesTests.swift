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

    @Test("A start turns on the lists for the languages of the device and downloads them, once")
    func listsForLanguages() async throws {
        let services = makeServices { $0.languages = { ["it-IT", "en-US"] } }
        await services.start()
        #expect(services.settings.configuration.enabledListIDs.contains("adguard-italian"))
        try await wait { services.settings.configuration.listStates["adguard-italian"]?.lastUpdatedAt != nil }
    }

    @Test("Settings from another device leave a DNS Shield running that was turned on in the system's settings, and a reset stops it")
    func shieldTurnedOnElsewhere() async throws {
        var tunnel: (any DNSShieldCoordinating)?
        let services = makeServices { tunnel = $0.shieldControl }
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

    @Test("Each change of the switch is told, because on iPhone the look at Safari has to be planned")
    func switched() async throws {
        var changes: [Bool] = []
        notice.didSwitch = { [notice] in changes.append(notice.isOn) }
        notice.setOn(true)
        notice.setOn(true)
        #expect(changes == [true])
        notice.setOn(false)
        #expect(changes == [true, false])

        notifier.isAllowed = false
        notice.setOn(true)
        try await wait { !notice.isOn }
        #expect(changes == [true, false, true, false])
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

@Suite("New versions of Aspis")
@MainActor
struct NewVersionServiceTests {
    private func service(_ source: any NewVersionSource?, in services: AppServices, installed: String = "1.2.1", build: String = "29") -> NewVersionService {
        NewVersionService(source: source, settings: services.settings, memory: services.memory, installed: installed, installedBuild: build)
    }

    @Test("It asks once a day, and keeps what it found until it is installed")
    func onceADay() async {
        let services = makeServices(), source = FakeVersions("1.3.0")
        let service = service(source, in: services)
        await service.look()
        #expect(service.offer?.version == "1.3.0")
        await service.look()
        #expect(await source.questions == 1)
        await service.look(now: .now.addingTimeInterval(90_000))
        #expect(await source.questions == 2)
        let later = self.service(source, in: services, installed: "1.3.0")
        await later.look()
        #expect(later.offer == nil)
    }

    @Test("A version someone skipped does not come back, and the next one does")
    func skipping() async {
        let services = makeServices()
        let first = service(FakeVersions("1.3.0"), in: services)
        await first.look()
        first.skip()
        #expect(first.offer == nil)
        await first.look(now: .now.addingTimeInterval(90_000))
        #expect(first.offer == nil)
        let second = service(FakeVersions("1.4.0"), in: services)
        await second.look(now: .now.addingTimeInterval(200_000))
        #expect(second.offer?.version == "1.4.0")
    }

    @Test("The same version again counts if its build is new, and skipping one build does not skip the next")
    func newBuild() async {
        let services = makeServices()
        let same = service(FakeVersions("1.2.1", build: "29"), in: services)
        await same.look()
        #expect(same.offer == nil && !same.isOnlyNewBuild)
        let next = service(FakeVersions("1.2.1", build: "30"), in: services)
        await next.look(now: .now.addingTimeInterval(90_000))
        #expect(next.offer?.build == "30" && next.isOnlyNewBuild)
        next.skip()
        await next.look(now: .now.addingTimeInterval(90_001))
        #expect(next.offer == nil)
        let later = service(FakeVersions("1.2.1", build: "31"), in: services)
        await later.look(now: .now.addingTimeInterval(200_000))
        #expect(later.offer?.build == "31")
    }

    @Test("No answer is no news: it asks again without a connection, and once a day if there is nothing")
    func nothing() async {
        let services = makeServices(), source = FakeVersions(nil)
        let service = service(source, in: services)
        await service.look()
        await service.look()
        #expect(await source.questions == 1)
        await source.disconnect()
        await service.look(now: .now.addingTimeInterval(90_000))
        await service.look(now: .now.addingTimeInterval(90_001))
        #expect(await source.questions == 3)
        #expect(service.offer == nil)
    }

    @Test("Only a source that can install offers to, and cancelling keeps the offer")
    func installing() async {
        let services = makeServices()
        #expect(!service(FakeVersions("1.3.0"), in: services).canInstall)
        let service = service(FakeInstaller(), in: services)
        await service.look()
        #expect(service.canInstall && service.installation == nil)
        await service.install()
        #expect(service.installation == .downloading(nil))
        service.cancelInstallation()
        #expect(service.installation == nil && service.offer?.version == "1.3.0")
    }

    @Test("The Mac version with Sparkle has the same Info.plist and entitlements as the others, and only Sparkle's more")
    func sparkleFiles() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        func read(_ path: String) throws -> NSDictionary {
            try NSDictionary(contentsOf: root.appending(path: path), error: ())
        }
        func onlyIn(_ more: NSDictionary, not less: NSDictionary) throws -> Set<String> {
            let extra = NSMutableDictionary(dictionary: more)
            for (key, value) in less {
                #expect((more[key] as? NSObject) == (value as? NSObject), "\(key) is not the same")
                extra.removeObject(forKey: key)
            }
            return try Set(#require(extra.allKeys as? [String]))
        }
        let keys = try onlyIn(read("Config/Info-Mac-Personal.plist"), not: read("Aspis/Info.plist"))
        #expect(!keys.isEmpty && keys.allSatisfy { $0.hasPrefix("SU") })
        let entitlements = try onlyIn(read("Aspis/Aspis-macOS-Personal.entitlements"), not: read("Aspis/Aspis-macOS.entitlements"))
        #expect(entitlements == ["com.apple.security.temporary-exception.mach-lookup.global-name"])
    }

    @Test("Turned off, it asks nobody and shows nothing")
    func turnedOff() async {
        let services = makeServices(), source = FakeVersions("1.3.0")
        let service = service(source, in: services)
        await service.look()
        await services.settings.save { $0.updatePolicy.checksForNewVersions = false }
        await service.look(now: .now.addingTimeInterval(90_000))
        #expect(await source.questions == 1)
        #expect(service.offer == nil)
    }
}
