// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if DEBUG
import AspisCore
import AspisDNS
import Foundation

/// A simulated device, to look at every state of the app without setting it up: in the simulator, Safari never says that a
/// switch is on, and nobody can make a download fail when they want to. Only in Debug builds (`scripts/check-build.sh`
/// checks that). `scripts/try-scenario.sh` starts one:
///
///     -AspisScenario allOn|setupNeeded|safariSilent|updateFails|updateSlow|syncOn|updated|switchOff|changed|newVersion|shieldSilent
///     -AspisPage websites -AspisAdvanced YES      (both optional)
///
/// It starts from the same state each time, in a folder of its own, and never touches the real settings or the network.
enum Scenario: String, CaseIterable {
    /// Everything works.
    case allOn
    /// Nothing is turned on in Safari yet. Its settings cannot be opened, so the button for them turns the switches on.
    case setupNeeded
    /// Safari does not say which switches are on.
    case safariSilent
    /// Everything works, but there is no connection.
    case updateFails
    /// Everything works, but the connection is slow, and so is Safari.
    case updateSlow
    /// Everything works, and settings of another device wait in iCloud: another colour and a paused website more.
    case syncOn
    /// Aspis has just been updated, and says what is new.
    case updated
    /// Safari switched one of the switches off.
    case switchOff
    /// Someone changed settings in Advanced Mode and turned it off again.
    case changed
    /// Everything works, and the App Store has a newer version.
    case newVersion
    /// The DNS Shield is on, but its extension does not answer.
    case shieldSilent

    static let current = UserDefaults.standard.string(forKey: "AspisScenario").map { name in
        guard let scenario = Scenario(rawValue: name) else {
            fatalError("There is no scenario \"\(name)\", only \(allCases.map(\.rawValue).formatted())")
        }
        return scenario
    }

    /// The page to start with.
    static var page: AspisSection? { UserDefaults.standard.string(forKey: "AspisPage").flatMap(AspisSection.init) }

    @MainActor
    func dependencies() -> AppDependencies {
        let suite = "aspis.scenario"
        let memory = UserDefaults(suiteName: suite)!
        memory.removePersistentDomain(forName: suite)
        return dependencies(
            in: FileManager.default.temporaryDirectory.appending(path: "Scenario", directoryHint: .isDirectory), memory: memory
        )
    }

    /// For tests, which run at the same time and need a folder each.
    @MainActor
    func dependencies(in folder: URL, memory: UserDefaults) -> AppDependencies {
        try? FileManager.default.removeItem(at: folder)
        let container = AppGroupContainer(baseURL: folder)
        save(startingConfiguration, in: container)
        if self == .syncOn { turnSyncOn(in: container) }

        let store = AspisStore(container: container)
        return AppDependencies(
            store: store,
            memory: memory,
            http: SimulatedServer(isReachable: self != .updateFails, delay: self == .updateSlow ? .seconds(6) : .milliseconds(200)),
            safari: SimulatedSafari(store: store, answers: self != .safariSilent, turnedOn: turnedOn, delay: self == .updateSlow ? .seconds(3) : .milliseconds(300)),
            shieldControl: SimulatedDNSShield(store: store, isSilent: self == .shieldSilent),
            loginItem: SimulatedLoginItem(),
            dnsServiceAnswers: { _ in true },
            cloud: SimulatedCloud(isReachable: self != .updateFails, hasOtherDevice: self == .syncOn),
            notifier: SimulatedNotifier(),
            networkDomains: { ["home.example"] },
            languages: { [] }, // Not those of the Mac the tests run on.
            newVersions: self == .newVersion ? simulatedVersions : nil
        )
    }

    private var turnedOn: [SafariSwitch] {
        switch self {
        case .setupNeeded: []
        case .switchOff: SafariSwitch.allCases.filter { $0 != .extra }
        default: SafariSwitch.allCases
        }
    }

    private var startingConfiguration: AspisConfiguration {
        var configuration = AspisConfiguration()
        if self == .updated { configuration.compilerRevision = 1 }
        configuration.interfaceSettings.isAdvanced = UserDefaults.standard.bool(forKey: "AspisAdvanced")
        guard self != .setupNeeded else { return configuration }
        configuration.allowlistedDomains = ["example.com"]
        configuration.setPauseEnd(PauseLength.hour.end(), on: "example.org")
        configuration.setPartsOff([.nuisances, .page], on: "shop.example")
        // Hidden before Aspis remembered what it was, and since.
        configuration.customRulesText = "example.com##.promo\nnews.example##div.newsletter-popup\nnews.example##.css-1x2y3z"
        for (selector, kind, text, days) in [
            ("#app-banner", HiddenPartNote.Kind.image, "Get our app", 12.0), ("section.related", .area, "More from this author: ten stories you may have missed this week", 3),
            ("video", .video, "", 0),
        ] {
            configuration.hide("news.example##\(selector)", as: HiddenPartNote(kind: kind, text: text, date: .now.addingTimeInterval(-days * 86_400)))
        }
        configuration.addOns[.stopAutoplay] = true
        configuration.set(.autoplay, isOn: false, on: "videos.example")
        if self == .changed {
            configuration.customRulesText += "\n||ads.example^"
            configuration.webExtensionSettings.showBadgeCounts = false
        }
        let updatedAt = Date.now.addingTimeInterval(self == .updateFails ? -3 * 86_400 : -3_600)
        configuration.updatePolicy.lastSuccessfulSyncAt = updatedAt
        // Not due, or an update would start by itself and change what is on the screen.
        for list in FilterListCatalog.all where configuration.enabledListIDs.contains(list.id) {
            var state = ListSyncState(listID: list.id)
            state.expiresAt = .now.addingTimeInterval(86_400)
            state.lastCheckedAt = updatedAt
            state.lastUpdatedAt = updatedAt
            configuration.listStates[list.id] = state
        }
        configuration.extraRunsOnEveryWebsite = true
        if self != .safariSilent { configuration.safariSwitchesSeenOn = Set(SafariSwitch.allCases) }
        return configuration
    }

    /// As if someone had turned it on a moment ago.
    private func turnSyncOn(in container: AppGroupContainer) {
        let state = #"{"isOn":true,"includesWebsites":true,"isJoining":true,"seen":{}}"#
        try? Data(state.utf8).write(to: container.baseURL.appending(path: "icloud.json"))
    }

    /// Written here and not by the store, which would answer only after the first screen has been drawn.
    private func save(_ configuration: AspisConfiguration, in container: AppGroupContainer) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        do {
            try container.ensureDirectoriesExist()
            try encoder.encode(configuration.derivedState).write(to: container.derivedStateFileURL)
            try encoder.encode(configuration).write(to: container.configurationFileURL)
        } catch {
            fatalError("The scenario could not be prepared: \(error)")
        }
    }
}

/// Answers with the short lists that come with the app.
private struct SimulatedServer: HTTPFetching {
    let isReachable: Bool
    let delay: Duration

    func fetch(url: URL, etag: String?, lastModified: String?, networks: AllowedNetworks) async throws -> HTTPFetchResult {
        try await Task.sleep(for: delay)
        guard isReachable else { throw HTTPClientError.transportFailure(URLError(.notConnectedToInternet).localizedDescription) }
        let list = FilterListCatalog.all.first { $0.urls.contains(url) }
        let text = list?.bundledFallbackName.flatMap(BundledStarterLists.load(named:)) ?? "! Title: Simulated\n||ads.example^\n"
        return HTTPFetchResult(statusCode: 200, data: Data(text.utf8))
    }
}

private actor SimulatedSafari: SafariBlockerCoordinating {
    private let store: AspisStore
    private let answers: Bool
    private var turnedOn: Set<SafariSwitch>
    private let delay: Duration

    init(store: AspisStore, answers: Bool, turnedOn: [SafariSwitch], delay: Duration) {
        self.store = store
        self.answers = answers
        self.turnedOn = Set(turnedOn)
        self.delay = delay
    }

    private func state(of safariSwitch: SafariSwitch) -> SlotExtensionState {
        guard answers else { return .unknown("Simulated: Safari does not answer.") }
        return turnedOn.contains(safariSwitch) ? .enabled : .disabled
    }

    func state(for slot: ContentBlockerSlot) async -> SlotExtensionState { state(of: SafariSwitch(slot)) }

    func allStates() async -> [ContentBlockerSlot: SlotExtensionState] {
        Dictionary(uniqueKeysWithValues: ContentBlockerSlot.allCases.map { ($0, state(of: SafariSwitch($0))) })
    }

    func webExtensionState() async -> SlotExtensionState { state(of: .extra) }

    func reload(slots: [ContentBlockerSlot]) async -> [ContentBlockerSlot: String] {
        try? await Task.sleep(for: delay)
        return slots.reduce(into: [:]) { if !turnedOn.contains(SafariSwitch($1)) { $0[$1] = "Simulated: the switch is off." } }
    }

    private func turnOn(_ switches: [SafariSwitch]) async -> Bool {
        turnedOn.formUnion(switches)
        if turnedOn.contains(.extra) {
            _ = try? await store.mutateConfiguration { $0.extraRunsOnEveryWebsite = true }
        }
        return true
    }

    @MainActor func openExtensionSettings(for slots: [ContentBlockerSlot]) async -> Bool {
        // Whoever opens them for every content blocker sees Aspis: Extra there too.
        await turnOn(slots.count == ContentBlockerSlot.allCases.count ? SafariSwitch.allCases : slots.map(SafariSwitch.init))
    }

    @MainActor func openWebExtensionSettings() async -> Bool { await turnOn([.extra]) }
}

private actor SimulatedDNSShield: DNSShieldCoordinating {
    private let store: AspisStore
    private let isSilent: Bool
    private var startedAt: Date?

    init(store: AspisStore, isSilent: Bool) {
        self.store = store
        self.isSilent = isSilent
        startedAt = isSilent ? .now : nil
    }

    func status() async -> DNSShieldStatus {
        startedAt == nil ? .disconnected : isSilent ? .notFiltering(.notAnswering) : .connected
    }

    /// It changes only when the app asks, and the app looks then.
    nonisolated func statusUpdates() -> AsyncStream<DNSShieldStatus> { AsyncStream { $0.finish() } }

    func start() async throws {
        try await Task.sleep(for: .milliseconds(800))
        startedAt = .now
    }

    func stop() async { startedAt = nil }
    func reloadRulesIfRunning() async {}
    func updateExtensionIfNeeded() async throws -> Bool { false }

    func fetchLiveSnapshot() async -> DNSShieldSnapshot? {
        guard let startedAt, !isSilent else { return nil }
        let configuration = await store.loadConfiguration()
        let names: [(String, DNSQueryLogEntry.Action)] = [
            ("www.example.com", .allowed), ("ads.example.net", .blocked), ("tracker.example.org", .blocked), ("api.example.com", .allowed),
        ]
        return DNSShieldSnapshot(
            startedAt: startedAt,
            totalQueries: 1_284,
            blockedQueries: 212,
            activeDomainCount: configuration.lastCompilationReport?.dnsDomainsExtracted ?? 0,
            upstreamName: configuration.dnsShieldSettings.primaryEndpoint.name,
            blocklistSHA256: configuration.dnsBlocklistHash ?? "",
            recentEntries: names.map { DNSQueryLogEntry(timestamp: startedAt, domain: $0.0, recordType: "A", action: $0.1, latencyMs: 14) }
        )
    }

    func clearLiveLog() async {}
}

/// Forgets everything when the app is closed.
private actor SimulatedCloud: SettingsCloud {
    private let isReachable: Bool
    private var hasOtherDevice: Bool
    private var place: [SyncedPart: CloudCopy]?

    init(isReachable: Bool, hasOtherDevice: Bool) {
        self.isReachable = isReachable
        self.hasOtherDevice = hasOtherDevice
    }

    func account() async throws -> String {
        try await Task.sleep(for: .milliseconds(400))
        guard isReachable else { throw SyncProblem.unreachable }
        if hasOtherDevice {
            hasOtherDevice = false
            try await syncOtherDevice()
        }
        return "simulated"
    }

    private func syncOtherDevice() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScenarioOtherDevice", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: folder)
        let store = AspisStore(container: AppGroupContainer(baseURL: folder))
        _ = try await store.mutateConfiguration {
            $0.interfaceSettings.theme = .bronze
            $0.allowlistedDomains = ["other-device.example"]
        }
        let sync = SettingsSync(store: store, cloud: self)
        try await sync.setOn(true)
        try await sync.setIncludesWebsites(true)
        try await sync.setIncludesTheme(true)
        try await sync.sync()
    }

    func load(_ parts: [SyncedPart]) -> [SyncedPart: CloudCopy]? { place?.filter { parts.contains($0.key) } }
    func createPlace() { place = [:] }
    func deleteEverything() { place = nil }

    func save(_ data: Data, as part: SyncedPart, replacing old: CloudCopy?) -> Bool {
        guard place?[part]?.version == old?.version else { return false }
        place?[part] = CloudCopy(data: data, version: Data(UUID().uuidString.utf8))
        return true
    }
}

/// On the Mac outside the App Store, it can also be installed.
@MainActor private var simulatedVersions: any NewVersionSource {
    #if os(macOS)
    if BuildFlavor.current == .personal { return SimulatedInstaller() }
    #endif
    return SimulatedVersions()
}

#if os(macOS)
/// Goes through every step and fails at the end, so that all of them can be seen.
@Observable
@MainActor
private final class SimulatedInstaller: NewVersionSource, NewVersionInstalling {
    private(set) var installation: NewVersionInstallation?
    @ObservationIgnored private var isCancelled = false

    func newest(now: Date) async throws -> NewVersion? { try await SimulatedVersions().newest(now: now) }

    func install() async {
        isCancelled = false
        for step in 0...20 {
            installation = .downloading(step == 0 ? nil : Double(step) / 20)
            try? await Task.sleep(for: .milliseconds(300))
            if isCancelled { return installation = nil }
        }
        installation = .preparing
        try? await Task.sleep(for: .seconds(3))
        installation = .reopening
        try? await Task.sleep(for: .seconds(3))
        installation = .failed("This is only a simulation.")
    }

    func cancel() { isCancelled = true }
}
#endif

private struct SimulatedVersions: NewVersionSource {
    func newest(now: Date) async throws -> NewVersion? {
        NewVersion(version: "99.0", page: URL(string: "https://apps.apple.com/")!)
    }
}

/// Always allowed, and shows nothing.
private struct SimulatedNotifier: Notifying {
    func requestPermission() async -> Bool { true }
    func show(title: String, text: String) async {}
    func remove() {}
}

/// Only the Mac has one.
private final class SimulatedLoginItem: LoginItemCoordinating {
    func currentStatus() -> LoginItemStatus { .notRegistered }
    func setEnabled(_ enabled: Bool) throws {}
    @MainActor func openSystemSettings() {}
}
#endif
