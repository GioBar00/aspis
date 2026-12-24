// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Keeps the settings of the user's devices the same through their own iCloud. Off until someone turns it on.
///
/// There is no server that merges, so each device does: it repeats its own changes since the last sync on the copy in iCloud,
/// saves that, and takes it over. For this it remembers how its settings looked after the last sync (`State.seen`).
public actor SettingsSync {
    public struct Status: Equatable, Sendable {
        public var isOn = false
        public var includesWebsites = false
        public var includesTheme = false
        public var lastSyncedAt: Date?

        public init() {}
    }

    private struct State: Codable {
        var isOn = false
        var includesWebsites = false
        /// Optional, because files from before do not have it.
        var includesTheme: Bool?
        var lastSyncedAt: Date?
        var account: String?
        /// Turned on, and not synced since. Only then a missing place in iCloud is made.
        var isJoining = false
        var seen: [String: SyncedValue] = [:]

        var status: Status {
            var status = Status()
            (status.isOn, status.includesWebsites, status.lastSyncedAt) = (isOn, includesWebsites, lastSyncedAt)
            status.includesTheme = includesTheme ?? false
            return status
        }

        var parts: [SyncedPart] {
            [.choices] + (includesWebsites ? [.websites] : []) + (includesTheme == true ? [.theme] : [])
        }
    }

    private let store: AspisStore
    private let cloud: any SettingsCloud
    private let copyInterval: TimeInterval
    private var state: State
    /// The last work that was asked for. Each waits for the one before.
    private var newest: Task<Bool, any Error>?

    /// - Parameter copyInterval: How old the last copy of the earlier settings has to be before a change from iCloud makes another.
    ///   Devices in use change something many times a day, and only a few copies are kept.
    public init(store: AspisStore, cloud: any SettingsCloud, copyInterval: TimeInterval = 24 * 60 * 60) {
        self.copyInterval = copyInterval
        self.store = store
        self.cloud = cloud
        let data = try? Data(contentsOf: Self.stateURL(in: store.container))
        state = data.flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? State()
    }

    // MARK: - Switches

    public var status: Status { state.status }

    /// At once, for the first screen.
    public nonisolated static func storedStatus(in container: AppGroupContainer) -> Status {
        let data = try? Data(contentsOf: stateURL(in: container))
        return data.flatMap { try? JSONDecoder().decode(State.self, from: $0) }?.status ?? Status()
    }

    public func setOn(_ isOn: Bool) throws {
        guard state.isOn != isOn else { return }
        state.isOn = isOn
        state.isJoining = isOn
        try saveState()
    }

    public func setIncludesWebsites(_ includes: Bool) throws {
        state.includesWebsites = includes
        try saveState()
    }

    public func setIncludesTheme(_ includes: Bool) throws {
        state.includesTheme = includes
        try saveState()
    }

    /// Deletes the copy in iCloud. The other devices turn sync off when they notice, and every device keeps its settings.
    public func deleteFromCloud() async throws {
        _ = try await inTurn { sync in
            try await sync.cloud.deleteEverything()
            try sync.leave()
            return false
        }
    }

    /// Turns sync off and forgets what this device had. iCloud and the other devices keep theirs, and if someone turns it on
    /// again, this device takes the settings from there like a new one.
    public func forget() async throws {
        state = State()
        try saveState()
        newest?.cancel()
        _ = try? await newest?.value
        state = State() // A sync that was already saving may have written into it.
        try saveState()
    }

    private func leave() throws {
        let before = state
        state = State()
        (state.includesWebsites, state.includesTheme) = (before.includesWebsites, before.includesTheme)
        try saveState()
    }

    // MARK: - Syncing

    /// Brings this device and iCloud to the same state. Does nothing while sync is off.
    /// - Returns: Whether the settings of this device changed. Then the rules have to be built again.
    @discardableResult
    public func sync() async throws -> Bool {
        try await inTurn { try await $0.syncOnce() }
    }

    /// After everything that was asked for before. Cancelling it cancels that too.
    private func inTurn(_ work: @escaping @Sendable (isolated SettingsSync) async throws -> Bool) async throws -> Bool {
        let before = newest
        let task = Task {
            await withTaskCancellationHandler { _ = try? await before?.value } onCancel: { before?.cancel() }
            try Task.checkCancellation()
            return try await work(self)
        }
        newest = task
        return try await task.value
    }

    private func syncOnce() async throws -> Bool {
        guard state.isOn else { return false }
        let account = try await cloud.account()
        if let known = state.account, known != account {
            guard state.isJoining else { return try turnOff() }
            state.seen = [:]
        }
        // Another device may save at the same moment. Then this one starts again from what that one saved.
        for _ in 0..<4 {
            let parts = state.parts
            var copies = try await cloud.load(parts)
            if copies == nil {
                guard state.isJoining else { return try turnOff() }
                try await cloud.createPlace()
                copies = [:]
            }
            let own = try await store.loadConfigurationStrictly()
            guard let merged = try await save(own, over: copies ?? [:], parts: parts) else { continue }
            guard state.isOn else { return false }
            let hasChanged = try await adopt(merged, madeFrom: own)

            for (part, value) in try readable(merged, in: own) { state.seen[part.rawValue] = value }
            state.account = account
            state.isJoining = false
            state.lastSyncedAt = .now
            try saveState()
            return hasChanged
        }
        throw SyncProblem.unreachable
    }

    private func turnOff() throws -> Bool {
        try leave()
        throw SyncProblem.turnedOff
    }

    /// Returns what is in iCloud now, or `nil` if another device was faster.
    private func save(
        _ own: AspisConfiguration, over copies: [SyncedPart: CloudCopy], parts: [SyncedPart]
    ) async throws -> [SyncedPart: SyncedValue]? {
        // Whoever joins with settings nobody touched takes those from iCloud, and brings along what differs from the defaults.
        let defaults = AspisConfiguration()
        var merged: [SyncedPart: SyncedValue] = [:]
        var changed: [SyncedPart] = []
        for part in parts {
            let value = part.value(of: own)
            guard let copy = copies[part] else {
                merged[part] = value
                changed.append(part)
                continue
            }
            guard let inCloud = try? SyncedPart.unpack(copy.data) else { throw SyncProblem.needsNewerVersion }
            let result = part.rebase(value, from: state.seen[part.rawValue] ?? part.value(of: defaults), onto: inCloud)
            merged[part] = result
            if result != inCloud { changed.append(part) }
        }
        _ = try readable(merged, in: own) // Before anything is saved.
        for part in changed {
            guard let value = merged[part] else { continue }
            guard try await cloud.save(SyncedPart.pack(value), as: part, replacing: copies[part]) else { return nil }
        }
        return merged
    }

    /// The same parts as this version of Aspis understands them, to compare the settings with next time.
    private func readable(
        _ parts: [SyncedPart: SyncedValue], in configuration: AspisConfiguration
    ) throws -> [SyncedPart: SyncedValue] {
        do {
            let adopted = try SyncedPart.adopt(parts, in: configuration)
            return Dictionary(uniqueKeysWithValues: parts.keys.map { ($0, $0.value(of: adopted)) })
        } catch is AspisStoreError {
            throw SyncProblem.tooLarge // Together, the devices have more than one may have.
        } catch {
            throw SyncProblem.needsNewerVersion
        }
    }

    /// - Parameter own: The settings `parts` was made from. What was changed since then stays.
    private func adopt(_ parts: [SyncedPart: SyncedValue], madeFrom own: AspisConfiguration) async throws -> Bool {
        let container = store.container
        let age = EarlierSettings.all(in: container).first.map { -$0.date.timeIntervalSinceNow }
        let keepsCopy = state.isJoining || age.map { $0 >= copyInterval } ?? true
        return try await store.mutateConfiguration { current in
            let before = current
            let latest = Dictionary(uniqueKeysWithValues: parts.map { part, value in
                (part, part.rebase(part.value(of: before), from: part.value(of: own), onto: value))
            })
            let after = try SyncedPart.adopt(latest, in: before)
            guard after != before else { return false }
            if keepsCopy { try EarlierSettings.keep(before, in: container) }
            current = after
            return true
        }
    }

    private static func stateURL(in container: AppGroupContainer) -> URL {
        container.baseURL.appendingPathComponent("icloud.json", isDirectory: false)
    }

    private func saveState() throws {
        try store.container.ensureDirectoriesExist()
        try JSONEncoder().encode(state).write(to: Self.stateURL(in: store.container), options: .atomic)
    }
}
