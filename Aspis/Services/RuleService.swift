// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation
import Observation

/// Downloads the filter lists, compiles the rules and hands them to Safari and the DNS Shield.
@Observable
@MainActor
final class RuleService {
    private(set) var isSyncing = false
    private(set) var isCompiling = false
    /// Whether the last update someone asked for failed and none has worked since.
    private(set) var lastUpdateFailed = false

    var isWorking: Bool { isSyncing || isCompiling }

    @ObservationIgnored private let settings: LiveSettings
    @ObservationIgnored private let updater: SmartListUpdater
    @ObservationIgnored private let safari: SafariService
    @ObservationIgnored private let dnsTunnel: any DNSTunnelCoordinating
    /// What to look at again after an update.
    @ObservationIgnored var didSync: @MainActor () async -> Void = {}
    @ObservationIgnored private var needsAnotherSync = false
    @ObservationIgnored private var needsRecompile = false
    @ObservationIgnored private var pendingForceReloadAll = false

    init(settings: LiveSettings, updater: SmartListUpdater, safari: SafariService, dnsTunnel: any DNSTunnelCoordinating) {
        self.settings = settings
        self.updater = updater
        self.safari = safari
        self.dnsTunnel = dnsTunnel
    }

    // MARK: - Changes that need new rules

    /// Stores a change and compiles the rules with it. Returns when Safari has them.
    func change(_ change: @escaping LiveSettings.Change) async {
        if await settings.save(change) { await compile() }
    }

    /// For switches: moves at once, and the rules follow.
    func set(_ change: @escaping LiveSettings.Change) {
        settings.set(change) { await self.compile() }
    }

    /// The same for a switch of filter lists. A list turned on for the first time still has to be downloaded.
    func setLists(isOn: Bool, _ change: @escaping LiveSettings.Change) {
        settings.set(change) {
            await self.compile()
            if isOn { await self.sync() }
        }
    }

    // MARK: - Updating

    /// Updates the lists that are due, so opening the app is enough to be up to date. The first download
    /// happens on any connection, since the lists in the app are only a small start.
    func updateIfDue() async {
        guard !isSyncing, await updater.listsAreDue() else { return }
        await sync(isAutomatic: settings.configuration.updatePolicy.lastSuccessfulSyncAt != nil)
    }

    /// The update someone asked for, on the home screen or with Siri and Shortcuts. It asks the servers even if the lists
    /// were checked a moment ago. Returns whether every list is up to date and Safari took the rules.
    func updateNow() async -> Bool {
        // The result should be about this update, not one that was already running.
        while isWorking { try? await Task.sleep(for: .milliseconds(100)) }
        let isUpToDate = await sync(checksEveryList: true)
        lastUpdateFailed = !isUpToDate || settings.messages[.error] != nil
        // A switch used meanwhile starts more work. The update is over when that is done too.
        while isWorking || needsAnotherSync { try? await Task.sleep(for: .milliseconds(100)) }
        if settings.messages[.error] != nil { lastUpdateFailed = true }
        return !lastUpdateFailed
    }

    func waitUntilDone() async throws {
        while isWorking { try await Task.sleep(for: .milliseconds(100)) }
    }

    /// Returns whether every list is up to date now.
    /// - Parameter forceNetworkCheck: Downloads every list, also those that are fresh.
    @discardableResult
    func sync(forceNetworkCheck: Bool = false, checksEveryList: Bool = false, isAutomatic: Bool = false) async -> Bool {
        guard !isSyncing else {
            // Something changed meanwhile, for example a list that was just added: look again afterwards.
            needsAnotherSync = true
            return false
        }
        isSyncing = true
        defer {
            isSyncing = false
            if needsAnotherSync {
                Task {
                    needsAnotherSync = false
                    await sync()
                }
            }
        }
        let backgroundTime = BackgroundTime(for: "Update filter lists")
        defer {
            backgroundTime.end()
            progress?.cancel()
        }
        settings.messages[.error] = nil
        didShowProgress = false
        showProgress(forceNetworkCheck ? .updateDownloading : .updateLooking)

        do {
            let summary = try await updater.syncAndCompile(
                forceNetworkCheck: forceNetworkCheck,
                checksEveryList: checksEveryList,
                isBackground: isAutomatic
            )
            await settings.reload()

            let slotsToReload = settings.configuration.slotsToReload(changed: summary.changedSlots)
            if !slotsToReload.isEmpty {
                showProgress(.updateSafariLoading)
                await safari.reload(slotsToReload)
            }

            progress?.cancel()
            if summary.failedCount > 0, !isAutomatic {
                settings.messages[.status] = String(localized: .updateFailedLists(summary.failedCount))
            } else if settings.messages[.error] != nil {
                settings.messages[.status] = nil // "Up to date" would contradict what Safari could not load.
            } else {
                showDetail(.updateDone(summary.compilationReport.totalNativeRules))
            }
            await handOverToExtensions()
            await safari.checkSwitches()
            await waiting(atMost: Self.handOverLimit) { [didSync] in await didSync() }
            if summary.failedCount == 0 { lastUpdateFailed = false }
            return summary.failedCount == 0
        } catch {
            settings.messages[.error] = error.localizedDescription
            settings.messages[.status] = nil
            return false
        }
    }

    // MARK: - Compiling

    /// Compiles what is on this device if Safari's rules do not fit the settings: at the first launch, after an app update with
    /// another compiler, or when a change was cut off. Returns `false` if that failed.
    func compileIfNeeded() async -> Bool {
        do {
            return try await updater.needsLocalCompile() ? await compile() : true
        } catch {
            settings.messages[.error] = error.localizedDescription
            return false
        }
    }

    /// One compile at a time. A change that comes meanwhile is compiled right after it.
    /// Returns `false` if the rules could not be compiled; a message then says why.
    @discardableResult
    func compile(forceReloadAll: Bool = false) async -> Bool {
        if isCompiling {
            needsRecompile = true
            pendingForceReloadAll = pendingForceReloadAll || forceReloadAll
            return true
        }

        isCompiling = true
        let backgroundTime = BackgroundTime(for: "Compile rules")
        defer { backgroundTime.end() }
        settings.messages[.error] = nil
        pendingForceReloadAll = forceReloadAll
        defer {
            isCompiling = false
            needsRecompile = false
            pendingForceReloadAll = false
        }

        repeat {
            let reloadsAll = pendingForceReloadAll
            needsRecompile = false
            pendingForceReloadAll = false
            do {
                let result = try await updater.compileLocal(forceReloadAll: reloadsAll)
                await settings.reload()
                await safari.reload(settings.configuration.slotsToReload(changed: result.changedSlots))
                showDetail(.updateDone(result.report.totalNativeRules))
                await handOverToExtensions()
            } catch {
                settings.messages[.error] = error.localizedDescription
                return false
            }
        } while needsRecompile
        return true
    }

    private func handOverToExtensions() async {
        await waiting(atMost: Self.handOverLimit) { [safari, dnsTunnel] in
            await safari.notifyExtra()
            await dnsTunnel.reloadRulesIfRunning()
        }
    }

    /// The rules are saved by then. An extension that does not answer must not keep the update running.
    private static let handOverLimit = Duration.seconds(15)

    @ObservationIgnored private var progress: Task<Void, Never>?
    @ObservationIgnored private var didShowProgress = false

    /// The same for a step that may be over at once, which would only flash. Someone who closed it does not want to see the
    /// next step either, only the result.
    private func showProgress(_ message: LocalizedStringResource) {
        progress?.cancel()
        progress = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, !(didShowProgress && settings.messages[.status] == nil) else { return }
            showDetail(message)
            didShowProgress = true
        }
    }

    /// Shows what happens behind the scenes. In standard mode the home screen's "Updating…" is enough.
    private func showDetail(_ message: LocalizedStringResource) {
        if settings.configuration.interfaceSettings.isAdvanced { settings.messages[.status] = String(localized: message) }
    }
}
