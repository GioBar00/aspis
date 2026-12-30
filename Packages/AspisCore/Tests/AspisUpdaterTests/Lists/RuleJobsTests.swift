// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import AspisDNS
@testable import AspisEngine
import Foundation
import Testing

@Suite("Rule jobs")
@MainActor
struct RuleJobsTests {
    /// Holds whoever waits until it is opened.
    private actor Gate {
        private var isOpen: Bool
        private var waiting: [CheckedContinuation<Void, Never>] = []
        private(set) var arrivals = 0

        init(isOpen: Bool) { self.isOpen = isOpen }

        func pass() async {
            arrivals += 1
            if !isOpen { await withCheckedContinuation { waiting.append($0) } }
        }

        func open() {
            isOpen = true
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    private struct Server: HTTPFetching {
        var gate = Gate(isOpen: true)
        /// Addresses that never answer until the download is cancelled.
        var silent: Set<String> = []
        var broken: Set<String> = []

        func fetch(url: URL, etag: String?, lastModified: String?, networks: AllowedNetworks) async throws -> HTTPFetchResult {
            await gate.pass()
            if silent.contains(url.host()!) { try await Task.sleep(for: .seconds(600)) }
            if broken.contains(url.host()!) { throw HTTPClientError.unexpectedStatus(500) }
            return HTTPFetchResult(statusCode: 200, data: Data("||\(url.host()!)^\n".utf8))
        }
    }

    private actor Safari: SafariBlockerCoordinating {
        private(set) var reloads: [[ContentBlockerSlot]] = []
        private(set) var mostAtOnce = 0
        private var now = 0
        private let refuses: Bool
        private var turnedOff: Set<ContentBlockerSlot> = []

        init(refuses: Bool = false) { self.refuses = refuses }

        func turnOff(_ slots: Set<ContentBlockerSlot>) { turnedOff = slots }

        func state(for slot: ContentBlockerSlot) async -> SlotExtensionState { .enabled }
        func allStates() async -> [ContentBlockerSlot: SlotExtensionState] { Dictionary(uniqueKeysWithValues: turnedOff.map { ($0, .disabled) }) }
        func webExtensionState() async -> SlotExtensionState { .enabled }
        func reload(slots: [ContentBlockerSlot]) async -> [ContentBlockerSlot: String] {
            now += 1
            mostAtOnce = max(mostAtOnce, now)
            try? await Task.sleep(for: .milliseconds(20))
            now -= 1
            reloads.append(slots)
            return refuses ? Dictionary(uniqueKeysWithValues: slots.map { ($0, "No.") }) : [:]
        }
        @MainActor func openExtensionSettings(for slots: [ContentBlockerSlot]) async -> Bool { true }
        @MainActor func openWebExtensionSettings() async -> Bool { true }
    }

    private struct NoTunnel: DNSShieldCoordinating {
        func status() async -> DNSShieldStatus { .disconnected }
        func statusUpdates() -> AsyncStream<DNSShieldStatus> { AsyncStream { $0.finish() } }
        func start() async throws {}
        func stop() async {}
        func reloadRulesIfRunning() async {}
        func updateExtensionIfNeeded() async throws -> Bool { false }
        func fetchLiveSnapshot() async -> DNSShieldSnapshot? { nil }
        func clearLiveLog() async {}
    }

    private let store = makeTempStore()

    private func makeJobs(
        lists: [String] = [], server: Server = Server(), safari: Safari = Safari(), longAfter: Duration = .seconds(3), slowAfter: Duration = .seconds(10)
    ) async throws -> RuleJobs {
        let catalog = lists.map { makeList($0, urls: ["https://\($0).example/list.txt"]) }
        try await store.saveConfiguration(AspisConfiguration(enabledListIDs: Set(lists)))
        return RuleJobs(
            store: store, updater: SmartListUpdater(store: store, httpClient: server, catalog: catalog),
            safari: safari, shieldControl: NoTunnel(), longAfter: longAfter, slowAfter: slowAfter
        )
    }

    private func block(_ domain: String) async throws {
        try await store.mutateConfiguration { $0.customRulesText += "||\(domain)^\n" }
    }

    private func rules(for slot: ContentBlockerSlot) -> String {
        (try? String(contentsOf: store.container.compiledSlotURL(for: slot), encoding: .utf8)) ?? ""
    }

    private func wait(until condition: () async -> Bool) async throws {
        for _ in 0..<1_000 {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("It took more than 10 seconds")
    }

    // MARK: Builds

    @Test("A blocker that was off when the rules changed gets them once it is on")
    func blockerTurnedOnLater() async throws {
        let safari = Safari(), jobs = try await makeJobs(safari: safari)
        await safari.turnOff([.annoyances])
        try await block("one.example")
        _ = await jobs.build()
        #expect(await store.loadConfiguration().slotsPendingSafariReload == [.annoyances])

        await safari.turnOff([])
        _ = await jobs.build()
        #expect(await safari.reloads.last == [.annoyances])
        #expect(await store.loadConfiguration().slotsPendingSafariReload.isEmpty)
    }

    @Test("A change made while a build runs is built afterwards, and its call returns only then")
    func changeDuringBuild() async throws {
        let safari = Safari()
        let jobs = try await makeJobs(safari: safari)
        try await block("first.example")
        async let first = jobs.build()
        while !jobs.isBuilding { await Task.yield() } // Not a pause, in which the build could end.
        try await block("second.example")
        async let second = jobs.build()
        async let third = jobs.build()
        #expect(await [first.error, second.error, third.error] == [nil, nil, nil])

        #expect(rules(for: .custom).contains("second"))
        #expect(await store.loadConfiguration().slotsPendingSafariReload.isEmpty)
        #expect(await safari.mostAtOnce == 1)
        #expect(await safari.reloads.count <= 2, "Those who wait share one build")
        #expect(!jobs.isWorking)
    }

    @Test("A change made while a build fails is not lost")
    func changeDuringFailingBuild() async throws {
        let jobs = try await makeJobs()
        // A folder where a file should be, until the first build has failed.
        let obstacle = store.container.compiledSlotURL(for: .custom)
        try FileManager.default.createDirectory(at: obstacle.appending(path: "x"), withIntermediateDirectories: true)
        jobs.didBuild = {
            try? FileManager.default.removeItem(at: obstacle)
            jobs.didBuild = {}
        }

        try await block("first.example")
        async let first = jobs.build()
        while !jobs.isBuilding { await Task.yield() } // Not a pause, in which the build could end.
        try await block("second.example")
        async let second = jobs.build()
        #expect(await first.error != nil)
        #expect(await second.error == nil)
        #expect(rules(for: .custom).contains("second"))
        #expect(try await !SmartListUpdater(store: store, catalog: []).needsLocalCompile())
    }

    @Test("Nothing is compiled or loaded again if nothing changed, unless someone asks for it")
    func nothingToDo() async throws {
        let safari = Safari()
        let jobs = try await makeJobs(safari: safari)
        #expect(await jobs.build().report != nil)
        #expect(await jobs.build().report != nil)
        #expect(await safari.reloads.count == 1)
        await jobs.build(fromScratch: true)
        #expect(await safari.reloads.map(\.count) == [5, 5])
    }

    @Test("A build says for which content blockers Safari kept the old rules")
    func refusedSlots() async throws {
        let jobs = try await makeJobs(safari: Safari(refuses: true))
        #expect(await jobs.build().refusedSlots == ContentBlockerSlot.allCases)
        #expect(await store.loadConfiguration().slotsPendingSafariReload.count == 5)
    }

    // MARK: Updates

    @Test("A change does not wait for a slow download, and the update that ends later does not undo it")
    func changeDuringDownload() async throws {
        let gate = Gate(isOpen: false), safari = Safari()
        let jobs = try await makeJobs(lists: ["one"], server: Server(gate: gate), safari: safari)
        async let update = jobs.update(.everyList)
        try await wait { await gate.arrivals == 1 }
        // The count comes a moment after the request, and on a busy machine the download already counts as long.
        try await wait { jobs.download?.listCount == 1 }
        #expect(jobs.download?.finishedLists == 0)

        try await block("mine.example")
        #expect(await jobs.build().error == nil)
        #expect(rules(for: .custom).contains("mine"))
        #expect(jobs.isUpdating)

        await gate.open()
        #expect(await update.isComplete)
        #expect(rules(for: .custom).contains("mine"))
        #expect(rules(for: .ads).contains("one"))
        #expect(jobs.download == nil)
        #expect(await safari.mostAtOnce == 1)
    }

    @Test("A list that arrives while the rules are compiled is compiled too")
    func listArrivesDuringBuild() async throws {
        for _ in 0..<5 {
            let jobs = try await makeJobs(lists: ["one", "two", "three"])
            async let build = jobs.build(fromScratch: true)
            async let update = jobs.update(.everyList)
            _ = await (build, update)
            #expect(["one", "two", "three"].allSatisfy(rules(for: .ads).contains))
            #expect(await store.loadConfiguration().compilerRevision == RuleCompilerRevision.current)
        }
    }

    @Test("Updates asked for meanwhile become one that does what all of them want")
    func updatesAreMerged() async throws {
        let gate = Gate(isOpen: false)
        let jobs = try await makeJobs(lists: ["one"], server: Server(gate: gate))
        async let first = jobs.update(.automatic)
        try await wait { await gate.arrivals == 1 }
        async let second = jobs.update(.missing)
        async let third = jobs.update(.everyList)
        #expect(await jobs.updateIfDue() == nil, "One is running already")
        await gate.open()
        #expect(await [first.isComplete, second.isComplete, third.isComplete] == [true, true, true])
        #expect(await gate.arrivals == 2)
    }

    @Test("A list that is missing comes even if Aspis does not update by itself, and only once")
    func missingLists() async throws {
        let gate = Gate(isOpen: true)
        let jobs = try await makeJobs(lists: ["one"], server: Server(gate: gate))
        try await store.mutateConfiguration { $0.updatePolicy.backgroundRefreshEnabled = false }
        #expect(await jobs.updateIfDue() == nil)
        #expect(await jobs.updateMissing()?.updatedLists == 1)
        #expect(rules(for: .ads).contains("one"))
        #expect(await jobs.updateMissing() == nil)
        #expect(await gate.arrivals == 1)
    }

    @Test("Someone who cancels gets the lists that had arrived, and no error")
    func cancel() async throws {
        let jobs = try await makeJobs(
            lists: ["one", "two"], server: Server(silent: ["two.example"]), longAfter: .milliseconds(50), slowAfter: .milliseconds(100)
        )
        async let update = jobs.update(.everyList)
        try await wait { jobs.download == .init(finishedLists: 1, listCount: 2, pace: .slow) }
        jobs.cancelDownload()
        let result = await update
        #expect(result.isCancelled && !result.isComplete)
        #expect(result.error == nil && result.failedLists == 0)
        #expect(rules(for: .ads).contains("one"))
        #expect(await store.loadConfiguration().updatePolicy.lastSuccessfulSyncAt == nil)
    }

    @Test("The system stops only an update that nobody asked for, and nothing is compiled then")
    func stop() async throws {
        let jobs = try await makeJobs(lists: ["one", "two"], server: Server(silent: ["two.example"]))
        for kind in [ListUpdate.automatic, .everyList] {
            async let update = jobs.update(kind)
            try await wait { jobs.download?.finishedLists == 1 }
            jobs.stopAutomaticUpdate()
            if kind == .everyList {
                try await Task.sleep(for: .milliseconds(100))
                #expect(jobs.isUpdating)
                jobs.cancelDownload()
            }
            #expect(await update.isCancelled)
            #expect(rules(for: .ads).contains("one") == (kind == .everyList))
        }
    }

    @Test("Lists that fail are counted, and the others are used")
    func failedLists() async throws {
        let jobs = try await makeJobs(lists: ["one", "two"], server: Server(broken: ["two.example"]))
        let update = await jobs.update(.everyList)
        #expect(update.failedLists == 1 && update.updatedLists == 1 && !update.isComplete)
        #expect(rules(for: .ads).contains("one"))
    }

    @Test("Waiting ends when all work is done")
    func waitUntilDone() async throws {
        let jobs = try await makeJobs(lists: ["one"])
        Task { await jobs.update(.everyList) }
        Task { await jobs.build(fromScratch: true) }
        await Task.yield()
        await jobs.waitUntilDone()
        #expect(!jobs.isWorking)
        await jobs.waitUntilDone()
        #expect(rules(for: .ads).contains("one"))
    }
}
