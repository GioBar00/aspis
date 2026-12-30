// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
@testable import AspisEngine
import AspisModel
import Foundation
import Testing

/// Asks the real SafariServices for the extension states. Safari answers on a background XPC queue,
/// whatever the SDK's annotations claim; a handler Swift treats as main-actor traps there.
@Suite("Safari state queries answer without trapping")
struct SafariStateQueryTests {
    @Test("The web extension state query returns, from Safari's background reply queue")
    func webExtensionStateReturns() async {
        let state = await SafariServicesBlockerCoordinator().webExtensionState()
        #expect(String(describing: state).isEmpty == false)
    }

    @Test("Telling the web extension about new rules returns even when Safari refuses")
    func notifyReturns() async {
        await SafariServicesBlockerCoordinator().notifyWebExtensionRulesChanged()
    }
}

@Suite("Safari list reloads")
struct SafariReloadTests {
    /// Fails the first reloads of each slot with the given errors, then succeeds.
    private actor FakeSafari {
        var errors: [NSError]
        var calls = 0
        init(_ errors: [NSError]) { self.errors = errors }
        func reload() throws {
            calls += 1
            if !errors.isEmpty { throw errors.removeFirst() }
        }
    }

    private static let interrupted = NSError(domain: "SFErrorDomain", code: 3)

    private func coordinator(_ safari: FakeSafari) -> SafariServicesBlockerCoordinator {
        SafariServicesBlockerCoordinator(
            store: nil, reloadInSafari: { _ in try await safari.reload() }, retryDelays: [.zero, .zero]
        )
    }

    @Test("An interrupted reload is tried again until Safari takes the rules")
    func interruptionIsRetried() async {
        let safari = FakeSafari([Self.interrupted, Self.interrupted])
        #expect(await coordinator(safari).reload(slots: [.ads]).isEmpty)
        #expect(await safari.calls == 3)
    }

    @Test("A reload Safari never answers ends, and the other slots do not wait for it as well", .timeLimit(.minutes(1)))
    func hangingReloadEnds() async {
        let safari = HangingSafari()
        let coordinator = SafariServicesBlockerCoordinator(
            store: nil, reloadInSafari: { try await safari.reload($0) }, retryDelays: [.zero, .zero], reloadLimit: .milliseconds(200)
        )
        #expect(await Set(coordinator.reload(slots: [.ads, .privacy, .custom]).keys) == [.privacy, .custom])
        #expect(await safari.asked == [.ads, .privacy])
    }

    /// Takes the ads' rules and then never answers again.
    private actor HangingSafari {
        private(set) var asked: [ContentBlockerSlot] = []
        func reload(_ slot: ContentBlockerSlot) async throws {
            asked.append(slot)
            if slot != .ads { try await Task.sleep(for: .seconds(3_600)) }
        }
    }

    @Test("Aspis gives up after two more tries and reports the slot")
    func lastingInterruptionIsReported() async {
        let safari = FakeSafari(Array(repeating: Self.interrupted, count: 9))
        #expect(await Set(coordinator(safari).reload(slots: [.ads]).keys) == [.ads])
        #expect(await safari.calls == 3)
    }

    @Test("Other errors are not retried")
    func otherErrorsAreNotRetried() async {
        let safari = FakeSafari([NSError(domain: "SFErrorDomain", code: 1)])
        #expect(await Set(coordinator(safari).reload(slots: [.ads]).keys) == [.ads])
        #expect(await safari.calls == 1)
    }

    @Test("Rules are searched for a bad one when Safari refuses them, not when it never read them", arguments: [
        (NSError(domain: "WKErrorDomain", code: 6), true),
        (NSError(domain: NSCocoaErrorDomain, code: 4099), false),
        (NSError(domain: "SFErrorDomain", code: 1), false),
        (NSError(domain: "SFErrorDomain", code: 2), false)
    ])
    func badRulesAreSearchedOnlyAfterARefusal(error: NSError, isSearched: Bool) async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aspis-reload-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = AspisStore(container: AppGroupContainer(baseURL: dir))
        let good = SafariContentBlockerRule(trigger: .init(urlFilter: "ads"), action: .init(type: .block))
        let bad = SafariContentBlockerRule(trigger: .init(urlFilter: "foo(?=bar)"), action: .init(type: .block))
        _ = try await store.saveCompiledSlot(CompiledSlotPayload(slot: .ads, rules: [good, bad]))
        let safari = FakeSafari([error])
        let coordinator = SafariServicesBlockerCoordinator(
            store: store, reloadInSafari: { _ in try await safari.reload() }, retryDelays: []
        )
        #expect(await coordinator.reload(slots: [.ads]).isEmpty == isSearched)
        let saved = try JSONDecoder().decode([SafariContentBlockerRule].self, from: Data(contentsOf: await store.compiledSlotURL(for: .ads)))
        #expect(saved == (isSearched ? [good] : [good, bad]))
    }

    /// Refuses the given slots, which are otherwise in the given state.
    private struct RefusingSafari: SafariBlockerCoordinating {
        let refused: Set<ContentBlockerSlot>
        let refusedState: SlotExtensionState
        func state(for slot: ContentBlockerSlot) async -> SlotExtensionState { refused.contains(slot) ? refusedState : .enabled }
        func allStates() async -> [ContentBlockerSlot: SlotExtensionState] { [:] }
        func webExtensionState() async -> SlotExtensionState { .enabled }
        func reload(slots: [ContentBlockerSlot]) async -> [ContentBlockerSlot: String] {
            Dictionary(uniqueKeysWithValues: slots.filter(refused.contains).map { ($0, "refused") })
        }
        @MainActor func openExtensionSettings(for slots: [ContentBlockerSlot]) async -> Bool { true }
        @MainActor func openWebExtensionSettings() async -> Bool { true }
    }

    /// Slots Safari refuses, their state, and whether the popup should hear about it.
    private static let refusals: [(Set<ContentBlockerSlot>, SlotExtensionState, Bool)] = [
        ([], .enabled, false),
        ([.privacy], .enabled, true),
        ([.privacy], .unknown("no answer"), true),
        ([.privacy], .disabled, false)
    ]

    @Test("Pausing a site says when Safari kept the old rules, and leaves only those slots for the app to retry",
          arguments: refusals)
    func pauseReportsFailedReload(refused: Set<ContentBlockerSlot>, state: SlotExtensionState, failed: Bool) async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aspis-reload-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = AspisStore(container: AppGroupContainer(baseURL: dir))
        try await store.saveConfiguration(AspisConfiguration(enabledListIDs: []))
        let handler = WebExtensionNativeMessageHandler(
            store: store, safariCoordinator: RefusingSafari(refused: refused, refusedState: state), buildFlavor: .personal
        )
        for message in [
            ["action": "toggleAllowlist", "domain": "example.com"],
            ["action": "toggleAllowlist", "domain": "example.com"]
        ] {
            let response = await handler.handleMessageResponse(message).dictionary
            #expect(response["ok"] as? Bool == true)
            #expect(response["reloadFailed"] as? Bool == failed)
            #expect(await Set(store.loadConfiguration().slotsPendingSafariReload) == refused)
        }
    }
}
