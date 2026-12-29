// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
#if os(iOS)
import BackgroundTasks
#endif

/// What iOS should run while Aspis is not open, and in how many seconds at the earliest. iOS decides when it really does.
struct BackgroundPlan: Equatable {
    /// Short: patches for the lists, and a look at Safari's switches.
    let refresh: TimeInterval?
    /// Long: whole lists and new rules.
    let processing: TimeInterval?

    /// - Parameters:
    ///   - checksSafari: Someone wants to hear when Safari turns a part of Aspis off, also without automatic updates.
    ///   - pauseEnd: In how many seconds the next pause of a website ends.
    init(_ policy: UpdatePolicy, checksSafari: Bool, pauseEnd: TimeInterval? = nil) {
        let often: TimeInterval = 6 * 3_600, refresh: TimeInterval?
        if policy.backgroundRefreshEnabled {
            refresh = min(policy.intervalSeconds, often)
            processing = policy.intervalSeconds
        } else {
            refresh = checksSafari ? often : nil
            processing = nil
        }
        self.refresh = [refresh, pauseEnd.map { max($0, 0) }].compactMap(\.self).min()
    }
}

/// Updates the lists while nobody uses Aspis, when the system thinks it is a good moment: `BGTaskScheduler` on iPhone and iPad,
/// `NSBackgroundActivityScheduler` on the Mac. On iPhone and iPad it is also the only chance to look at Safari's switches.
public final class BackgroundRefreshCoordinator: @unchecked Sendable {
    public static let refreshTaskIdentifier = "\(ContentBlockerSlot.appBundleIdentifier).refresh"
    public static let processingTaskIdentifier = "\(ContentBlockerSlot.appBundleIdentifier).compile"

    private let store: any AspisStoring
    private let jobs: RuleJobs
    /// Before each update, so that it builds the rules from the newest settings.
    private let willUpdate: @Sendable () async -> Void
    /// Whether to look at Safari's switches even if Aspis does not update by itself.
    private let checksSafari: @Sendable () async -> Bool
    /// On iOS each time it runs, after the update if there is one. On the Mac, Aspis looks all the time while it is open.
    private let checkSafari: @Sendable () async -> Void

    #if os(macOS)
    private let lock = NSLock()
    private var macActivityScheduler: NSBackgroundActivityScheduler?
    #endif

    public init(store: any AspisStoring, jobs: RuleJobs, willUpdate: @escaping @Sendable () async -> Void = {},
                checksSafari: @escaping @Sendable () async -> Bool = { false }, checkSafari: @escaping @Sendable () async -> Void = {}) {
        self.store = store
        self.jobs = jobs
        self.willUpdate = willUpdate
        self.checksSafari = checksSafari
        self.checkSafari = checkSafari
    }

    /// Call once during app launch to register background task handlers.
    public func registerHandlers() {
        #if os(iOS)
        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.refreshTaskIdentifier,
            using: nil
        ) { [weak self] task in
            guard let appRefreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self?.handleIOSBackgroundTask(appRefreshTask, isProcessing: false)
        }

        BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.processingTaskIdentifier,
            using: nil
        ) { [weak self] task in
            guard let processingTask = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            self?.handleIOSBackgroundTask(processingTask, isProcessing: true)
        }
        #endif
    }

    /// What is wanted after `willUpdate`, which may bring another choice from iCloud. iOS gives an update in the background
    /// half a minute, and iCloud may answer slowly.
    private func newestPolicy() async -> UpdatePolicy {
        await waiting(atMost: .seconds(8), for: willUpdate)
        return await store.loadConfiguration().updatePolicy
    }

    /// Schedules or cancels background refreshes according to the user's `UpdatePolicy`.
    /// - Parameters:
    ///   - checksSafari: Only for iOS, see `BackgroundPlan`.
    ///   - pauseEnd: The same.
    public func applyPolicy(_ policy: UpdatePolicy, checksSafari: Bool = false, pauseEnd: Date? = nil) {
        #if os(iOS)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshTaskIdentifier)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.processingTaskIdentifier)

        let plan = BackgroundPlan(policy, checksSafari: checksSafari, pauseEnd: pauseEnd?.timeIntervalSinceNow)
        if let refresh = plan.refresh {
            let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskIdentifier)
            request.earliestBeginDate = Date(timeIntervalSinceNow: refresh)
            try? BGTaskScheduler.shared.submit(request)
        }
        if let processing = plan.processing {
            let request = BGProcessingTaskRequest(identifier: Self.processingTaskIdentifier)
            request.earliestBeginDate = Date(timeIntervalSinceNow: processing)
            request.requiresNetworkConnectivity = true
            request.requiresExternalPower = false
            try? BGTaskScheduler.shared.submit(request)
        }
        #elseif os(macOS)
        let scheduler: NSBackgroundActivityScheduler? = lock.withLock {
            macActivityScheduler?.invalidate()
            macActivityScheduler = nil

            guard policy.backgroundRefreshEnabled else {
                return nil
            }

            let created = NSBackgroundActivityScheduler(identifier: Self.refreshTaskIdentifier)
            created.repeats = true
            created.interval = policy.intervalSeconds
            created.tolerance = min(policy.intervalSeconds * 0.25, 3_600)
            created.qualityOfService = .utility
            macActivityScheduler = created
            return created
        }

        guard let scheduler else { return }
        nonisolated(unsafe) let activity = scheduler // Only asked whether to wait.

        scheduler.schedule { [weak self] completion in
            guard let self else {
                completion(.finished)
                return
            }
            if activity.shouldDefer {
                completion(.deferred)
                return
            }
            Task {
                if activity.shouldDefer {
                    completion(.deferred)
                    return
                }
                let newest = await self.newestPolicy()
                defer { if !newest.hasSameSchedule(as: policy) { self.applyPolicy(newest) } }
                guard newest.backgroundRefreshEnabled else {
                    completion(.finished)
                    return
                }
                let update = await self.jobs.update(.automatic)
                if let error = update.error ?? update.build.error {
                    AspisLog.background.error("macOS background refresh deferred after error: \(error, privacy: .public)")
                } else {
                    AspisLog.background.info("macOS background refresh finished: updated=\(update.updatedLists, privacy: .public)")
                }
                let isDone = update.error == nil && update.build.error == nil && !update.isCancelled
                completion(isDone ? .finished : .deferred)
            }
        }
        #endif
    }

    #if os(iOS)
    private final class LockedBGTask: @unchecked Sendable {
        private let lock = NSLock()
        private var task: BGTask?

        init(_ task: BGTask) {
            self.task = task
        }

        /// Only the first call counts.
        func complete(success: Bool) {
            let running = lock.withLock {
                defer { task = nil }
                return task
            }
            running?.setTaskCompleted(success: success)
        }
    }

    private func handleIOSBackgroundTask(_ task: BGTask, isProcessing: Bool) {
        let lockedTask = LockedBGTask(task)
        Task {
            var isComplete = true
            if await newestPolicy().backgroundRefreshEnabled {
                let update = await jobs.update(isProcessing ? .automatic : .patchesOnly)
                if let error = update.error ?? update.build.error {
                    AspisLog.background.error("iOS background task failed: \(error, privacy: .public)")
                }
                isComplete = update.isComplete
            } else {
                await jobs.build() // A pause may be over.
            }
            await checkSafari()
            // Before the task ends, because iOS may stop the app right after.
            await scheduleNext()
            lockedTask.complete(success: isComplete)
        }

        task.expirationHandler = { [jobs] in
            Task {
                await jobs.stopAutomaticUpdate()
                await self.scheduleNext()
                lockedTask.complete(success: false)
            }
        }
    }

    private func scheduleNext() async {
        let settings = await store.loadConfiguration()
        applyPolicy(settings.updatePolicy, checksSafari: await checksSafari(), pauseEnd: settings.nextPauseEnd)
    }
    #endif
}
