// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation
import Observation

/// What the app wants from the rules: it asks `RuleJobs` for the work, and says what came of it.
@Observable
@MainActor
final class RuleService {
    /// Whether the last update someone asked for failed and none has worked since.
    private(set) var lastUpdateFailed = false

    var isWorking: Bool { jobs.isWorking }
    var isUpdating: Bool { jobs.isUpdating }
    var isBuilding: Bool { jobs.isBuilding }
    var latestWork: RuleJobs.Work { jobs.latestWork }
    /// The download that goes on, if any.
    var download: RuleJobs.Progress? { jobs.download }

    @ObservationIgnored private let jobs: RuleJobs
    @ObservationIgnored private let settings: LiveSettings
    @ObservationIgnored private let safari: SafariService
    /// What to look at again after an update.
    @ObservationIgnored var didUpdate: @MainActor () async -> Void = {}

    init(jobs: RuleJobs, settings: LiveSettings, safari: SafariService) {
        self.jobs = jobs
        self.settings = settings
        self.safari = safari
        jobs.didBuild = { [settings] in await settings.reload() }
    }

    // MARK: - Changes that need new rules

    /// Stores a change and builds the rules with it. Returns when Safari has them, with what went wrong.
    @discardableResult
    func change(_ change: @escaping LiveSettings.Change) async -> String? {
        await settings.save(change) ? await build(tellsExtensions: true) : settings.messages[.error]
    }

    /// For switches: moves at once, and the rules follow.
    func set(_ change: @escaping LiveSettings.Change) {
        settings.set(change) { await self.build(tellsExtensions: true) }
    }

    /// Leaves out a part of Aspis on one website, or lets it work there again.
    func set(_ part: WebsitePart, isOn: Bool, on website: String) { set { $0.set(part, isOn: isOn, on: website) } }

    /// The same for a switch of filter lists. A list turned on for the first time still has to be downloaded.
    func setLists(isOn: Bool, _ change: @escaping LiveSettings.Change) {
        settings.set(change) {
            await self.build(tellsExtensions: true)
            if isOn { await self.update(.missing) }
        }
    }

    // MARK: - Building

    /// The same without being asked: when Aspis starts or comes back, and after blocking was switched.
    func catchUp() async {
        let backgroundTime = BackgroundTime(for: "Build rules")
        defer { backgroundTime.end() }
        if let problem = await problem(with: jobs.build()) { settings.messages[.error] = problem }
    }

    /// Brings Safari and the DNS Shield what fits the settings now, and does nothing if they have it. Returns what went wrong; a
    /// message says it too.
    /// - Parameters:
    ///   - fromScratch: Compiles and loads everything again.
    ///   - tellsExtensions: Also if no rule changed, because a setting of theirs did.
    @discardableResult
    func build(fromScratch: Bool = false, tellsExtensions: Bool = false) async -> String? {
        let backgroundTime = BackgroundTime(for: "Build rules")
        defer { backgroundTime.end() }
        settings.messages[.error] = nil
        let build = await jobs.build(fromScratch: fromScratch, tellsExtensions: tellsExtensions)
        let problem = await problem(with: build)
        if let problem {
            settings.messages[.error] = problem
        } else if fromScratch, let report = build.report {
            showDetail(.updateDone(report.totalNativeRules))
        }
        return problem
    }

    private func problem(with build: RuleJobs.Build) async -> String? {
        if let error = build.error { return error }
        // Safari does not load rules for a switch that is off, which the home screen already shows.
        guard !build.refusedSlots.isEmpty else { return nil }
        await safari.checkSwitches()
        return build.refusedSlots.contains { safari.monitor.switches?.states[SafariSwitch($0)] == .enabled }
            ? String(localized: .safariKeptOldRules) : nil
    }

    // MARK: - Updating

    /// Updates the lists that are due, so opening the app is enough to be up to date.
    func updateIfDue() async {
        guard let update = await jobs.updateIfDue() else { return }
        await finish(update, isAskedFor: false)
    }

    /// After other settings took the place of the old ones, which may name lists that are not here yet. Someone wants those, so
    /// they come even if Aspis does not update by itself.
    func getMissingLists() async {
        guard let update = await jobs.updateMissing() else { return }
        await finish(update, isAskedFor: false)
    }

    /// The update someone asked for, on the home screen or with Siri and Shortcuts. It asks the servers even if the lists
    /// were checked a moment ago. If another one is running, this one comes after it.
    @discardableResult
    func updateNow() async -> Outcome {
        let outcome = await update(.everyList)
        if case .failed = outcome { lastUpdateFailed = true }
        return outcome
    }

    enum Outcome: Equatable {
        case done
        /// - Parameter problem: What went wrong, unless it was only that some lists did not come.
        case failed(problem: String?)
        case cancelled
    }

    @discardableResult
    func update(_ kind: ListUpdate) async -> Outcome {
        let backgroundTime = BackgroundTime(for: "Update filter lists")
        defer { backgroundTime.end() }
        settings.messages[.error] = nil
        settings.messages[.status] = kind == .fromScratch ? String(localized: .updateDownloading) : nil
        return await finish(await jobs.update(kind), isAskedFor: true)
    }

    @discardableResult
    private func finish(_ update: RuleJobs.Update, isAskedFor: Bool) async -> Outcome {
        let problem = if let error = update.error { error } else { await problem(with: update.build) }
        settings.messages[.error] = problem
        await safari.checkSwitches()
        await didUpdate()

        if isAskedFor { settings.messages[.status] = nil }
        if update.isCancelled, problem == nil { return .cancelled }
        guard update.isComplete, problem == nil else {
            if problem == nil, isAskedFor {
                // Only Advanced Mode knows filter lists.
                let isAdvanced = settings.configuration.interfaceSettings.isAdvanced
                settings.messages[.status] = String(localized: isAdvanced ? .updateFailedLists(update.failedLists) : .updateFailedRules)
            }
            return .failed(problem: problem)
        }
        lastUpdateFailed = false
        if isAskedFor, let report = update.build.report { showDetail(.updateDone(report.totalNativeRules)) }
        return .done
    }

    /// Stops the download. What has arrived is used.
    func cancelDownload() { jobs.cancelDownload() }

    func waitUntilDone() async { await jobs.waitUntilDone() }

    /// Shows what happens behind the scenes. In standard mode the home screen says enough.
    private func showDetail(_ message: LocalizedStringResource) {
        if settings.configuration.interfaceSettings.isAdvanced { settings.messages[.status] = String(localized: message) }
    }
}
