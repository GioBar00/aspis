// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import AspisDNS
import Foundation
import Testing

/// Everything the tests write. What an earlier run left goes first.
private let testFolder: URL = {
    let folder = FileManager.default.temporaryDirectory.appending(path: "aspis-app-tests", directoryHint: .isDirectory)
    try? FileManager.default.removeItem(at: folder)
    return folder
}()

/// Each app under test has a folder and a memory of its own, and simulated parts in place of Safari, iCloud and the network.
@MainActor
func makeServices(
    _ scenario: Scenario = .allOn, replacing: (inout AppDependencies) -> Void = { _ in }
) -> AppServices {
    let folder = testFolder.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    // With a path as its name, it is a file there and not one in the user's library.
    let memory = UserDefaults(suiteName: folder.path(percentEncoded: false) + "memory")!
    var dependencies = scenario.dependencies(in: folder, memory: memory)
    replacing(&dependencies)
    return AppServices(dependencies)
}

/// Waits for what happens a moment later. Much longer than it takes, because the machines of GitHub are slow.
@MainActor
func wait(
    _ comment: Comment? = nil, sourceLocation: SourceLocation = #_sourceLocation, until isTrue: () async -> Bool
) async throws {
    for _ in 0..<1_500 {
        if await isTrue() { return }
        try await Task.sleep(for: .milliseconds(20))
    }
    Issue.record(comment ?? "It did not happen in half a minute.", sourceLocation: sourceLocation)
    throw CancellationError()
}

extension AppServices {
    func message(_ text: LocalizedStringResource, _ kind: MessageBoard.Kind = .status) -> Bool {
        settings.messages[kind] == String(localized: text)
    }
}

@MainActor
final class FakeNotifier: Notifying {
    var isAllowed = true
    private(set) var shown = 0
    private(set) var removed = 0

    func requestPermission() async -> Bool { isAllowed }
    func show(title: String, text: String) async { shown += 1 }
    func remove() { removed += 1 }
}

/// Its switches can be moved during a test.
actor FakeSafari: SafariBlockerCoordinating {
    private var turnedOff: Set<SafariSwitch>

    init(turnedOff: Set<SafariSwitch> = []) { self.turnedOff = turnedOff }

    func turnOff(_ switches: Set<SafariSwitch>) { turnedOff = switches }

    private func state(of safariSwitch: SafariSwitch) -> SlotExtensionState { turnedOff.contains(safariSwitch) ? .disabled : .enabled }
    func state(for slot: ContentBlockerSlot) async -> SlotExtensionState { state(of: SafariSwitch(slot)) }
    func allStates() async -> [ContentBlockerSlot: SlotExtensionState] {
        Dictionary(uniqueKeysWithValues: ContentBlockerSlot.allCases.map { ($0, state(of: SafariSwitch($0))) })
    }
    func webExtensionState() async -> SlotExtensionState { state(of: .extra) }
    func reload(slots: [ContentBlockerSlot]) async -> [ContentBlockerSlot: String] { [:] }
    @MainActor func openExtensionSettings(for slots: [ContentBlockerSlot]) async -> Bool { true }
    @MainActor func openWebExtensionSettings() async -> Bool { true }
}

/// Everything is on, and it loads rules only while nobody holds it.
actor HeldSafari: SafariBlockerCoordinating {
    private var isHeld = false

    func hold() { isHeld = true }
    func goOn() { isHeld = false }

    func state(for slot: ContentBlockerSlot) async -> SlotExtensionState { .enabled }
    func allStates() async -> [ContentBlockerSlot: SlotExtensionState] {
        Dictionary(uniqueKeysWithValues: ContentBlockerSlot.allCases.map { ($0, .enabled) })
    }
    func webExtensionState() async -> SlotExtensionState { .enabled }
    func reload(slots: [ContentBlockerSlot]) async -> [ContentBlockerSlot: String] {
        while isHeld { try? await Task.sleep(for: .milliseconds(20)) }
        return [:]
    }
    @MainActor func openExtensionSettings(for slots: [ContentBlockerSlot]) async -> Bool { true }
    @MainActor func openWebExtensionSettings() async -> Bool { true }
}

/// Counts how often it is asked.
actor FakeVersions: NewVersionSource {
    private var answer: Result<NewVersion?, URLError>
    private(set) var questions = 0

    init(_ version: String?, build: String? = nil) { answer = .success(version.map { NewVersion(version: $0, build: build, page: URL(string: "https://example.com")!) }) }

    func disconnect() { answer = .failure(URLError(.notConnectedToInternet)) }
    func newest(now: Date) async throws -> NewVersion? {
        questions += 1
        return try answer.get()
    }
}

/// Can also install what it finds.
@MainActor
final class FakeInstaller: NewVersionSource, NewVersionInstalling {
    var installation: NewVersionInstallation?

    func newest(now: Date) async throws -> NewVersion? { try await FakeVersions("1.3.0").newest(now: now) }
    func install() async { installation = .downloading(nil) }
    func cancel() { installation = nil }
}

/// Answers only once it is allowed to.
actor HeldServer: HTTPFetching {
    private var isOpen = false
    private(set) var requests = 0

    func open() { isOpen = true }

    func fetch(url: URL, etag: String?, lastModified: String?, networks: AllowedNetworks) async throws -> HTTPFetchResult {
        requests += 1
        while !isOpen { try await Task.sleep(for: .milliseconds(20)) }
        return HTTPFetchResult(statusCode: 200, data: Data("||ads.example^\n".utf8))
    }
}
