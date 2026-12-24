// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisDNS
import Foundation
import OSLog
import SafariServices

public enum SlotExtensionState: Equatable, Sendable {
    case enabled
    case disabled
    case unknown(String)

    public var isEnabled: Bool {
        self == .enabled
    }

    init(isEnabled: Bool?, error: (any Error)?) {
        if let error {
            self = .unknown(error.localizedDescription)
        } else if let isEnabled {
            self = isEnabled ? .enabled : .disabled
        } else {
            self = .unknown("No state returned by Safari.")
        }
    }
}

public protocol SafariBlockerCoordinating: Sendable {
    func state(for slot: ContentBlockerSlot) async -> SlotExtensionState
    func allStates() async -> [ContentBlockerSlot: SlotExtensionState]
    func webExtensionState() async -> SlotExtensionState
    /// Whether an app may ask about `Aspis: Extra` here. Not before iOS 26.2.
    var canAskAboutWebExtension: Bool { get }
    func reload(slots: [ContentBlockerSlot]) async -> [ContentBlockerSlot: String]
    @MainActor func openExtensionSettings(for slots: [ContentBlockerSlot]) async -> Bool
    @MainActor func openWebExtensionSettings() async -> Bool
    /// Tells a running `Aspis: Extra` that new rules were compiled, so it syncs before its next check.
    func notifyWebExtensionRulesChanged() async
}

public extension SafariBlockerCoordinating {
    var canAskAboutWebExtension: Bool { true }

    func notifyWebExtensionRulesChanged() async {}

    /// Everything Safari says about Aspis's switches.
    func switches() async -> SafariSwitches {
        async let blockers = allStates()
        async let extra = canAskAboutWebExtension ? webExtensionState() : nil
        var states: [SafariSwitch: SlotExtensionState] = [:]
        for (slot, state) in await blockers { states[SafariSwitch(slot)] = state }
        states[.extra] = await extra
        return SafariSwitches(states)
    }

    /// Reloads the slots and records the ones Safari took, so the others are tried again later.
    /// Returns the ones it did not take, with the reason.
    @discardableResult
    func reload(_ slots: [ContentBlockerSlot], recordingIn store: any AspisStoring) async -> [ContentBlockerSlot: String] {
        guard !slots.isEmpty else { return [:] }
        let served = await store.loadConfiguration()
        let failures = await reload(slots: slots)
        try? await store.recordReloadedSlots(slots.filter { failures[$0] == nil }, served: served)
        return failures
    }
}

/// Live `SafariServices` coordinator querying and reloading Aspis's 5 Content Blocker slots.
///
/// `SFContentBlockerManager` sets up one shared connection on first use without locking, and
/// crashes the app when two threads do that together. So every call into it is made on the main
/// actor. Its completion handlers arrive on other threads and must stay `@Sendable`.
public struct SafariServicesBlockerCoordinator: SafariBlockerCoordinating {
    private let store: (any AspisStoring)?
    private let reloadInSafari: @Sendable (ContentBlockerSlot) async throws -> Void
    private let retryDelays: [Duration]
    private let reloadLimit: Duration
    /// Safari answers within a fraction of a second, or not at all when its helper hangs. `SafariSwitchMonitor` asks again.
    static let answerLimit = Duration.seconds(3)

    public init(store: (any AspisStoring)? = nil) {
        self.init(store: store, reloadInSafari: Self.reloadDirect, retryDelays: [.milliseconds(300), .seconds(1)])
    }

    /// Tests stand in for Safari with `reloadInSafari`.
    init(
        store: (any AspisStoring)?,
        reloadInSafari: @escaping @Sendable (ContentBlockerSlot) async throws -> Void,
        retryDelays: [Duration],
        reloadLimit: Duration = .seconds(60)
    ) {
        self.store = store
        self.reloadInSafari = reloadInSafari
        self.retryDelays = retryDelays
        self.reloadLimit = reloadLimit
    }

    @MainActor
    public func state(for slot: ContentBlockerSlot) async -> SlotExtensionState {
        let state = await queryState(for: slot)
        AspisLog.safari.notice("Safari reports content blocker \(slot.rawValue, privacy: .public): \(String(describing: state), privacy: .public)")
        return state
    }

    @MainActor
    private func queryState(for slot: ContentBlockerSlot) async -> SlotExtensionState {
        await Self.answer(within: Self.answerLimit) { answer in
            SFContentBlockerManager.getStateOfContentBlocker(
                withIdentifier: slot.extensionBundleIdentifier
            ) { @Sendable state, error in
                answer(SlotExtensionState(isEnabled: state?.isEnabled, error: error))
            }
        }
    }

    /// What `ask` passes to its handler, or `unknown` if that takes longer than `limit`. A question without an answer
    /// would otherwise keep the last state on the screen for ever.
    @MainActor
    static func answer(
        within limit: Duration,
        _ ask: @MainActor (_ answer: @escaping @Sendable (SlotExtensionState) -> Void) -> Void
    ) async -> SlotExtensionState {
        await withCheckedContinuation { continuation in
            let first = OneShotContinuation(continuation)
            let timeout = Task {
                try await Task.sleep(for: limit)
                first.resume(returning: .unknown("Safari did not answer in time."))
            }
            ask { state in
                timeout.cancel()
                first.resume(returning: state)
            }
        }
    }

    public func allStates() async -> [ContentBlockerSlot: SlotExtensionState] {
        await withTaskGroup(of: (ContentBlockerSlot, SlotExtensionState).self) { group in
            for slot in ContentBlockerSlot.allCases {
                group.addTask { (slot, await state(for: slot)) }
            }
            return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
    }

    /// macOS only: `SFSafariApplication.dispatchMessage` reaches the extension's service worker on the
    /// port it opened with `connectNative`. iOS has no such call; there the extension re-syncs when a
    /// navigation finds its last sync older than a few minutes.
    /// Does not wait for Safari's answer: it may never come when the extension is not running, and
    /// a compile must not hang on it.
    @MainActor
    public func notifyWebExtensionRulesChanged() async {
        #if os(macOS)
        SFSafariApplication.dispatchMessage(
            withName: "aspisRulesChanged",
            toExtensionWithIdentifier: ContentBlockerSlot.webExtensionBundleIdentifier,
            userInfo: nil
        ) { @Sendable _ in }
        #endif
    }

    public var canAskAboutWebExtension: Bool {
        #if os(macOS)
        return true
        #else
        #if compiler(>=6.2)
        if #available(iOS 26.2, visionOS 26.2, *) { return true }
        #endif
        return false
        #endif
    }

    @MainActor
    public func webExtensionState() async -> SlotExtensionState {
        let state = await queryWebExtensionState()
        AspisLog.safari.notice("Safari reports Aspis Extra: \(String(describing: state), privacy: .public)")
        return state
    }

    @MainActor
    private func queryWebExtensionState() async -> SlotExtensionState {
        let id = ContentBlockerSlot.webExtensionBundleIdentifier
        #if os(macOS)
        // The SDK marks this completion handler as main-actor, but Safari calls it on a background XPC
        // queue, so a closure passed here traps in Swift 6. The async form resumes without that check.
        return await Self.answer(within: Self.answerLimit) { answer in
            Task {
                do {
                    let state = try await SFSafariExtensionManager.stateOfSafariExtension(withIdentifier: id)
                    answer(state.isEnabled ? .enabled : .disabled)
                } catch {
                    answer(.unknown(error.localizedDescription))
                }
            }
        }
        #else
        #if compiler(>=6.2)
        if #available(iOS 26.2, visionOS 26.2, *) {
            return await Self.answer(within: Self.answerLimit) { answer in
                SFSafariExtensionManager.getStateOfExtension(withIdentifier: id) { @Sendable state, error in
                    answer(SlotExtensionState(isEnabled: state?.isEnabled, error: error))
                }
            }
        }
        #endif
        return .unknown("Manage in Safari → Extensions")
        #endif
    }

    private func reload(slot: ContentBlockerSlot) async throws {
        do {
            try await reloadRetryingInterruptions(slot: slot)
            AspisLog.safari.notice("Safari reloaded content blocker \(slot.rawValue, privacy: .public)")
        } catch {
            AspisLog.safari.error("Safari could not reload content blocker \(slot.rawValue, privacy: .public): \(String(describing: error), privacy: .public)")
            // Defense-in-depth: if Safari rejects a slot and we have access to storage,
            // bisect via `WKContentRuleListStore`, strip ONLY offending rule(s), re-save, and retry once.
            // If Safari never read the rules, nothing says they are bad, and the search compiles them all.
            guard let store, !(error is SafariDidNotAnswer), !Self.isUnreachable(error), !Self.isWithoutRules(error) else {
                throw error
            }
            let slotURL = await store.compiledSlotURL(for: slot)
            guard let rawData = try? Data(contentsOf: slotURL),
                  let decoded = try? JSONDecoder().decode([SafariContentBlockerRule].self, from: rawData),
                  !decoded.isEmpty
            else {
                throw error
            }
            let sanitized = await WebKitRuleListBisector.sanitize(decoded)
            guard sanitized.wasModified else {
                throw error
            }
            let cleanPayload = CompiledSlotPayload(slot: slot, rules: sanitized.validRules)
            _ = try await store.saveCompiledSlot(cleanPayload)
            try await reloadRetryingInterruptions(slot: slot)
        }
    }

    /// Safari now and then interrupts a reload although nothing is wrong with the rules, and keeps the old
    /// ones. Trying again a moment later works, so only that error is retried.
    private func reloadRetryingInterruptions(slot: ContentBlockerSlot) async throws {
        for delay in retryDelays {
            do {
                return try await reloadWithinLimit(slot)
            } catch where Self.isInterruption(error) && !Task.isCancelled {
                AspisLog.safari.notice("Safari interrupted the reload of content blocker \(slot.rawValue, privacy: .public); trying again")
                try await Task.sleep(for: delay)
            }
        }
        try await reloadWithinLimit(slot)
    }

    /// Safari needs seconds for a large slot on an old iPhone, but when its helper hangs it never answers, and the update
    /// would never end. An answer after the limit is ignored, and the slot is loaded again the next time.
    private func reloadWithinLimit(_ slot: ContentBlockerSlot) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            let first = OneShotContinuation(continuation)
            let timeout = Task {
                try await Task.sleep(for: reloadLimit)
                first.resume(with: .failure(SafariDidNotAnswer()))
            }
            Task {
                do {
                    try await reloadInSafari(slot)
                    first.resume(returning: ())
                } catch {
                    first.resume(with: .failure(error))
                }
                timeout.cancel()
            }
        }
    }

    private struct SafariDidNotAnswer: LocalizedError {
        var errorDescription: String? { "Safari did not answer in time." }
    }

    /// `SFErrorLoadingInterrupted`, compared by value because the constant needs SafariServices.
    static func isInterruption(_ error: any Error) -> Bool {
        let error = error as NSError
        return error.domain == "SFErrorDomain" && error.code == 3
    }

    /// Safari did not find the extension, or got no rules from it (`SFErrorNoExtensionFound`, `SFErrorNoAttachmentFound`).
    static func isWithoutRules(_ error: any Error) -> Bool {
        let error = error as NSError
        return error.domain == "SFErrorDomain" && (1...2).contains(error.code)
    }

    /// Safari's helper did not run or stopped before it answered (the XPC errors of Cocoa).
    static func isUnreachable(_ error: any Error) -> Bool {
        let error = error as NSError
        return error.domain == NSCocoaErrorDomain && (4096...4224).contains(error.code)
    }

    @MainActor
    private static func reloadDirect(slot: ContentBlockerSlot) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            SFContentBlockerManager.reloadContentBlocker(
                withIdentifier: slot.extensionBundleIdentifier
            ) { @Sendable error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    /// Reloads each slot and returns a map of slot → error description for any failures.
    public func reload(slots: [ContentBlockerSlot]) async -> [ContentBlockerSlot: String] {
        var failures: [ContentBlockerSlot: String] = [:]
        for (index, slot) in slots.enumerated() {
            do {
                try await reload(slot: slot)
            } catch let error as SafariDidNotAnswer {
                // It would let the others wait just as long.
                for slot in slots[index...] { failures[slot] = error.localizedDescription }
                break
            } catch {
                failures[slot] = error.localizedDescription
            }
        }
        return failures
    }

    @MainActor
    public func openExtensionSettings(for slots: [ContentBlockerSlot]) async -> Bool {
        await openSettings(for: slots.map(\.extensionBundleIdentifier) + [ContentBlockerSlot.webExtensionBundleIdentifier])
    }

    @MainActor
    public func openWebExtensionSettings() async -> Bool {
        await openSettings(for: [ContentBlockerSlot.webExtensionBundleIdentifier])
    }

    /// macOS shows the settings of one extension, so the first counts there.
    @MainActor
    private func openSettings(for identifiers: [String]) async -> Bool {
        #if os(macOS)
        return await withCheckedContinuation { continuation in
            SFSafariApplication.showPreferencesForExtension(withIdentifier: identifiers[0]) { error in
                continuation.resume(returning: error == nil)
            }
        }
        #else
        #if compiler(>=6.2)
        if #available(iOS 26.2, visionOS 26.2, *) {
            return await withCheckedContinuation { continuation in
                SFSafariSettings.openExtensionsSettings(forIdentifiers: identifiers) { error in
                    continuation.resume(returning: error == nil)
                }
            }
        }
        #endif
        return false
        #endif
    }
}
