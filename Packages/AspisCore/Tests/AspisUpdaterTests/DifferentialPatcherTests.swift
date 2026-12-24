// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import Foundation
import Testing

private actor DiffMockHTTPClient: HTTPFetching {
    var responses: [URL: Result<HTTPFetchResult, Error>] = [:]
    var requestedURLs: [URL] = []

    func setResponse(_ result: Result<HTTPFetchResult, Error>, for url: URL) {
        responses[url] = result
    }

    func fetch(
        url: URL,
        etag: String?,
        lastModified: String?,
        allowExpensiveNetwork: Bool
    ) async throws -> HTTPFetchResult {
        requestedURLs.append(url)
        guard let result = responses[url] else {
            throw HTTPClientError.unexpectedStatus(404)
        }
        return try result.get()
    }
}

@Suite("AspisUpdater — uBO ! Diff-Path: RCS Differential Patching")
struct DifferentialPatcherTests {
    @Test("parseDiffReference resolves relative HTTPS paths, splits #patchName, and rejects templates or HTTP")
    func parseDiffReferenceValidation() {
        let source = URL(string: "https://ublockorigin.github.io/uAssets/filters/filters.txt")!

        let rel = DifferentialPatcher.parseDiffReference(
            diffPath: "../patches/2026.12.14.patch#ublock-filters",
            sourceURL: source
        )
        #expect(rel?.patchURL.absoluteString == "https://ublockorigin.github.io/uAssets/patches/2026.12.14.patch")
        #expect(rel?.patchName == "ublock-filters")

        // Unexpanded upstream template must be ignored
        #expect(DifferentialPatcher.parseDiffReference(diffPath: "%diffpath%#easylist", sourceURL: source) == nil)
        // Non-HTTPS downgrade must be rejected
        #expect(DifferentialPatcher.parseDiffReference(diffPath: "http://insecure.example/a.patch#x", sourceURL: source) == nil)
        // Cross-origin redirect in ! Diff-Path: must be rejected
        #expect(DifferentialPatcher.parseDiffReference(diffPath: "https://evil.example.org/a.patch#x", sourceURL: source) == nil)
        #expect(DifferentialPatcher.parseDiffReference(diffPath: "   ", sourceURL: source) == nil)
    }

    @Test("DifferentialPatcher prevents Int overflow traps, enforces monotonic offsets, strict SHA-1 length, and CRLF hashes")
    func hardenedRCSPatchSecurityAndCRLF() throws {
        // 1. Huge Int.max lines header must not crash with signed Int overflow
        let overflowBundle = "diff name:demo lines:\(Int.max) checksum:abcdef1234\na0 1\n"
        #expect(DifferentialPatcher.extractPatchBlock(from: overflowBundle, patchName: "demo") == .invalidPatchFile)

        // 2. Huge Int.max command counts must throw cleanly without trapping
        #expect(throws: DifferentialPatchError.self) {
            _ = try DifferentialPatcher.applyRCSPatch(baseText: "a\nb\n", commands: ["d1 \(Int.max)"])
        }
        #expect(throws: DifferentialPatchError.self) {
            _ = try DifferentialPatcher.applyRCSPatch(baseText: "a\nb\n", commands: ["a1 \(Int.max)"])
        }

        // 3. Non-monotonic `a` offset behind cursor must fail
        #expect(throws: DifferentialPatchError.nonMonotonicOffset(line: 1, cursor: 3)) {
            _ = try DifferentialPatcher.applyRCSPatch(
                baseText: "l1\nl2\nl3\nl4\n",
                commands: ["d2 2", "a1 1", "injected"]
            )
        }

        // 4. Short (<8 hex chars) or missing checksums are rejected
        let shortChecksumBundle = "diff name:demo lines:2 checksum:abc\na0 1\n||x^\n"
        #expect(DifferentialPatcher.extractPatchBlock(from: shortChecksumBundle, patchName: "demo") == .invalidPatchFile)
        let noChecksumBundle = "diff name:demo lines:2\na0 1\n||x^\n"
        #expect(DifferentialPatcher.extractPatchBlock(from: noChecksumBundle, patchName: "demo") == .invalidPatchFile)
        #expect(throws: DifferentialPatchError.invalidChecksum("abc")) {
            _ = try DifferentialPatcher.applyRCSPatch(baseText: "a\n", commands: [], expectedSHA1Prefix: "abc")
        }

        // 5. Ambiguous multi-section bundle without patchName returns .invalidPatchFile
        let multiBundle = """
        diff name:a lines:1 checksum:abcdef1234
        d1 1
        diff name:b lines:1 checksum:1234567890
        d1 1
        """
        #expect(DifferentialPatcher.extractPatchBlock(from: multiBundle, patchName: nil) == .invalidPatchFile)

        // 6. CRLF-hosted base list verifies CRLF SHA-1 cleanly
        let crlfBase = "! Title: Demo\r\n||old.example.com^\r\n"
        let crlfExpected = "! Title: Demo\r\n||new.example.com^\r\n"
        let crlfHash = String(DifferentialPatcher.sha1Hex(crlfExpected).prefix(10))
        let patched = try DifferentialPatcher.applyRCSPatch(
            baseText: crlfBase,
            commands: ["d2 1", "a2 1", "||new.example.com^"],
            expectedSHA1Prefix: crlfHash
        )
        #expect(patched == crlfExpected)
    }

    @Test("applyRCSPatch applies a0 prepends, deletions, replacements, appends, and verifies SHA-1 prefix")
    func applyRCSPatchAndSHA1Verification() throws {
        let base = """
        ! Title: Demo
        ! Diff-Path: ../patches/v1.patch#demo
        ||old-ad.example.com^
        ||keep.example.com^
        """ + "\n"

        let expected = """
        [Adblock Plus 2.0]
        ! Title: Demo
        ! Diff-Path: ../patches/v2.patch#demo
        ||new-ad.example.com^
        ||keep.example.com^
        ||tail-tracker.example.net^
        """ + "\n"

        let expectedSHA1 = String(DifferentialPatcher.sha1Hex(expected).prefix(10))

        // RCS commands against 1-based original lines:
        // line 1: ! Title: Demo
        // line 2: ! Diff-Path: ../patches/v1.patch#demo
        // line 3: ||old-ad.example.com^
        // line 4: ||keep.example.com^
        let commands = [
            "a0 1",
            "[Adblock Plus 2.0]",
            "d2 2",
            "a3 2",
            "! Diff-Path: ../patches/v2.patch#demo",
            "||new-ad.example.com^",
            "a4 1",
            "||tail-tracker.example.net^"
        ]

        let patched = try DifferentialPatcher.applyRCSPatch(
            baseText: base,
            commands: commands,
            expectedSHA1Prefix: expectedSHA1
        )
        #expect(patched == expected)

        // Wrong SHA-1 checksum must fail hard
        #expect(throws: DifferentialPatchError.self) {
            _ = try DifferentialPatcher.applyRCSPatch(
                baseText: base,
                commands: commands,
                expectedSHA1Prefix: "0000000000"
            )
        }
    }

    @Test("extractPatchBlock extracts named section from multi-list uBO bundle and detects unchanged or invalid files")
    func extractMultiListPatchBundle() {
        let bundle = """
        diff name:easylist lines:2 checksum:abcdef1234
        d1 1
        a1 0
        diff name:ublock-filters lines:2 checksum:1234567890
        a2 1
        ||fresh.example.com^
        """

        if case .found(let block) = DifferentialPatcher.extractPatchBlock(from: bundle, patchName: "ublock-filters") {
            #expect(block.name == "ublock-filters")
            #expect(block.expectedSHA1Prefix == "1234567890")
            #expect(block.commands == ["a2 1", "||fresh.example.com^"])
        } else {
            Issue.record("Expected to find ublock-filters block")
        }

        // Valid bundle without our list name => unchanged in bundle
        #expect(DifferentialPatcher.extractPatchBlock(from: bundle, patchName: "easyprivacy") == .unchangedInBundle)

        // Malformed HTML error page => invalidPatchFile (triggers full download fallback)
        #expect(DifferentialPatcher.extractPatchBlock(from: "<html><body>Error</body></html>", patchName: "easylist") == .invalidPatchFile)
    }

    @Test("SmartListUpdater applies shared multi-list ! Diff-Path: patch bundle with single HTTP request and falls back on checksum failure")
    func endToEndDifferentialSyncAndFallback() async throws {
        let store = makeTempStore()
        let adsURL = URL(string: "https://cdn.example.test/filters/ads.txt")!
        let privacyURL = URL(string: "https://cdn.example.test/filters/privacy.txt")!
        let patchURL = URL(string: "https://cdn.example.test/patches/2026.12.14.patch")!

        let catalog = [
            BuiltInFilterList(
                id: "diff-ads",
                name: "Diff Ads",
                description: "Ads",
                slot: .ads,
                urls: [adsURL],
                defaultRefreshIntervalHours: 48,
                defaultEnabled: true
            ),
            BuiltInFilterList(
                id: "diff-privacy",
                name: "Diff Privacy",
                description: "Privacy",
                slot: .privacy,
                urls: [privacyURL],
                defaultRefreshIntervalHours: 48,
                defaultEnabled: true
            )
        ]

        var config = AspisConfiguration(enabledListIDs: ["diff-ads", "diff-privacy"])
        config.updatePolicy.preferUnmeteredNetwork = false
        try await store.saveConfiguration(config)

        let adsV1 = """
        ! Title: Diff Ads
        ! Expires: 4 days
        ! Diff-Path: ../patches/2026.12.14.patch#ads
        ! Diff-Expires: 2 hours
        ||ad-v1.example.com^
        """ + "\n"

        let privacyV1 = """
        ! Title: Diff Privacy
        ! Expires: 4 days
        ! Diff-Path: ../patches/2026.12.14.patch#privacy
        ! Diff-Expires: 2 hours
        ||track-v1.example.com^
        """ + "\n"

        let adsV2 = """
        ! Title: Diff Ads
        ! Expires: 4 days
        ! Diff-Path: ../patches/2026.12.15.patch#ads
        ! Diff-Expires: 2 hours
        ||ad-v1.example.com^
        ||ad-v2.example.com^
        """ + "\n"

        let adsV2SHA1 = String(DifferentialPatcher.sha1Hex(adsV2).prefix(10))
        let sharedPatch = """
        diff name:ads lines:5 checksum:\(adsV2SHA1)
        d3 1
        a3 1
        ! Diff-Path: ../patches/2026.12.15.patch#ads
        a5 1
        ||ad-v2.example.com^
        """ + "\n"

        let http = DiffMockHTTPClient()
        await http.setResponse(.success(HTTPFetchResult(statusCode: 200, data: Data(adsV1.utf8))), for: adsURL)
        await http.setResponse(.success(HTTPFetchResult(statusCode: 200, data: Data(privacyV1.utf8))), for: privacyURL)
        await http.setResponse(.success(HTTPFetchResult(statusCode: 200, data: Data(sharedPatch.utf8))), for: patchURL)

        let updater = SmartListUpdater(store: store, httpClient: http, catalog: catalog)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        // 1. Initial full download stores diffPath + diffExpiresAt
        let first = try await updater.syncAndCompile(forceNetworkCheck: false, now: t0)
        #expect(first.updatedCount == 2)
        #expect(first.differentialPatchCount == 0)

        // 2. After 3 hours (diff expired, full list still fresh for 4 days):
        //    Fetches shared patchURL ONCE; patches `diff-ads` differentially and sees `diff-privacy` unchanged in bundle!
        let t1 = t0.addingTimeInterval(3 * 3_600)
        let second = try await updater.syncAndCompile(forceNetworkCheck: false, now: t1)
        #expect(second.differentialPatchCount == 1)
        if case .patchedDifferentially = second.outcomes["diff-ads"] {
            // Expected!
        } else {
            Issue.record("Expected diff-ads to be patchedDifferentially, got \(String(describing: second.outcomes["diff-ads"]))")
        }
        #expect(second.outcomes["diff-privacy"] == .unchangedContent)
        #expect(second.changedSlots == [.ads])

        // Verify patchURL was fetched ONLY ONCE across both lists (shared bundle cache)
        let patchRequests = await http.requestedURLs.filter { $0 == patchURL }
        #expect(patchRequests.count == 1)

        // Verify patched file was persisted and state recorded delta patch metadata
        let savedAds = await store.loadRawFilterList(listID: "diff-ads")
        #expect(savedAds == adsV2)
        let savedConfig = await store.loadConfiguration()
        #expect(savedConfig.listStates["diff-ads"]?.lastUpdateWasDifferential == true)
        #expect(savedConfig.listStates["diff-ads"]?.diffPath == "../patches/2026.12.15.patch#ads")

        // 3. When the next patch cannot be fetched, the updater falls back to a full download.
        //    (404 means there is no newer version; see ListDownloadTests.)
        let adsV3 = """
        ! Title: Diff Ads
        ! Expires: 4 days
        ||ad-v3.example.com^
        """ + "\n"
        await http.setResponse(.success(HTTPFetchResult(statusCode: 200, data: Data(adsV3.utf8))), for: adsURL)
        await http.setResponse(
            .failure(HTTPClientError.unexpectedStatus(503)),
            for: URL(string: "https://cdn.example.test/patches/2026.12.15.patch")!
        )
        let t2 = t1.addingTimeInterval(3 * 3_600)
        let third = try await updater.syncAndCompile(forceNetworkCheck: false, now: t2)
        if case .updated = third.outcomes["diff-ads"] {
            // Transparent fallback worked!
        } else {
            Issue.record("Expected fallback full update for diff-ads, got \(String(describing: third.outcomes["diff-ads"]))")
        }
        let savedAdsV3 = await store.loadRawFilterList(listID: "diff-ads")
        #expect(savedAdsV3 == adsV3)
    }
}
