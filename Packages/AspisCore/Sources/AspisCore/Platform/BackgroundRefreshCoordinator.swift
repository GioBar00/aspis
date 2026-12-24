// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
#if os(iOS)
import BackgroundTasks
#endif

/// Schedules smart, battery-friendly background filter list updates on iOS/iPadOS (`BGTaskScheduler`)
/// and macOS (`NSBackgroundActivityScheduler`).
public final class BackgroundRefreshCoordinator: @unchecked Sendable {
    public static let refreshTaskIdentifier = "\(ContentBlockerSlot.appBundleIdentifier).refresh"
    public static let processingTaskIdentifier = "\(ContentBlockerSlot.appBundleIdentifier).compile"

    private let store: any AspisStoring
    private let updater: SmartListUpdater
    private let safariCoordinator: any SafariBlockerCoordinating
    private let dnsTunnelCoordinator: any DNSTunnelCoordinating

    #if os(macOS)
    private let lock = NSLock()
    private var macActivityScheduler: NSBackgroundActivityScheduler?
    #endif

    public init(
        store: any AspisStoring = AspisStore(),
        updater: SmartListUpdater,
        safariCoordinator: any SafariBlockerCoordinating = SafariServicesBlockerCoordinator(),
        dnsTunnelCoordinator: any DNSTunnelCoordinating = LiveDNSTunnelCoordinator()
    ) {
        self.store = store
        self.updater = updater
        self.safariCoordinator = safariCoordinator
        self.dnsTunnelCoordinator = dnsTunnelCoordinator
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

    /// Schedules or cancels background refreshes according to the user's `UpdatePolicy`.
    public func applyPolicy(_ policy: UpdatePolicy) {
        #if os(iOS)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshTaskIdentifier)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.processingTaskIdentifier)

        guard policy.backgroundRefreshEnabled else { return }

        // BGAppRefreshTask: fast, low-bandwidth differential-only patch check
        let refreshRequest = BGAppRefreshTaskRequest(identifier: Self.refreshTaskIdentifier)
        refreshRequest.earliestBeginDate = Date(timeIntervalSinceNow: min(policy.intervalSeconds, 6 * 3_600))
        try? BGTaskScheduler.shared.submit(refreshRequest)

        // BGProcessingTask: full list sync + recompile when longer runtime budget is available
        let processingRequest = BGProcessingTaskRequest(identifier: Self.processingTaskIdentifier)
        processingRequest.earliestBeginDate = Date(timeIntervalSinceNow: policy.intervalSeconds)
        processingRequest.requiresNetworkConnectivity = true
        processingRequest.requiresExternalPower = false
        try? BGTaskScheduler.shared.submit(processingRequest)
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

        final class SchedulerBox: @unchecked Sendable {
            let scheduler: NSBackgroundActivityScheduler
            init(_ scheduler: NSBackgroundActivityScheduler) { self.scheduler = scheduler }
        }
        let schedulerBox = SchedulerBox(scheduler)

        scheduler.schedule { [weak self] completion in
            guard let self else {
                completion(.finished)
                return
            }
            if schedulerBox.scheduler.shouldDefer {
                completion(.deferred)
                return
            }
            Task {
                if schedulerBox.scheduler.shouldDefer {
                    completion(.deferred)
                    return
                }
                do {
                    let summary = try await self.refresh()
                    AspisLog.background.info("macOS background refresh finished: updated=\(summary.updatedCount, privacy: .public)")
                    completion(.finished)
                } catch is CancellationError {
                    completion(.deferred)
                } catch {
                    AspisLog.background.error("macOS background refresh deferred after error: \(error.localizedDescription, privacy: .public)")
                    completion(.deferred)
                }
            }
        }
        #endif
    }

    /// Updates the lists and hands new rules to Safari and to a running DNS Shield.
    private func refresh(differentialOnly: Bool = false) async throws -> SyncSummary {
        let summary = try await updater.syncAndCompile(isBackground: true, differentialOnly: differentialOnly)
        try Task.checkCancellation()

        let latest = await store.loadConfiguration()
        await safariCoordinator.reload(latest.slotsToReload(changed: summary.changedSlots), recordingIn: store)
        if summary.updatedCount > 0 || !summary.changedSlots.isEmpty {
            await dnsTunnelCoordinator.reloadRulesIfRunning()
        }
        return summary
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
        let work = Task {
            var succeeded = false
            do {
                succeeded = try await refresh(differentialOnly: !isProcessing).failedCount == 0
            } catch is CancellationError {
            } catch {
                AspisLog.background.error("iOS background task failed: \(error.localizedDescription, privacy: .public)")
            }
            // Re-schedule next run BEFORE completing the BGTask so iOS never suspends mid-reschedule
            await scheduleNext()
            lockedTask.complete(success: succeeded)
        }

        task.expirationHandler = {
            work.cancel()
            // Best-effort quick reschedule on expiration before completing
            Task {
                await self.scheduleNext()
                lockedTask.complete(success: false)
            }
        }
    }

    private func scheduleNext() async {
        let policy = await store.loadConfiguration().updatePolicy
        if policy.backgroundRefreshEnabled { applyPolicy(policy) }
    }
    #endif
}
