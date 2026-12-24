// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
import Observation

/// The settings as the app shows them. It is the only place that changes them, so every page shows the same.
///
/// A change is visible at once and stored a moment later. Until then it stays on top of everything that is read, or a switch
/// that someone turned twice would jump back when the first change arrives.
@Observable
@MainActor
public final class LiveSettings {
    public typealias Change = @Sendable (inout AspisConfiguration) -> Void

    public private(set) var configuration: AspisConfiguration {
        didSet {
            if configuration.pendingRecovery != oldValue.pendingRecovery { showRecovery(configuration.pendingRecovery) }
            didChange()
        }
    }
    /// What went wrong and what is new, for the bottom of every page.
    public let messages = MessageBoard()
    /// For sync. Called often, also when only a date changed.
    @ObservationIgnored public var didChange: @MainActor () -> Void = {}
    /// Rules that were typed and not saved. They stay when someone leaves the page.
    public var rulesDraft: RulesDraft?

    public private(set) var earlierSettings: [EarlierSettings]

    @ObservationIgnored private let store: AspisStore
    @ObservationIgnored private let describe: (ConfigurationRecovery) -> String
    @ObservationIgnored private var unsaved: [(id: Int, change: Change)] = []
    @ObservationIgnored private var lastID = 0

    /// - Parameters:
    ///   - stored: What the first screen shows, before `load()`.
    ///   - describe: Says in words what was lost when the settings had to be repaired.
    public init(store: AspisStore, stored: AspisConfiguration?, describe: @escaping (ConfigurationRecovery) -> String) {
        self.store = store
        self.describe = describe
        configuration = stored ?? AspisConfiguration()
        earlierSettings = EarlierSettings.all(in: store.container)
        showRecovery(configuration.pendingRecovery)
    }

    // MARK: - Reading

    /// Reads what is stored. Throws when it cannot be read, and then nothing should be built from what is shown.
    public func load() async throws {
        show(try await store.loadConfigurationStrictly())
    }

    /// Reads what is stored after something else wrote it, such as an update.
    public func reload() async {
        show(await store.loadConfiguration())
        lookForEarlierSettings()
    }

    private func lookForEarlierSettings() {
        let found = EarlierSettings.all(in: store.container)
        if earlierSettings != found { earlierSettings = found }
    }

    private func show(_ stored: AspisConfiguration) {
        var latest = stored
        for (_, change) in unsaved { change(&latest) }
        if configuration != latest { configuration = latest }
    }

    // MARK: - Changing

    /// For switches: shows the change now, stores it, and then does what follows from it.
    public func set(_ change: @escaping Change, then: @escaping @MainActor () async -> Void = {}) {
        let id = begin(change)
        Task { if await finish(id, change) { await then() } }
    }

    /// Shows the change now and stores it. Returns `false` if that failed; the change is gone again and a message says why.
    @discardableResult
    public func save(_ change: @escaping Change) async -> Bool {
        await finish(begin(change), change)
    }

    private func begin(_ change: @escaping Change) -> Int {
        lastID += 1
        unsaved.append((lastID, change))
        change(&configuration)
        return lastID
    }

    private func finish(_ id: Int, _ change: Change) async -> Bool {
        do {
            let stored = try await store.mutateConfiguration { latest in
                change(&latest)
                return latest
            }
            unsaved.removeAll { $0.id == id }
            show(stored)
            return true
        } catch {
            unsaved.removeAll { $0.id == id }
            await reload()
            messages[.error] = error.localizedDescription
            return false
        }
    }

    /// Replaces the settings with those of a backup.
    public func restore(_ backup: Data) async throws {
        show(try await store.importBackup(backup))
        lookForEarlierSettings()
    }

    /// Sets the settings back to the defaults.
    public func reset(_ reset: SettingsReset) async throws {
        show(try await store.reset(reset))
        lookForEarlierSettings()
        rulesDraft = nil
    }

    // MARK: - Messages

    private func showRecovery(_ recovery: ConfigurationRecovery?) {
        messages[.repair] = recovery.map(describe)
    }

    /// The time of a message is over, or someone closes it.
    public func dismiss(_ kind: MessageBoard.Kind) {
        messages[kind] = nil
        if kind == .repair { set { $0.pendingRecovery = nil } }
    }
}

/// Rules that someone is typing. The picker in Safari and the rule helper may add rules meanwhile, and those belong to it too.
public struct RulesDraft: Equatable, Sendable {
    /// The saved rules when the typing began.
    let original: String
    let typed: String

    /// Nothing if the text is what is saved already.
    public init?(_ typed: String, saved: String) {
        guard typed != saved else { return nil }
        original = saved
        self.typed = typed
    }

    /// What was typed, followed by the rules that were saved since.
    public func text(saved: String) -> String {
        guard saved != original else { return typed }
        let known = Set(original.split(whereSeparator: \.isNewline))
        let added = saved.split(whereSeparator: \.isNewline).filter { !known.contains($0) }
        guard !added.isEmpty else { return typed }
        return (typed.isEmpty || typed.hasSuffix("\n") ? typed : typed + "\n") + added.joined(separator: "\n")
    }

    /// The text to save. The iPhone's keyboard makes typographic quotes, which mean nothing in a rule.
    public func rules(saved: String) -> String {
        text(saved: saved).replacing(/[“”„]/, with: "\"").replacing(/[‘’‚]/, with: "'")
    }
}
