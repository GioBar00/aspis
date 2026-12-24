// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import Foundation
import Testing

/// Syncs through the real HTTP client against `StubWebServer`.
@Suite("List downloads")
struct ListDownloadTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private let hour: TimeInterval = 3_600

    private func makeUpdater(
        _ catalog: [BuiltInFilterList]
    ) async throws -> (updater: SmartListUpdater, store: AspisStore) {
        let store = makeTempStore()
        try await store.saveConfiguration(AspisConfiguration(enabledListIDs: Set(catalog.map(\.id))))
        return (SmartListUpdater(store: store, httpClient: StubWebServer.makeClient(), catalog: catalog), store)
    }

    private func rules(_ count: Int, prefix: String = "ad") -> String {
        (0..<count).map { "||\(prefix)\($0).example^" }.joined(separator: "\n") + "\n"
    }

    // MARK: 304 Not Modified

    @Test("The HTTP client returns 304 as a result, not as a refused redirect")
    func clientReturnsNotModified() async throws {
        let url = "https://client304.example/list.txt"
        StubWebServer.serve("||a.example^\n", etag: "\"v1\"", at: url)
        let client = StubWebServer.makeClient()

        let first = try await client.fetch(
            url: URL(string: url)!, etag: nil, lastModified: nil, networks: .all
        )
        #expect(first.statusCode == 200)
        #expect(first.etag == "\"v1\"")

        let second = try await client.fetch(
            url: URL(string: url)!, etag: first.etag, lastModified: nil, networks: .all
        )
        #expect(second.statusCode == 304)
        #expect(second.data.isEmpty)
    }

    @Test("The HTTP client still rejects refused redirects and an unrequested 304")
    func clientRejectsOtherRedirectCodes() async throws {
        let client = StubWebServer.makeClient()
        let redirect = URL(string: "https://client3xx.example/redirect.txt")!
        let unrequested = URL(string: "https://client3xx.example/unrequested.txt")!
        StubWebServer.serve("", status: 302, at: redirect.absoluteString)
        StubWebServer.serve("", status: 304, at: unrequested.absoluteString)

        await #expect(throws: HTTPClientError.tooManyRedirects) {
            try await client.fetch(url: redirect, etag: nil, lastModified: nil, networks: .all)
        }
        await #expect(throws: HTTPClientError.unexpectedStatus(304)) {
            try await client.fetch(url: unrequested, etag: nil, lastModified: nil, networks: .all)
        }
    }

    @Test("Checking an unchanged list again and again stays on the primary URL and keeps the content")
    func unchangedListStaysOnPrimary() async throws {
        let primary = "https://stable.example/list.txt"
        let mirror = "https://stable-mirror.example/list.txt"
        StubWebServer.serve(rules(3), etag: "\"v1\"", at: primary)
        StubWebServer.serve(rules(30, prefix: "mirror"), etag: "\"m1\"", at: mirror)
        let (updater, store) = try await makeUpdater([makeList("stable", urls: [primary, mirror])])

        _ = try await updater.syncAndCompile(checksEveryList: true, now: start)
        for check in 1...4 {
            let summary = try await updater.syncAndCompile(
                checksEveryList: true,
                now: start.addingTimeInterval(Double(check) * hour)
            )
            #expect(summary.outcomes["stable"] == .notModified304)
            #expect(summary.changedSlots.isEmpty)
        }
        #expect(await store.loadRawFilterList(listID: "stable") == rules(3))
        #expect(StubWebServer.takeRequests(host: "stable-mirror.example").isEmpty)
    }

    @Test("Downloading everything again replaces a damaged copy, although the server's list did not change")
    func damagedCopyIsReplaced() async throws {
        let url = "https://damaged.example/list.txt"
        StubWebServer.serve(rules(30), etag: "\"v1\"", at: url)
        let (updater, store) = try await makeUpdater([makeList("damaged", urls: [url])])
        _ = try await updater.syncAndCompile(now: start)
        try await store.saveRawFilterList(rules(20, prefix: "broken"), listID: "damaged")
        _ = try await updater.compileLocal(now: start) // Safari has the damaged rules.

        let summary = try await updater.syncAndCompile(forceNetworkCheck: true, now: start.addingTimeInterval(hour))
        #expect(summary.outcomes["damaged"] == .updated(bytes: rules(30).utf8.count))
        #expect(await store.loadRawFilterList(listID: "damaged") == rules(30))
        #expect(!summary.changedSlots.isEmpty)

        // With a good copy, downloading it again changes nothing.
        let again = try await updater.syncAndCompile(forceNetworkCheck: true, now: start.addingTimeInterval(2 * hour))
        #expect(again.outcomes["damaged"] == .unchangedContent)
        #expect(again.changedSlots.isEmpty)
    }

    @Test("A missing local file is downloaded again instead of being confirmed by a 304")
    func missingFileIsDownloadedAgain() async throws {
        let url = "https://missing-file.example/list.txt"
        StubWebServer.serve(rules(3), etag: "\"v1\"", at: url)
        let (updater, store) = try await makeUpdater([makeList("missing", urls: [url])])

        _ = try await updater.syncAndCompile(now: start)
        await store.deleteRawFilterList(listID: "missing")
        let summary = try await updater.syncAndCompile(now: start.addingTimeInterval(hour))

        #expect(summary.updatedCount == 1)
        #expect(await store.loadRawFilterList(listID: "missing") == rules(3))
    }

    @Test("A 304 also counts when only If-Modified-Since was sent")
    func notModifiedByDate() async throws {
        let url = URL(string: "https://by-date.example/list.txt")!
        StubWebServer.serve("", status: 304, at: url.absoluteString)
        let result = try await StubWebServer.makeClient().fetch(
            url: url, etag: nil, lastModified: "Mon, 14 Dec 2026 00:00:00 GMT", networks: .all
        )
        #expect(result.statusCode == 304)
    }

    // MARK: Catalog

    @Test("Built-in uBlock lists use the published files, where includes are already expanded")
    func catalogUsesPublishedFiles() {
        let uBlockURLs = FilterListCatalog.all.flatMap(\.urls).map(\.absoluteString).filter { $0.contains("uAssets") }
        #expect(!uBlockURLs.isEmpty)
        for url in uBlockURLs {
            #expect(url.contains("/uAssetsCDN"), "\(url) is a source file, not a published list")
        }
        // These two exist in a short form (with `!#include`) even among the published files.
        for id in ["ublock-filters", "ublock-privacy"] {
            let urls = FilterListCatalog.list(withID: id)?.urls ?? []
            #expect(!urls.isEmpty && urls.allSatisfy { $0.lastPathComponent.hasSuffix(".min.txt") })
        }
    }

    @Test(
        "Every catalog URL serves a complete list today",
        .enabled(if: ProcessInfo.processInfo.environment["ASPIS_LIVE_LISTS"] == "1", "set ASPIS_LIVE_LISTS=1 to use the network"),
        arguments: FilterListCatalog.all.flatMap(\.urls)
    )
    func catalogURLIsLive(url: URL) async throws {
        let result = try await EphemeralHTTPSClient().fetch(
            url: url, etag: nil, lastModified: nil, networks: .all
        )
        let text = try #require(String(data: result.data, encoding: .utf8))
        let rejection = FilterListContentCheck.rejection(
            of: text, replacing: nil, requiresExpandedIncludes: true, acceptsShortList: false
        )
        #expect(rejection == nil)
    }

    @Test("A list downloaded from a URL the catalog no longer uses is replaced even while fresh")
    func changedCatalogURLForcesDownload() async throws {
        let oldURL = "https://moved-old.example/list.txt"
        let newURL = "https://moved-new.example/list.txt"
        StubWebServer.serve("! Expires: 5 days\n" + rules(3, prefix: "old"), at: oldURL)
        StubWebServer.serve("! Expires: 5 days\n" + rules(9, prefix: "new"), at: newURL)
        let (oldApp, store) = try await makeUpdater([makeList("moved", urls: [oldURL])])
        _ = try await oldApp.syncAndCompile(now: start)

        let newApp = SmartListUpdater(
            store: store, httpClient: StubWebServer.makeClient(), catalog: [makeList("moved", urls: [newURL])]
        )
        let summary = try await newApp.syncAndCompile(now: start.addingTimeInterval(hour))
        #expect(summary.updatedCount == 1)
        #expect(await store.loadRawFilterList(listID: "moved")?.contains("||new8.example^") == true)
    }

    // MARK: Bad answers with status 200

    @Test("A bad 200 answer never replaces a good list", arguments: [
        ("", FilterListContentCheck.Rejection.noRules),
        ("! Title: Nothing here\n\n", .noRules),
        ("\u{FEFF}\n  <!DOCTYPE html><html><body>Sign in to Wi-Fi</body></html>", .markup),
        ("service unavailable\n", .suspiciouslyShort(rules: 1, previousRules: 500)),
        ("||a.example^\n!#include part-2.txt\n" , .unexpandedInclude)
    ])
    func badAnswerIsRejected(body: String, expected: FilterListContentCheck.Rejection) async throws {
        let host = "bad-\(UUID().uuidString.lowercased()).example"
        let url = "https://\(host)/list.txt"
        StubWebServer.serve(rules(500), etag: "\"good\"", at: url)
        let (updater, store) = try await makeUpdater([makeList("bad", urls: [url])])
        _ = try await updater.syncAndCompile(forceNetworkCheck: true, now: start)

        StubWebServer.serve(body, etag: "\"bad\"", at: url)
        let summary = try await updater.syncAndCompile(forceNetworkCheck: true, now: start.addingTimeInterval(hour))

        #expect(summary.outcomes["bad"] == .failed(expected.localizedDescription))
        #expect(await store.loadRawFilterList(listID: "bad") == rules(500))
        // The good copy's ETag must survive, or the next check would accept the bad answer as unchanged.
        #expect(await store.loadConfiguration().listStates["bad"]?.etag == "\"good\"")
    }

    @Test("When the primary sends a bad answer, the mirror is used")
    func badAnswerFallsBackToMirror() async throws {
        let primary = "https://bad-primary.example/list.txt"
        let mirror = "https://good-mirror.example/list.txt"
        StubWebServer.serve("<html></html>", at: primary)
        StubWebServer.serve(rules(5), at: mirror)
        let (updater, store) = try await makeUpdater([makeList("mirrored", urls: [primary, mirror])])

        let summary = try await updater.syncAndCompile(now: start)
        #expect(summary.updatedCount == 1)
        #expect(await store.loadRawFilterList(listID: "mirrored") == rules(5))
    }

    @Test("A list that stays short is accepted after repeated failures")
    func persistentShortListIsAccepted() async throws {
        let url = "https://shrunk.example/list.txt"
        StubWebServer.serve(rules(500), at: url)
        let (updater, _) = try await makeUpdater([makeList("shrunk", urls: [url])])
        _ = try await updater.syncAndCompile(forceNetworkCheck: true, now: start)

        StubWebServer.serve(rules(5), at: url)
        for attempt in 1...5 {
            let summary = try await updater.syncAndCompile(
                forceNetworkCheck: true, now: start.addingTimeInterval(Double(attempt) * hour)
            )
            #expect(summary.failedCount == 1)
        }
        let accepted = try await updater.syncAndCompile(forceNetworkCheck: true, now: start.addingTimeInterval(6 * hour))
        #expect(accepted.updatedCount == 1)
    }

    @Test("Outages do not make a short answer acceptable")
    func shortAnswerAfterOutage() async throws {
        let url = "https://outage.example/list.txt"
        StubWebServer.serve(rules(500), at: url)
        let (updater, store) = try await makeUpdater([makeList("outage", urls: [url])])
        _ = try await updater.syncAndCompile(forceNetworkCheck: true, now: start)

        StubWebServer.serve("", status: 503, at: url)
        for attempt in 1...6 {
            _ = try await updater.syncAndCompile(
                forceNetworkCheck: true, now: start.addingTimeInterval(Double(attempt) * hour)
            )
        }
        StubWebServer.serve("service unavailable\n", at: url)
        let summary = try await updater.syncAndCompile(forceNetworkCheck: true, now: start.addingTimeInterval(7 * hour))
        #expect(summary.failedCount == 1)
        #expect(await store.loadRawFilterList(listID: "outage") == rules(500))
    }

    // MARK: Patches

    private func version(_ number: Int, host: String) -> String {
        """
        ! Title: Patched
        ! Diff-Path: ../patches/\(number).patch#list
        ! Diff-Expires: 2 hours
        ! Expires: 4 days
        ||v\(number).example^
        """ + "\n"
    }

    /// Patch named after the version it upgrades from, as upstream does.
    private func publishPatch(from number: Int, host: String) {
        let next = version(number + 1, host: host)
        StubWebServer.serve("""
        diff name:list lines:6 checksum:\(DifferentialPatcher.sha1Hex(next).prefix(10))
        d2 1
        a2 1
        ! Diff-Path: ../patches/\(number + 1).patch#list
        d5 1
        a5 1
        ||v\(number + 1).example^
        """ + "\n", at: "https://\(host)/patches/\(number).patch")
    }

    @Test("One sync applies every published patch, then stops at the newest version")
    func patchesCatchUpInOneSync() async throws {
        let host = "patches.example"
        let url = "https://\(host)/filters/list.txt"
        StubWebServer.serve(version(1, host: host), at: url)
        let (updater, store) = try await makeUpdater([makeList("patched", urls: [url])])
        _ = try await updater.syncAndCompile(now: start)
        _ = StubWebServer.takeRequests(host: host)

        for number in 1...3 { publishPatch(from: number, host: host) }
        let summary = try await updater.syncAndCompile(now: start.addingTimeInterval(3 * hour))

        #expect(summary.differentialPatchCount == 1)
        #expect(await store.loadRawFilterList(listID: "patched") == version(4, host: host))
        #expect(StubWebServer.takeRequests(host: host).map(\.url) == (1...4).map { "https://\(host)/patches/\($0).patch" })
    }

    @Test("Without a newer patch the list is not downloaded, until it expires")
    func missingPatchMeansUpToDate() async throws {
        let host = "no-patch.example"
        let url = "https://\(host)/filters/list.txt"
        StubWebServer.serve(version(1, host: host), at: url)
        let (updater, store) = try await makeUpdater([makeList("idle", urls: [url])])
        _ = try await updater.syncAndCompile(now: start)
        _ = StubWebServer.takeRequests(host: host)

        for check in 1...3 {
            let summary = try await updater.syncAndCompile(now: start.addingTimeInterval(Double(check) * 3 * hour))
            #expect(summary.outcomes["idle"] == .unchangedContent)
        }
        #expect(StubWebServer.takeRequests(host: host).map(\.url) == Array(repeating: "https://\(host)/patches/1.patch", count: 3))

        // A patch can also be missing because it was deleted, so an expired list is fetched in full.
        StubWebServer.serve(version(9, host: host), at: url)
        let expired = try await updater.syncAndCompile(now: start.addingTimeInterval(5 * 24 * hour))
        #expect(expired.updatedCount == 1)
        #expect(await store.loadRawFilterList(listID: "idle") == version(9, host: host))
    }

    @Test("A patch that does not match its checksum is discarded and the list fetched in full")
    func corruptPatchFallsBackToFullDownload() async throws {
        let host = "corrupt-patch.example"
        let url = "https://\(host)/filters/list.txt"
        StubWebServer.serve(version(1, host: host), at: url)
        let (updater, store) = try await makeUpdater([makeList("corrupt", urls: [url])])
        _ = try await updater.syncAndCompile(now: start)

        StubWebServer.serve("diff name:list lines:2 checksum:0123456789\na5 1\n||evil.example^\n", at: "https://\(host)/patches/1.patch")
        StubWebServer.serve(version(2, host: host), at: url)
        let summary = try await updater.syncAndCompile(now: start.addingTimeInterval(3 * hour))
        #expect(summary.updatedCount == 1 && summary.differentialPatchCount == 0)
        #expect(await store.loadRawFilterList(listID: "corrupt") == version(2, host: host))
    }

    // MARK: Update Now

    @Test("An update someone asks for checks lists that are still fresh, with patches where there are any")
    func askedUpdateChecksFreshLists() async throws {
        let host = "asked-fresh.example"
        let patched = "https://\(host)/filters/list.txt"
        let plain = "https://\(host)/filters/plain.txt"
        StubWebServer.serve(version(1, host: host), at: patched)
        StubWebServer.serve(rules(3), etag: "\"p1\"", at: plain)
        let (updater, store) = try await makeUpdater([
            makeList("patched", urls: [patched]), makeList("plain", urls: [plain])
        ])
        _ = try await updater.syncAndCompile(now: start)
        _ = StubWebServer.takeRequests(host: host)

        publishPatch(from: 1, host: host)
        StubWebServer.serve(rules(4), etag: "\"p2\"", at: plain)
        let soon = start.addingTimeInterval(60)
        #expect(try await updater.syncAndCompile(now: soon).outcomes == ["patched": .skippedFresh, "plain": .skippedFresh])
        #expect(StubWebServer.takeRequests(host: host).isEmpty)

        let asked = try await updater.syncAndCompile(checksEveryList: true, now: soon)
        #expect(asked.differentialPatchCount == 1)
        #expect(asked.updatedCount == 2)
        #expect(await store.loadRawFilterList(listID: "patched") == version(2, host: host))
        #expect(await store.loadRawFilterList(listID: "plain") == rules(4))

        // Nothing new: small answers only, and no list is downloaded again.
        _ = StubWebServer.takeRequests(host: host)
        let again = try await updater.syncAndCompile(checksEveryList: true, now: soon.addingTimeInterval(60))
        #expect(again.outcomes == ["patched": .unchangedContent, "plain": .notModified304])
        #expect(Set(StubWebServer.takeRequests(host: host).map(\.url)) == ["https://\(host)/patches/2.patch", plain])
    }

    @Test("An update someone asks for tries a list again right after a failure, and says if it fails again")
    func askedUpdateRetriesFailedLists() async throws {
        let url = "https://asked-failed.example/list.txt"
        StubWebServer.serve("", status: 503, at: url)
        let (updater, store) = try await makeUpdater([makeList("failed", urls: [url])])
        #expect(try await updater.syncAndCompile(now: start).failedCount == 1)

        let soon = start.addingTimeInterval(60)
        #expect(try await updater.syncAndCompile(now: soon).outcomes["failed"] == .skippedBackoff)
        #expect(try await updater.syncAndCompile(checksEveryList: true, now: soon).failedCount == 1)

        StubWebServer.serve(rules(3), at: url)
        #expect(try await updater.syncAndCompile(checksEveryList: true, now: soon).updatedCount == 1)
        #expect(await store.loadRawFilterList(listID: "failed") == rules(3))
    }

    // MARK: iOS background refresh, which only applies patches

    @Test("A background refresh never makes an expired list look current")
    func backgroundRefreshDoesNotHideExpiry() async throws {
        let host = "bg-expired.example"
        let url = "https://\(host)/filters/list.txt"
        StubWebServer.serve(version(1, host: host), at: url)
        let (updater, store) = try await makeUpdater([makeList("bg", urls: [url])])
        _ = try await updater.syncAndCompile(now: start)

        // The list moved on and the patch that would lead there is already deleted.
        StubWebServer.serve(version(50, host: host), at: url)
        let expired = start.addingTimeInterval(5 * 24 * hour)
        let background = try await updater.syncAndCompile(differentialOnly: true, now: expired)
        #expect(background.outcomes["bg"] == .skippedDeferredFullDownload)

        let foreground = try await updater.syncAndCompile(now: expired.addingTimeInterval(60))
        #expect(foreground.updatedCount == 1)
        #expect(await store.loadRawFilterList(listID: "bg") == version(50, host: host))
    }

    @Test("An expired list is not fresh even if its next patch check is still ahead")
    func expiryWinsOverPatchCheck() {
        let state = ListSyncState(
            listID: "x", expiresAt: start.addingTimeInterval(-1), diffExpiresAt: start.addingTimeInterval(hour)
        )
        #expect(!state.isFresh(at: start))
    }

    @Test("A background refresh patches an expired list and leaves full downloads for later")
    func backgroundRefreshOnlyPatches() async throws {
        let host = "bg-patch.example"
        let patched = "https://\(host)/filters/list.txt"
        let plain = "https://\(host)/filters/plain.txt"
        StubWebServer.serve(version(1, host: host), etag: "\"v1\"", at: patched)
        StubWebServer.serve(rules(3), at: plain)
        let (updater, store) = try await makeUpdater([
            makeList("patched", urls: [patched]), makeList("plain", urls: [plain])
        ])
        _ = try await updater.syncAndCompile(now: start)
        _ = StubWebServer.takeRequests(host: host)

        publishPatch(from: 1, host: host)
        let summary = try await updater.syncAndCompile(
            differentialOnly: true, now: start.addingTimeInterval(5 * 24 * hour)
        )
        #expect(summary.differentialPatchCount == 1)
        #expect(summary.outcomes["plain"] == .skippedDeferredFullDownload)
        #expect(await store.loadRawFilterList(listID: "patched") == version(2, host: host))
        // The ETag described the unpatched text, so it must not be sent again.
        #expect(await store.loadConfiguration().listStates["patched"]?.etag == nil)
        #expect(StubWebServer.takeRequests(host: host).allSatisfy { $0.url.hasSuffix(".patch") })
    }

    /// Ends the sync at one URL, as when iOS takes back the background time.
    private struct InterruptedClient: HTTPFetching {
        let interruptedURL: URL
        /// Lists are checked side by side: the sync ends as soon as this is true.
        let isTime: @Sendable () async -> Bool
        let client = StubWebServer.makeClient()

        func fetch(
            url: URL, etag: String?, lastModified: String?, networks: AllowedNetworks
        ) async throws -> HTTPFetchResult {
            if url == interruptedURL {
                for _ in 0..<1_000 where await !isTime() { try await Task.sleep(for: .milliseconds(10)) }
                throw CancellationError()
            }
            return try await client.fetch(
                url: url, etag: etag, lastModified: lastModified, networks: networks
            )
        }
    }

    @Test("If a sync stops before compiling, the state still fits the new list and a compile follows")
    func interruptedSyncIsConsistent() async throws {
        let catalog = [
            makeList("a", urls: ["https://interrupted.example/a.txt"]),
            makeList("b", urls: ["https://interrupted.example/b.txt"])
        ]
        for list in catalog { StubWebServer.serve(rules(3), at: list.urls[0].absoluteString) }
        let (updater, store) = try await makeUpdater(catalog)
        _ = try await updater.syncAndCompile(forceNetworkCheck: true, now: start)
        #expect(try await !updater.needsLocalCompile())

        StubWebServer.serve(rules(4), at: catalog[0].urls[0].absoluteString)
        let interrupted = SmartListUpdater(
            store: store,
            httpClient: InterruptedClient(interruptedURL: catalog[1].urls[0]) { await store.loadRawFilterList(listID: "a") == rules(4) },
            catalog: catalog
        )
        await #expect(throws: CancellationError.self) {
            try await interrupted.syncAndCompile(forceNetworkCheck: true, now: start.addingTimeInterval(hour))
        }

        #expect(await store.loadRawFilterList(listID: "a") == rules(4))
        #expect(await store.loadConfiguration().listStates["a"]?.byteCount == rules(4).utf8.count)
        #expect(try await updater.needsLocalCompile())
    }
}
