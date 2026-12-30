// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import AspisDNS
import AspisEngine
import AspisModel
import Foundation
import Observation

/// Everything the app works with, once for all its windows, Siri and Shortcuts. The view models take from it what their page
/// needs; the pages themselves never talk to it.
@MainActor
final class AppServices {
    static let shared = AppServices(.current)

    let features = BuildFeature.included
    let memory: UserDefaults
    /// Without the shared folder, as in a build without signature, Safari gets nothing.
    let hasSharedFolder: Bool
    let settings: LiveSettings
    let safari: SafariService
    let rules: RuleService
    let dnsShield: DNSShieldService
    let ruleHelper: RuleHelperService
    let sync: SyncService
    let notice: ProtectionNoticeService
    let newVersions: NewVersionService
    /// The domains the network gives its devices.
    private let networkDomains: @Sendable () -> [String]
    private let languages: @Sendable () -> [String]
    #if os(macOS)
    let loginItem: LoginItemService
    #endif

    private let store: AspisStore
    private let notifier: any Notifying
    private let background: BackgroundRefreshCoordinator
    private let pauseClock: PauseClock
    private var didStart = false
    private var isSwitchingBlocking = false
    /// Counted up each time a new choice is stored.
    private var blockingChanges = 0

    /// The domains of this network that the DNS Shield would ask a public server for. Names such as `router.lan` always stay here.
    func unknownNetworkDomains() -> [String] {
        let known = DNSNames(settings.configuration.dnsShieldSettings.networkDNSDomains)
        return networkDomains().compactMap(DNSShieldService.domain).filter { !known.covers($0) && SplitDNSPolicy.route(for: $0) == .publicName }
    }

    init(_ dependencies: AppDependencies) {
        store = dependencies.store
        memory = dependencies.memory
        notifier = dependencies.notifier
        networkDomains = dependencies.networkDomains
        languages = dependencies.languages
        hasSharedFolder = !store.container.isUsingFallbackStorage
        let jobs = RuleJobs(
            store: store, updater: SmartListUpdater(store: store, httpClient: dependencies.http),
            safari: dependencies.safari, shieldControl: dependencies.shieldControl
        )
        let settingsSync = SettingsSync(store: store, cloud: dependencies.cloud)
        let canSync = features.contains(.iCloudSync) && hasSharedFolder
        // `start()` loads them properly, but only after the first screen is drawn.
        settings = LiveSettings(store: store, stored: store.configurationForFirstScreen()) { recovery in
            let lost = recovery.lostItems.map(\.localizedName).formatted(.list(type: .and))
            return lost.isEmpty ? String(localized: .repairComplete) : String(localized: .repairPartial(lost))
        }
        safari = SafariService(settings: settings, coordinator: dependencies.safari, memory: memory)
        notice = ProtectionNoticeService(safari: safari, settings: settings, notifier: notifier, memory: memory)
        newVersions = NewVersionService(source: dependencies.newVersions, settings: settings, memory: memory)
        safari.didCheck = { [notice] in notice.look() }
        background = BackgroundRefreshCoordinator(
            store: store, jobs: jobs,
            willUpdate: { if canSync { _ = try? await settingsSync.sync() } },
            checksSafari: { [notice] in await notice.isOn },
            checkSafari: { [safari, notice] in
                await safari.checkSwitches()
                await notice.finish()
            }
        )
        rules = RuleService(jobs: jobs, settings: settings, safari: safari)
        pauseClock = PauseClock(settings: settings) { [rules] in await rules.catchUp() }
        dnsShield = DNSShieldService(
            settings: settings, rules: rules, isIncluded: features.contains(.dnsShield), dependencies: dependencies
        )
        ruleHelper = RuleHelperService(settings: settings, rules: rules)
        #if os(macOS)
        loginItem = LoginItemService(settings: settings, coordinator: dependencies.loginItem)
        #endif
        sync = SyncService(sync: settingsSync, settings: settings, container: store.container, isAvailable: canSync)
        sync.didReceive = { [weak self] in await self?.takeOverSettings() }
        rules.didUpdate = { [dnsShield] in await dnsShield.refresh() }
        #if os(iOS)
        // Its look at Safari and the end of a pause are planned with the updates.
        notice.didSwitch = { [weak self] in self?.applyUpdatePolicy() }
        pauseClock.didMove = { [weak self] in self?.applyUpdatePolicy() }
        #endif
    }

    /// Once, before the app has finished launching.
    static func registerWithSystem() {
        shared.background.registerHandlers()
        (shared.notifier as? SystemNotifier)?.listenForClicks()
    }

    func applyUpdatePolicy() {
        background.applyPolicy(settings.configuration.updatePolicy, checksSafari: notice.isOn, pauseEnd: settings.configuration.nextPauseEnd)
    }

    // MARK: - Launch and coming back

    func start() async {
        guard !didStart else { return }
        didStart = true

        do {
            try await settings.load()
            settings.messages[.error] = nil
        } catch {
            // Unreadable for now, for example before the first unlock. Building or scheduling from
            // defaults would be wrong, so leave everything alone until the app is next activated.
            settings.messages[.error] = error.localizedDescription
            didStart = false
            return
        }
        // Not waited for: compiling can take a while, and someone may be looking at the switches.
        Task {
            await safari.keepSwitchesOfOlderVersion()
            await safari.checkSwitches()
        }
        #if os(macOS)
        safari.watchSwitchesForMenuBar()
        await matchSystemToTheme() // The Dock starts with the app's own icon each time, and menus with teal.
        #endif
        applyUpdatePolicy()
        let languages = languages()
        if !settings.configuration.newLanguages(in: languages).isEmpty { await settings.save { $0.addLists(forLanguages: languages) } }
        await rules.catchUp()
        pauseClock.start()
        await refreshSystemStates()
        dnsShield.observeStatus()
        Task { [weak self] in
            for await _ in SettingsNotice.changed.arrivals() { await self?.comeBack() }
        }
        // These can take a while, so the launch does not wait for them.
        Task { await dnsShield.updateExtensionIfNeeded() }
        Task { await rules.updateIfDue() }
        Task { await sync.catchUp() }
        Task { await removeLeftovers() }
        Task { await newVersions.look() }
    }

    /// The app comes to the front: what changed in Safari's popup, in the background or in the system meanwhile is read again.
    /// The pages that show Safari's switches ask for them themselves (`SafariService.watchSwitches`).
    func comeBack() async {
        settings.messages.forgetOldNews()
        await start() // Does nothing unless the settings could not be read at launch.
        do {
            try await settings.load()
        } catch {
            settings.messages[.error] = error.localizedDescription
            return
        }
        await refreshSystemStates()
        await matchSystemToTheme()
        // A change made while the app was away (in the popup of Aspis: Extra) or cut off when it was closed.
        await rules.catchUp()
        Task { await rules.updateIfDue() }
        Task { await sync.catchUp() }
        Task { await newVersions.look() }
        if !isSwitchingBlocking { await dnsShield.followBlocking() }
    }

    /// Deletes files that nothing uses any more.
    /// Returns `false` if it could not be saved; a message says why.
    func addList(from file: FileList, as name: String, slot: ContentBlockerSlot) async -> Bool {
        do {
            return await settings.save(try await store.keep(file, as: name, slot: slot))
        } catch {
            settings.messages[.error] = error.localizedDescription
            return false
        }
    }

    func removeLeftovers() async { _ = try? await store.removeLeftovers() }

    func refreshSystemStates() async {
        ruleHelper.refresh()
        #if os(macOS)
        loginItem.refresh()
        #endif
        await dnsShield.refresh()
    }

    // MARK: - What concerns several of them

    /// The switch for all blocking. The rules stay as they are, and Safari gets none of them while it is off. The add-ons go on.
    func setBlocking(_ isOn: Bool) {
        settings.set { $0.isBlockingOn = isOn } then: { await self.applyBlocking() }
    }

    /// The same for Siri and Shortcuts, which wait until it is done. Returns what went wrong.
    func switchBlocking(to isOn: Bool) async -> String? {
        guard settings.configuration.isBlockingOn != isOn else { return nil }
        settings.messages[.error] = nil
        if await settings.save({ $0.isBlockingOn = isOn }) { await applyBlocking() }
        return settings.messages[.error]
    }

    private func applyBlocking() async {
        blockingChanges += 1
        guard !isSwitchingBlocking else { return } // The loop below goes on until it has done the last change.
        isSwitchingBlocking = true
        defer { isSwitchingBlocking = false }
        let backgroundTime = BackgroundTime(for: "Switch blocking")
        defer { backgroundTime.end() }
        var applied: Int
        repeat {
            applied = blockingChanges
            await safari.notifyExtra()
            await rules.catchUp()
            await dnsShield.followBlocking()
        } while applied != blockingChanges
    }

    func setInterface(_ change: @escaping @Sendable (inout InterfaceSettings) -> Void) {
        settings.set { change(&$0.interfaceSettings) } then: {
            await self.matchSystemToTheme()
            await self.safari.notifyExtra() // Its popup follows the theme and the mode.
        }
    }

    /// What the system draws: the app's icon, and on the Mac the colour of menus.
    private func matchSystemToTheme() async {
        #if os(macOS)
        AppKitTheme.show(settings.configuration.interfaceSettings.theme)
        #endif
        do {
            try await AppIcon.show(settings.configuration.interfaceSettings.theme)
        } catch {
            settings.messages[.error] = error.localizedDescription
        }
    }

    func restoreBackup(_ data: Data) async throws {
        try await settings.restore(data)
        await useNewSettings()
        await dnsShield.stopIfUnwanted()
    }

    /// Back to the defaults. For everything, sync goes off here first, or the other devices would lose their settings too.
    func reset(_ reset: SettingsReset) async throws {
        if reset == .everything {
            try await sync.forget()
            notice.setOn(false)
        }
        try await settings.reset(reset)
        await useNewSettings()
        await dnsShield.stopIfUnwanted()
    }

    /// They came from another device and are stored already. Whether the DNS Shield is on belongs to each device, so it stays.
    private func takeOverSettings() async {
        await settings.reload()
        await useNewSettings()
    }

    private func useNewSettings() async {
        applyUpdatePolicy()
        await matchSystemToTheme()
        await rules.build(tellsExtensions: true)
        Task { await rules.getMissingLists() } // Not waited for: a download can take long.
    }

    /// The link without tracking codes.
    func cleaned(_ link: URL) async -> URL { await LinkCleaner(store: store).clean(link) }

    /// Runs a change for Siri or Shortcuts, where nobody sees the app's messages: returns when Safari has the new
    /// rules, and throws what went wrong.
    /// - Parameter change: Returns what went wrong, or nothing.
    func runForShortcut(_ change: () async -> String?) async throws {
        await start()
        await rules.waitUntilDone()
        try await settings.load()
        await safari.checkSwitches()
        await refreshSystemStates()
        if let problem = await change() { throw ShortcutError(message: problem) }
    }
}

private extension ConfigurationRecovery.LostItem {
    var localizedName: String {
        switch self {
        case .everything: String(localized: .repairLostEverything)
        case .filterLists: String(localized: .repairLostLists)
        case .subscriptions: String(localized: .repairLostSubscriptions)
        case .customRules: String(localized: .repairLostRules)
        case .allowlist: String(localized: .repairLostWebsites)
        case .settings: String(localized: .repairLostPreferences)
        }
    }
}
