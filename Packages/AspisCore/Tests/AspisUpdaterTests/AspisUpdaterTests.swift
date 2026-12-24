// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import Foundation
import Testing

private actor MockHTTPClient: HTTPFetching {
    var responses: [URL: Result<HTTPFetchResult, Error>] = [:]
    var requestedURLs: [URL] = []
    var receivedETags: [URL: String?] = [:]
    var receivedAllowExpensive: [URL: Bool] = [:]
    var onFetch: (@Sendable (URL) async -> Void)?

    func setResponse(_ result: Result<HTTPFetchResult, Error>, for url: URL) {
        responses[url] = result
    }

    func setOnFetch(_ callback: (@Sendable (URL) async -> Void)?) {
        onFetch = callback
    }

    func fetch(
        url: URL,
        etag: String?,
        lastModified: String?,
        allowExpensiveNetwork: Bool
    ) async throws -> HTTPFetchResult {
        requestedURLs.append(url)
        receivedETags[url] = etag
        receivedAllowExpensive[url] = allowExpensiveNetwork
        if let onFetch {
            await onFetch(url)
        }
        guard let result = responses[url] else {
            throw HTTPClientError.unexpectedStatus(404)
        }
        return try result.get()
    }
}

@Suite("AspisUpdater — Conditional Sync, Mirror Fallback & SHA-256 Diffing")
struct AspisUpdaterTests {
    @Test("Smart updater respects ETag/304 Not Modified and skips unnecessary slot reloads")
    func conditionalSyncAndHashDiffing() async throws {
        let store = makeTempStore()
        let primaryURL = URL(string: "https://lists.example.test/ads.txt")!
        let catalog = [
            BuiltInFilterList(
                id: "test-ads",
                name: "Test Ads",
                description: "Test list",
                slot: .ads,
                urls: [primaryURL],
                defaultRefreshIntervalHours: 24,
                defaultEnabled: true
            )
        ]

        var config = AspisConfiguration(enabledListIDs: ["test-ads"])
        config.updatePolicy.preferUnmeteredNetwork = false
        try await store.saveConfiguration(config)

        let http = MockHTTPClient()
        let body = Data("""
        ! Title: Test Ads
        ! Expires: 12 hours
        ||ad1.example.com^
        ||ad2.example.com^
        """.utf8)
        await http.setResponse(
            .success(HTTPFetchResult(statusCode: 200, data: body, etag: "\"v1\"", lastModified: nil)),
            for: primaryURL
        )

        let updater = SmartListUpdater(store: store, httpClient: http, catalog: catalog)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        // 1. Initial sync downloads, compiles, and marks all slots changed (first compile)
        let first = try await updater.syncAndCompile(forceNetworkCheck: false, now: t0)
        #expect(first.updatedCount == 1)
        #expect(first.changedSlots.contains(.ads))

        // 2. Sync 1 hour later skips fresh list without touching network
        let t1 = t0.addingTimeInterval(3_600)
        let fresh = try await updater.syncAndCompile(forceNetworkCheck: false, now: t1)
        #expect(fresh.outcomes == ["test-ads": .skippedFresh])
        #expect(fresh.changedSlots.isEmpty)
        #expect(await http.requestedURLs.count == 1)

        // 3. Forced sync sends If-None-Match ETag and handles 304 without recompiling
        await http.setResponse(
            .success(HTTPFetchResult(statusCode: 304, data: Data(), etag: "\"v1\"", lastModified: nil)),
            for: primaryURL
        )
        let notMod = try await updater.syncAndCompile(forceNetworkCheck: true, now: t1)
        #expect(notMod.outcomes["test-ads"] == .notModified304)
        #expect(notMod.changedSlots.isEmpty)
        #expect(await http.receivedETags[primaryURL] == "\"v1\"")
    }

    @Test("Smart updater falls back to CDN mirror when primary URL fails")
    func mirrorFallback() async throws {
        let store = makeTempStore()
        let primaryURL = URL(string: "https://primary.example.test/list.txt")!
        let mirrorURL = URL(string: "https://mirror.example.test/list.txt")!
        let catalog = [
            BuiltInFilterList(
                id: "test-privacy",
                name: "Test Privacy",
                description: "Privacy",
                slot: .privacy,
                urls: [primaryURL, mirrorURL],
                defaultRefreshIntervalHours: 24,
                defaultEnabled: true
            )
        ]

        try await store.saveConfiguration(AspisConfiguration(enabledListIDs: ["test-privacy"]))

        let http = MockHTTPClient()
        await http.setResponse(.failure(HTTPClientError.unexpectedStatus(503)), for: primaryURL)
        await http.setResponse(
            .success(HTTPFetchResult(statusCode: 200, data: Data("||tracker.example.net^\n".utf8), etag: "\"m1\"")),
            for: mirrorURL
        )

        let updater = SmartListUpdater(store: store, httpClient: http, catalog: catalog)
        let summary = try await updater.syncAndCompile(forceNetworkCheck: true)

        #expect(summary.updatedCount == 1)
        #expect(summary.failedCount == 0)
        #expect(await http.requestedURLs == [primaryURL, mirrorURL])
        #expect(summary.compilationReport.totalNativeRules == 1)
    }

    @Test("Backup export and import preserves user subscriptions, custom rules, and allowlist")
    func backupRoundTrip() async throws {
        let store = makeTempStore()
        var config = AspisConfiguration()
        config.allowlistedDomains = ["bank.example.ch"]
        config.customRulesText = "||annoying.example.com^"
        config.customSubscriptions = [
            CustomSubscription(name: "Custom", urlString: "https://filters.example.com/custom.txt", slot: .custom),
            // The updater refuses these hosts, so a backup cannot bring them in either.
            CustomSubscription(name: "Router", urlString: "https://100.64.0.1/list.txt", slot: .custom),
            CustomSubscription(name: "Printer", urlString: "https://printer.home.arpa/list.txt", slot: .custom)
        ]
        try await store.saveConfiguration(config)

        let data = try await store.exportBackup()

        let freshStore = makeTempStore()
        let restored = try await freshStore.importBackup(data)
        #expect(restored.allowlistedDomains == ["bank.example.ch"])
        #expect(restored.customRulesText == "||annoying.example.com^")
        #expect(restored.customSubscriptions.count == 1)
        #expect(restored.customSubscriptions[0].name == "Custom")
    }

    @Test("AspisStore excludes caches from backup and validates backup payloads")
    func backupExclusionAndValidation() async throws {
        let store = makeTempStore()
        try store.container.ensureDirectoriesExist()

        // 1. CompiledRules & FilterLists must be marked isExcludedFromBackup = true (Guideline 2.23)
        let filterValues = try store.container.filterListsDirectory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        let compiledValues = try store.container.compiledRulesDirectory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(filterValues.isExcludedFromBackup == true)
        #expect(compiledValues.isExcludedFromBackup == true)

        // 2. Backup validation rejects >2 MB payloads, unsupported schema, and clamps extreme refresh hours safely
        let oversized = Data(repeating: 0x20, count: AspisStore.maxBackupBytes + 1)
        await #expect(throws: AspisStoreError.self) {
            _ = try await store.importBackup(oversized)
        }

        let badSchemaJSON = Data("""
        {"schemaVersion":99,"exportedAt":"2026-12-14T00:00:00Z","enabledListIDs":[],"customSubscriptions":[],"customRulesText":"","allowlistedDomains":[],"updatePolicy":{"backgroundRefreshEnabled":true,"minimumRefreshIntervalHours":12,"preferUnmeteredNetwork":true}}
        """.utf8)
        await #expect(throws: AspisStoreError.unsupportedBackupSchema(99)) {
            _ = try await store.importBackup(badSchemaJSON)
        }

        // Extreme refresh interval hours must clamp cleanly and never overflow Int multiplication
        var extremePolicy = UpdatePolicy(minimumRefreshIntervalHours: Int.max)
        #expect(extremePolicy.intervalSeconds == Double(UpdatePolicy.maxRefreshHours) * 3_600.0)
        extremePolicy.minimumRefreshIntervalHours = -50
        #expect(extremePolicy.intervalSeconds == 3_600.0)
    }

    @Test("SmartListUpdater merges atomically without clobbering concurrent user edits, tracks reloadedSlotHashes, and scopes ETags per origin")
    func atomicMergeReloadedHashesETagScopingAndBackoff() async throws {
        let store = makeTempStore()
        let primaryURL = URL(string: "https://primary.example.test/ads.txt")!
        let mirrorURL = URL(string: "https://mirror.example.test/ads.txt")!
        let failingURL = URL(string: "https://broken.example.test/privacy.txt")!
        let catalog = [
            BuiltInFilterList(
                id: "list-a",
                name: "List A",
                description: "A",
                slot: .ads,
                urls: [primaryURL, mirrorURL],
                defaultRefreshIntervalHours: 24,
                defaultEnabled: true
            ),
            BuiltInFilterList(
                id: "list-b",
                name: "List B",
                description: "B",
                slot: .privacy,
                urls: [failingURL],
                defaultRefreshIntervalHours: 24,
                defaultEnabled: true
            )
        ]

        var initial = AspisConfiguration(enabledListIDs: ["list-a", "list-b"])
        initial.updatePolicy.preferUnmeteredNetwork = true
        try await store.saveConfiguration(initial)

        let http = MockHTTPClient()
        let listABody = Data("! Expires: 48 hours\n||ad.example.com^\n".utf8)
        await http.setResponse(
            .success(HTTPFetchResult(statusCode: 200, data: listABody, etag: "\"primary-etag\"")),
            for: primaryURL
        )
        await http.setResponse(.failure(HTTPClientError.unexpectedStatus(503)), for: failingURL)

        // Simulate a concurrent user allowlist edit arriving mid-sync (e.g., from Safari Web Extension popup)
        await http.setOnFetch { url in
            if url == primaryURL {
                _ = try? await store.mutateConfiguration { cfg in
                    cfg.allowlistedDomains = ["mid-sync-edit.example.org"]
                }
            }
        }

        let updater = SmartListUpdater(store: store, httpClient: http, catalog: catalog)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        // 1. Foreground sync allows cellular even when preferUnmeteredNetwork == true, preserves mid-sync edit,
        //    and does NOT advance lastSuccessfulSyncAt while list-b failed.
        let s1 = try await updater.syncAndCompile(forceNetworkCheck: false, isBackground: false, now: t0)
        #expect(s1.updatedCount == 1)
        #expect(s1.failedCount == 1)
        #expect(await http.receivedAllowExpensive[primaryURL] == true)

        let afterS1 = await store.loadConfiguration()
        #expect(afterS1.allowlistedDomains == ["mid-sync-edit.example.org"])
        #expect(afterS1.updatePolicy.lastSuccessfulSyncAt == nil)
        #expect(afterS1.slotsPendingSafariReload.count == ContentBlockerSlot.allCases.count)

        // Record Safari reload for all slots -> pending reload list becomes empty
        try await store.recordReloadedSlots(ContentBlockerSlot.allCases, served: store.loadConfiguration())
        #expect((await store.loadConfiguration()).slotsPendingSafariReload.isEmpty)

        // 2. Immediate background sync respects failure backoff for list-b AND preferUnmeteredNetwork == true
        await http.setOnFetch(nil)
        let t1 = t0.addingTimeInterval(60)
        let s2 = try await updater.syncAndCompile(forceNetworkCheck: false, isBackground: true, now: t1)
        #expect(s2.outcomes["list-a"] == .skippedFresh)
        #expect(s2.outcomes["list-b"] == .skippedBackoff)

        // 3. When primary fails and updater falls back to mirrorURL, primary's ETag must NOT be sent to mirrorURL
        await http.setResponse(.failure(HTTPClientError.unexpectedStatus(503)), for: primaryURL)
        await http.setResponse(
            .success(HTTPFetchResult(statusCode: 200, data: Data("||ad2.example.com^\n".utf8), etag: "\"mirror-etag\"")),
            for: mirrorURL
        )
        await http.setResponse(
            .success(HTTPFetchResult(statusCode: 200, data: Data("||track.example.com^\n".utf8))),
            for: failingURL
        )
        let s3 = try await updater.syncAndCompile(forceNetworkCheck: true, isBackground: true, now: t1)
        #expect(s3.failedCount == 0)
        #expect(await http.receivedETags[mirrorURL] == Optional<String>.none)
        #expect(await http.receivedAllowExpensive[mirrorURL] == false)
        // All targets succeeded -> lastSuccessfulSyncAt is now populated!
        #expect((await store.loadConfiguration()).updatePolicy.lastSuccessfulSyncAt != nil)
    }

    @Test("SmartListUpdater propagates CancellationError immediately and EphemeralHTTPSClient blocks SSRF hosts")
    func cancellationPropagationAndSSRFGuard() async throws {
        let store = makeTempStore()
        let u1 = URL(string: "https://one.example.test/a.txt")!
        let u2 = URL(string: "https://two.example.test/b.txt")!
        let catalog = [
            BuiltInFilterList(id: "c1", name: "C1", description: "", slot: .ads, urls: [u1], defaultRefreshIntervalHours: 24, defaultEnabled: true),
            BuiltInFilterList(id: "c2", name: "C2", description: "", slot: .privacy, urls: [u2], defaultRefreshIntervalHours: 24, defaultEnabled: true)
        ]
        try await store.saveConfiguration(AspisConfiguration(enabledListIDs: ["c1", "c2"]))

        let http = MockHTTPClient()
        await http.setResponse(.failure(CancellationError()), for: u1)
        await http.setResponse(.success(HTTPFetchResult(statusCode: 200, data: Data("||x^\n".utf8))), for: u2)

        let updater = SmartListUpdater(store: store, httpClient: http, catalog: catalog)
        var didThrowCancellation = false
        do {
            _ = try await updater.syncAndCompile(forceNetworkCheck: true)
        } catch is CancellationError {
            didThrowCancellation = true
        }
        #expect(didThrowCancellation)
        // Must have stopped without building rules from the half it has.
        #expect(await store.loadConfiguration().lastCompilationReport == nil)

        // SSRF guard checks
        #expect(EphemeralHTTPSClient.isDisallowedHost("localhost"))
        #expect(EphemeralHTTPSClient.isDisallowedHost("127.0.0.1"))
        #expect(EphemeralHTTPSClient.isDisallowedHost("10.0.0.5"))
        #expect(EphemeralHTTPSClient.isDisallowedHost("172.16.0.1"))
        #expect(EphemeralHTTPSClient.isDisallowedHost("192.168.1.1"))
        #expect(EphemeralHTTPSClient.isDisallowedHost("169.254.169.254"))
        #expect(EphemeralHTTPSClient.isDisallowedHost("100.64.0.1"))
        #expect(EphemeralHTTPSClient.isDisallowedHost("::1"))
        #expect(EphemeralHTTPSClient.isDisallowedHost("fd12::1"))
        #expect(EphemeralHTTPSClient.isDisallowedHost("fe80::1"))
        #expect(EphemeralHTTPSClient.isDisallowedHost("nas.local"))
        for host in ["localhost.", "nas.local.", "2130706433", "0177.0.0.1", "0x7f000001", "127.1", "192.168.257", "[::1]"] {
            #expect(EphemeralHTTPSClient.isDisallowedHost(host), "\(host)")
        }
        #expect(!EphemeralHTTPSClient.isDisallowedHost("9.9.9.9"))
        #expect(!EphemeralHTTPSClient.isDisallowedHost("ublockorigin.github.io"))
        #expect(!EphemeralHTTPSClient.isDisallowedHost("cdn.jsdelivr.net"))
        #expect(!EphemeralHTTPSClient.isDisallowedHost("easylist.to"))
    }
}
