// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisEngine
import Foundation
import Observation

/// Does all work on the rules, whoever asks for it: the app, Siri and Shortcuts, or the system in the background.
///
/// There are two queues. A **build** brings what is on this device to Safari and the DNS Shield: it compiles if the rules do not
/// fit the settings and lets Safari load them. An **update** downloads lists and ends with a build. In each queue one job runs
/// at a time. Whoever asks meanwhile gets the next one, together with everybody else who asks until it starts. So a build always
/// begins after the change it was asked for, and a change of the settings never waits for a slow download.
@Observable
@MainActor
public final class RuleJobs {
    /// What a build came to.
    public struct Build: Sendable {
        /// Why the rules could not be compiled. The old ones still work then.
        public internal(set) var error: String?
        /// Content blockers for which Safari kept the old rules, for example because their switch is off.
        public internal(set) var refusedSlots: [ContentBlockerSlot] = []
        public internal(set) var report: CompilationReport?
    }

    /// What an update came to.
    public struct Update: Sendable {
        /// Why the lists could not even be looked at.
        public internal(set) var error: String?
        public internal(set) var failedLists = 0
        public internal(set) var updatedLists = 0
        /// Someone stopped it, or the system did. The lists that had arrived are in use.
        public internal(set) var isCancelled = false
        public internal(set) var build = Build()

        public var isComplete: Bool { error == nil && failedLists == 0 && !isCancelled && build.error == nil }
    }

    /// How far the download has come.
    public struct Progress: Equatable, Sendable {
        public internal(set) var finishedLists = 0
        public internal(set) var listCount = 0
        public internal(set) var pace = Pace.usual
    }

    public enum Pace: Sendable {
        /// Mostly it is over at once, and nothing needs to be said.
        case usual
        /// Long enough that someone may want to stop it.
        case long
        /// So long that someone may wonder what is going on.
        case slow
    }

    /// There from the start of a download until its end. The build after it does not count.
    public private(set) var download: Progress?
    public private(set) var isUpdating = false
    public private(set) var isBuilding = false
    public var isWorking: Bool { isUpdating || isBuilding }

    public enum Work: Sendable {
        /// Safari gets rules that are on this device already, for example after blocking was turned on.
        case loading
        /// Lists are looked for on the internet, and everything that follows from it.
        case updating
    }

    /// What goes on now, or was the last thing that did. It stays, because the shield says a moment later that it is done.
    public private(set) var latestWork = Work.loading

    /// Called after each build, before those who asked for it hear of it. For an app that shows the settings, which now name other rules.
    @ObservationIgnored public var didBuild: @MainActor () async -> Void = {}

    @ObservationIgnored private let store: any AspisStoring
    @ObservationIgnored private let updater: SmartListUpdater
    @ObservationIgnored private let safari: any SafariBlockerCoordinating
    @ObservationIgnored private let shieldControl: any DNSShieldCoordinating
    @ObservationIgnored private let paces: [(after: Duration, pace: Pace)]
    @ObservationIgnored private let builds = Queue<BuildOrder, Build>()
    @ObservationIgnored private let updates = Queue<ListUpdate, Update>()
    @ObservationIgnored private var running: (kind: ListUpdate, download: Task<[String: ListFetchOutcome], any Error>)?
    @ObservationIgnored private var isStoppedBySystem = false

    /// The rules are saved by then. An extension that does not answer must not hold up the next job.
    private static let handOverLimit = Duration.seconds(15)

    /// - Parameters:
    ///   - longAfter: When a download counts as long.
    ///   - slowAfter: When it counts as slow.
    public init(
        store: any AspisStoring,
        updater: SmartListUpdater,
        safari: any SafariBlockerCoordinating,
        shieldControl: any DNSShieldCoordinating,
        longAfter: Duration = .seconds(3),
        slowAfter: Duration = .seconds(10)
    ) {
        self.store = store
        self.updater = updater
        self.safari = safari
        self.shieldControl = shieldControl
        paces = [(longAfter, .long), (slowAfter, .slow)]
    }

    // MARK: - Asking for work

    /// Compiles if the rules do not fit the settings, and lets Safari load what it does not have yet. Returns when that is done,
    /// also if another build was running.
    /// - Parameters:
    ///   - fromScratch: Compiles and loads everything again, whether it fits or not.
    ///   - tellsExtensions: Tells Aspis: Extra and the DNS Shield also if no rule changed, because a setting of theirs did.
    @discardableResult
    public func build(fromScratch: Bool = false, tellsExtensions: Bool = false) async -> Build {
        await builds.run(BuildOrder(isFromScratch: fromScratch, tellsExtensions: tellsExtensions)) { await self.perform($0) }
    }

    /// Updates the lists and then the rules.
    @discardableResult
    public func update(_ kind: ListUpdate) async -> Update {
        latestWork = .updating // At once: the button someone just pressed says it.
        return await updates.run(kind) { await self.perform($0) }
    }

    /// Updates the lists that are due, unless an update is running already.
    public func updateIfDue() async -> Update? {
        guard !isUpdating, await updater.listsAreDue(), !isUpdating else { return nil }
        // The first download may use every connection, since the lists in the app are only a small start.
        let wasUpdatedBefore = await store.loadConfiguration().updatePolicy.lastSuccessfulSyncAt != nil
        return await update(wasUpdatedBefore ? .automatic : .missing)
    }

    /// Downloads the enabled lists that never were, or does what is due if there are none.
    public func updateMissing() async -> Update? {
        await updater.listsAreMissing() ? await update(.missing) : await updateIfDue()
    }

    /// Waits until nothing is left to do.
    public func waitUntilDone() async {
        while true {
            if let update = updates.last { _ = await update.value } else if let build = builds.last { _ = await build.value } else { return }
        }
    }

    // MARK: - Stopping

    /// For the person who does not want to wait. Lists that have arrived are used at once.
    public func cancelDownload() { running?.download.cancel() }

    /// For the system, which gives a background task little time: stops an update that nobody asked for. What has arrived is
    /// compiled when Aspis works the next time.
    public func stopAutomaticUpdate() {
        guard let running, running.kind <= .automatic else { return }
        isStoppedBySystem = true
        running.download.cancel()
    }

    // MARK: - The work

    private func perform(_ kind: ListUpdate) async -> Update {
        isUpdating = true
        defer { isUpdating = false }
        var result = Update()

        download = Progress()
        isStoppedBySystem = false
        let task = Task { [updater] in
            try await updater.download(kind) { finished, count in await self.show(finished: finished, of: count) }
        }
        running = (kind, task)
        let startedAt = ContinuousClock.now
        let clock = Task {
            for (after, pace) in paces {
                try await Task.sleep(until: startedAt + after)
                download?.pace = pace
            }
        }
        do {
            let outcomes = try await task.value
            result.failedLists = outcomes.values.count(where: \.isFailure)
            result.updatedLists = outcomes.values.count(where: \.isUpdate)
        } catch is CancellationError {
            result.isCancelled = true
        } catch {
            result.error = error.localizedDescription
        }
        clock.cancel()
        running = nil
        download = nil

        if result.error == nil, !isStoppedBySystem { result.build = await build() }
        return result
    }

    private func show(finished: Int, of count: Int) {
        download?.finishedLists = finished
        download?.listCount = count
    }

    private func perform(_ order: BuildOrder) async -> Build {
        isBuilding = true
        defer { isBuilding = false }
        if updates.last == nil { latestWork = .loading }
        var result = Build()
        do {
            let compiled = order.isFromScratch
                ? try await updater.compileLocal(forceReloadAll: true)
                : try await updater.compileIfNeeded()
            let latest = try await store.loadConfigurationStrictly()
            result.report = latest.lastCompilationReport
            let failures = await safari.reload(latest.slotsToReload(changed: compiled?.changedSlots ?? []), recordingIn: store)
            result.refusedSlots = ContentBlockerSlot.allCases.filter { failures[$0] != nil }
            if compiled != nil || order.tellsExtensions {
                await waiting(atMost: Self.handOverLimit) { [safari, shieldControl] in
                    await safari.notifyWebExtensionRulesChanged()
                    await shieldControl.reloadRulesIfRunning()
                }
            }
        } catch {
            result.error = error.localizedDescription
        }
        await didBuild()
        return result
    }

    private struct BuildOrder: Mergeable {
        var isFromScratch: Bool
        var tellsExtensions: Bool

        func merged(with other: BuildOrder) -> BuildOrder {
            BuildOrder(
                isFromScratch: isFromScratch || other.isFromScratch, tellsExtensions: tellsExtensions || other.tellsExtensions
            )
        }
    }
}

/// What an update of the filter lists looks for. Each does everything the ones before it do.
public enum ListUpdate: Int, Comparable, Sendable, Mergeable {
    /// Only small patches, for the half minute iOS gives an app in the background.
    case patchesOnly
    /// The lists that are due. Nobody asked for it, so it respects Low Data Mode and uses cellular data only if that is allowed.
    case automatic
    /// The lists that are missing or due, on any connection, for example because one was just turned on.
    case missing
    /// Asks about every list, also about those that were checked a moment ago. For updates someone asks for.
    case everyList
    /// Downloads every list in full, whatever this device has. It replaces damaged copies.
    case fromScratch

    public static func < (a: ListUpdate, b: ListUpdate) -> Bool { a.rawValue < b.rawValue }

    func merged(with other: ListUpdate) -> ListUpdate { max(self, other) }
}

protocol Mergeable: Sendable {
    /// One order that does what both ask for.
    func merged(with other: Self) -> Self
}

/// Runs one order at a time. The orders that come meanwhile are merged into one, and all who gave them get its result.
@MainActor
private final class Queue<Order: Mergeable, Result: Sendable> {
    private final class Turn {
        var order: Order
        var task: Task<Result, Never>?
        init(_ order: Order) { self.order = order }
    }

    /// The order that has not started yet.
    private var waiting: Turn?
    /// The last order, until it is done.
    private var newest: Turn?

    var last: Task<Result, Never>? { newest?.task }

    func run(_ order: Order, _ work: @escaping @MainActor (Order) async -> Result) async -> Result {
        if let waiting, let task = waiting.task {
            waiting.order = waiting.order.merged(with: order)
            return await task.value
        }
        let turn = Turn(order), before = last
        let task = Task {
            _ = await before?.value
            waiting = nil
            let result = await work(turn.order)
            if newest === turn { newest = nil }
            return result
        }
        turn.task = task
        waiting = turn
        newest = turn
        return await task.value
    }
}
