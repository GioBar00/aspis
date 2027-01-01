// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisDNS
import AspisEngine
import Foundation

public enum ListFetchOutcome: Equatable, Sendable {
    case skippedFresh
    case skippedBackoff
    case skippedDeferredFullDownload
    case notModified304
    case unchangedContent
    case patchedDifferentially(patchBytes: Int, resultingBytes: Int)
    case updated(bytes: Int)
    case failed(String)

    var isUpdate: Bool {
        switch self {
        case .updated, .patchedDifferentially: true
        default: false
        }
    }

    /// Whether nobody was asked about the list, so there is nothing new to store about it.
    var isSkippedUnchecked: Bool { self == .skippedFresh || self == .skippedBackoff }

    var isFailure: Bool {
        if case .failed = self { true } else { false }
    }
}

public struct SyncSummary: Equatable, Sendable {
    public let outcomes: [String: ListFetchOutcome]
    public let changedSlots: [ContentBlockerSlot]
    public let compilationReport: CompilationReport?

    public var updatedCount: Int { outcomes.values.count(where: \.isUpdate) }
    public var failedCount: Int { outcomes.values.count(where: \.isFailure) }
}

/// Brings the filter lists up to date, downloading only what changed, and compiles them for Safari, Aspis: Extra and the DNS Shield.
public actor SmartListUpdater {
    private let store: any AspisStoring
    private let httpClient: any HTTPFetching
    private let parser = FilterParser()
    private let catalog: [BuiltInFilterList]

    public init(
        store: any AspisStoring,
        httpClient: any HTTPFetching = EphemeralHTTPSClient(),
        catalog: [BuiltInFilterList] = FilterListCatalog.all
    ) {
        self.store = store
        self.httpClient = httpClient
        self.catalog = catalog
    }

    /// Whether the compiled files are missing, incomplete, made by another compiler version or older than the
    /// user's last change, for example after an app update, after restoring a device from a backup or when the
    /// app was closed before a change was compiled.
    public func needsLocalCompile() async throws -> Bool {
        await needsCompile(try await store.loadConfigurationStrictly())
    }

    /// The settings, without pauses that are over.
    private func currentSettings(at now: Date) async throws -> AspisConfiguration {
        let settings = try await store.loadConfigurationStrictly()
        guard settings.nextPauseEnd.map({ $0 <= now }) == true else { return settings }
        return try await store.mutateConfiguration { settings in
            settings.endPauses(at: now)
            return settings
        }
    }

    private func needsCompile(_ config: AspisConfiguration) async -> Bool {
        if config.lastCompilationReport == nil
            || config.compilerRevision != CompiledRulesRevision.current
            || config.compiledChoices != config.ruleChoicesFingerprint
            || config.compiledSlotHashes.count < ContentBlockerSlot.allCases.count
            || config.webExtensionBundleHash == nil
            || config.dnsBlocklistHash == nil
        {
            return true
        }
        return await !store.hasAllCompiledFiles()
    }

    /// Whether an enabled list was never downloaded or is due for its next check, and the user lets Aspis
    /// update lists by itself.
    public func listsAreDue(now: Date = .now) async -> Bool {
        guard let config = try? await store.loadConfigurationStrictly(),
              config.updatePolicy.backgroundRefreshEnabled
        else { return false }
        return enabledIDs(in: config).contains { id in
            guard let state = config.listStates[id] else { return true }
            return !state.isFresh(at: now) && !state.isInFailureBackoff(at: now)
        }
    }

    /// Whether an enabled list was never downloaded.
    func listsAreMissing() async -> Bool {
        guard let config = try? await store.loadConfigurationStrictly() else { return false }
        return enabledIDs(in: config).contains { config.listStates[$0]?.lastUpdatedAt == nil }
    }

    /// Of the lists that come from a server.
    private func enabledIDs(in config: AspisConfiguration) -> [String] {
        catalog.map(\.id).filter(config.enabledListIDs.contains)
            + config.activeSubscriptions.filter { $0.url != nil }.map(\.listID)
    }

    /// Compiles all currently enabled local/bundled lists, custom rules, and allowlist into
    /// App Group slot JSON files without performing any network requests.
    /// Merges compiled hashes/report atomically under `flock` so concurrent edits are never lost.
    public func compileLocal(
        forceReloadAll: Bool = false,
        now: Date = .now
    ) async throws -> (report: CompilationReport, changedSlots: [ContentBlockerSlot]) {
        let snapshot = try await currentSettings(at: now)
        let record = try await compileAndPersist(
            config: snapshot,
            forceReloadAll: forceReloadAll,
            now: now
        )
        _ = try await store.mutateConfiguration { latest in
            record.apply(to: &latest)
        }
        return (record.report, record.changedSlots)
    }

    /// The same, but only if the rules do not fit the settings and the lists. Otherwise `nil`.
    public func compileIfNeeded(now: Date = .now) async throws -> (report: CompilationReport, changedSlots: [ContentBlockerSlot])? {
        await needsCompile(try await currentSettings(at: now)) ? try await compileLocal(now: now) : nil
    }

    /// Updates the lists and compiles them. For Aspis: Extra, which runs beside the app. The app itself uses `RuleJobs`.
    public func syncAndCompile(_ kind: ListUpdate = .missing, now: Date = .now) async throws -> SyncSummary {
        let outcomes = try await download(kind, now: now)
        try Task.checkCancellation()
        let compiled = try await compileIfNeeded()
        let report = try await store.loadConfigurationStrictly().lastCompilationReport
        return SyncSummary(outcomes: outcomes, changedSlots: compiled?.changedSlots ?? [], compilationReport: report)
    }

    /// Brings the lists on this device up to date and stores what is known about them. A list that changed makes
    /// `needsLocalCompile` true. If this is cancelled, the lists that had arrived stay.
    ///
    /// - Parameter progress: Called after each list with how many are done, and of how many.
    public func download(
        _ kind: ListUpdate,
        now: Date = .now,
        progress: @escaping @Sendable (_ finished: Int, _ count: Int) async -> Void = { _, _ in }
    ) async throws -> [String: ListFetchOutcome] {
        let initialConfig = try await store.loadConfigurationStrictly()

        let networks = kind <= .automatic ? initialConfig.updatePolicy.networks : .all
        var outcomes: [String: ListFetchOutcome] = [:]
        var updatedListStates: [String: ListSyncState] = [:]

        let targets = catalog.filter { initialConfig.enabledListIDs.contains($0.id) }.map {
            FetchTarget(
                id: $0.id,
                urls: $0.urls,
                defaultIntervalSeconds: TimeInterval($0.defaultRefreshIntervalHours * 3_600),
                isBuiltIn: true
            )
        } + initialConfig.activeSubscriptions.compactMap { custom in
            custom.url.map {
                FetchTarget(
                    id: custom.listID,
                    urls: [$0],
                    defaultIntervalSeconds: initialConfig.updatePolicy.intervalSeconds,
                    isBuiltIn: false
                )
            }
        }

        let check = ListCheck(
            now: now,
            forcesFullCheck: kind == .fromScratch,
            skipsRecentlyChecked: kind < .everyList,
            differentialOnly: kind == .patchesOnly,
            networks: networks,
            patchBundles: PatchBundles(client: httpClient, networks: networks)
        )
        await progress(0, targets.count)
        try await withThrowingTaskGroup(of: (outcome: ListFetchOutcome, state: ListSyncState).self) { group in
            var waiting = targets.makeIterator()
            func startNext() {
                guard let target = waiting.next() else { return }
                let state = initialConfig.listStates[target.id] ?? ListSyncState(listID: target.id)
                group.addTask {
                    let result = try await self.bringUpToDate(target, state: state, check: check)
                    // Here, not where the results arrive: another list may end the sync before this one is looked at.
                    if result.outcome.isUpdate { try await self.recordChangedList(result.state) }
                    return result
                }
            }
            for _ in 0..<Self.maxListsAtOnce { startNext() }
            while let (outcome, state) = try await group.next() {
                outcomes[state.listID] = outcome
                if !outcome.isSkippedUnchecked { updatedListStates[state.listID] = state }
                await progress(outcomes.count, targets.count)
                startNext()
            }
        }

        try Task.checkCancellation()

        let failedCount = outcomes.values.count(where: \.isFailure)
        let frozenStates = updatedListStates
        // The settings may have changed during the download, also from another process, so only what belongs to the update is set.
        try await store.mutateConfiguration { latest in
            latest.updatePolicy.lastSyncAttemptAt = now
            if failedCount == 0 {
                latest.updatePolicy.lastSuccessfulSyncAt = Date()
            }
            for (id, state) in frozenStates {
                latest.listStates[id] = state
            }
        }

        #if canImport(OSLog)
        AspisLog.updater.info("Lists checked: updated=\(outcomes.values.count(where: \.isUpdate), privacy: .public) failed=\(failedCount, privacy: .public)")
        #endif
        return outcomes
    }

    // MARK: - Private Helpers

    private struct FetchTarget: Sendable {
        let id: String
        let urls: [URL]
        let defaultIntervalSeconds: TimeInterval
        let isBuiltIn: Bool
    }

    /// What one sync looks for, the same for each of its lists.
    private struct ListCheck: Sendable {
        let now: Date
        let forcesFullCheck: Bool
        let skipsRecentlyChecked: Bool
        let differentialOnly: Bool
        let networks: AllowedNetworks
        let patchBundles: PatchBundles
    }

    /// Waiting for the servers takes most of a check, so a few lists are checked side by side.
    private static let maxListsAtOnce = 4

    private func bringUpToDate(
        _ target: FetchTarget,
        state initialState: ListSyncState,
        check: ListCheck
    ) async throws -> (outcome: ListFetchOutcome, state: ListSyncState) {
        try Task.checkCancellation()

        var state = initialState
        let now = check.now
        let localText = await store.loadRawFilterList(listID: target.id)
        let hasLocalFile = localText != nil
        // A copy from a URL the catalog no longer uses may have different content.
        let isFromCurrentSource = target.urls.contains { $0.absoluteString == state.sourceURLString }

        if check.skipsRecentlyChecked && hasLocalFile && isFromCurrentSource && state.isFresh(at: now) {
            return (.skippedFresh, state)
        }
        if check.skipsRecentlyChecked && state.isInFailureBackoff(at: now) {
            return (.skippedBackoff, state)
        }

        state.lastCheckedAt = now

        // Patches keep a list current between full downloads. Once the list itself has expired,
        // fetch it in full, unless only patches are allowed right now.
        if !check.forcesFullCheck,
           isFromCurrentSource,
           state.isFullListFresh(at: now) || check.differentialOnly,
           let localText,
           let sourceURL = state.sourceURLString.flatMap(URL.init(string:)),
           let patchOutcome = try await applyPublishedPatches(
               targetID: target.id,
               localText: localText,
               sourceURL: sourceURL,
               defaultIntervalSeconds: target.defaultIntervalSeconds,
               patchBundles: check.patchBundles,
               state: &state,
               now: now
           )
        {
            return (patchOutcome, state)
        }

        // iOS gives a short refresh in the background 30 seconds, too little for a whole list. The next longer one gets it.
        if check.differentialOnly && hasLocalFile {
            return (.skippedDeferredFullDownload, state)
        }

        let outcome = try await fetchWithMirrors(
            targetID: target.id,
            urls: target.urls,
            localText: localText,
            requiresExpandedIncludes: target.isBuiltIn,
            defaultIntervalSeconds: target.defaultIntervalSeconds,
            networks: check.networks,
            isConditional: !check.forcesFullCheck,
            state: &state,
            now: now
        )
        return (outcome, state)
    }

    /// Saves the state of a list as soon as its file changed. If the sync is stopped before it
    /// compiles, the state still describes the file, and the missing revision causes a compile.
    private func recordChangedList(_ state: ListSyncState) async throws {
        try await store.mutateConfiguration { latest in
            latest.listStates[state.listID] = state
            latest.compilerRevision = nil
        }
    }

    /// What a finished compile adds to the stored state.
    private struct CompileRecord: Sendable {
        let report: CompilationReport
        let changedSlots: [ContentBlockerSlot]
        let slotHashes: [ContentBlockerSlot: String]
        let webExtensionBundleHash: String
        let dnsBlocklistHash: String
        let choices: String
        /// The copies of the lists that were compiled.
        let lists: [String: String]

        func apply(to config: inout AspisConfiguration) {
            for (slot, hash) in slotHashes {
                if changedSlots.contains(slot) || config.compiledSlotHashes[slot] != hash {
                    config.reloadedSlotHashes.removeValue(forKey: slot)
                }
                config.compiledSlotHashes[slot] = hash
            }
            config.webExtensionBundleHash = webExtensionBundleHash
            config.dnsBlocklistHash = dnsBlocklistHash
            config.lastCompilationReport = report
            // A list that arrived meanwhile is not in these rules.
            config.compilerRevision = lists == config.listContents ? CompiledRulesRevision.current : nil
            config.compiledChoices = choices
        }
    }

    /// Upstream publishes a few patches a day and deletes them after about a week.
    private static let maxPatchesPerSync = 24

    /// Brings a list up to date by applying published patches until there is no newer one.
    ///
    /// Returns `nil` when patching cannot answer whether the list is current, so the caller has to
    /// fetch it in full. Only checksum-verified text is ever stored.
    private func applyPublishedPatches(
        targetID: String,
        localText: String,
        sourceURL: URL,
        defaultIntervalSeconds: TimeInterval,
        patchBundles: PatchBundles,
        state: inout ListSyncState,
        now: Date
    ) async throws -> ListFetchOutcome? {
        var text = localText
        var patchBytes = 0
        var appliedPatches = 0
        var isUpToDate = false
        var diffPath = state.diffPath

        patching: while appliedPatches < Self.maxPatchesPerSync {
            try Task.checkCancellation()
            let step = try await nextPatchStep(
                for: text,
                diffPath: diffPath,
                sourceURL: sourceURL,
                patchBundles: patchBundles
            )
            switch step {
            case .patched(let newText, let bytes):
                text = newText
                patchBytes += bytes
                appliedPatches += 1
                let nextPath = FilterListMetadata(of: newText).diffPath
                if nextPath == diffPath { break patching }
                diffPath = nextPath
            case .upToDate:
                isUpToDate = true
                break patching
            case .unusable:
                break patching
            }
        }

        // Upstream deletes old patches, so once the list has expired a missing patch proves nothing.
        guard appliedPatches > 0 || (isUpToDate && state.isFullListFresh(at: now)) else { return nil }

        let metadata = FilterListMetadata(of: text)
        let recheckInterval = metadata.diffExpiresSeconds ?? min(defaultIntervalSeconds, 21_600)
        state.diffExpiresAt = now.addingTimeInterval(recheckInterval)
        state.clearFailures()

        // `expiresAt` stays as it is here: a list that never gets a patch is still fetched in full
        // once it expires.
        guard appliedPatches > 0 else { return .unchangedContent }

        let data = Data(text.utf8)
        try await store.saveRawFilterList(text, listID: targetID)
        state.adopt(metadata, defaultIntervalSeconds: defaultIntervalSeconds, now: now)
        state.etag = nil
        state.lastModified = nil
        state.etagOriginURLString = nil
        state.contentSHA256 = data.sha256Hex
        state.byteCount = data.count
        state.lastUpdatedAt = now
        state.lastUpdateWasDifferential = true
        return .patchedDifferentially(patchBytes: patchBytes, resultingBytes: data.count)
    }

    private enum PatchStep {
        case patched(text: String, bytes: Int)
        case upToDate
        case unusable
    }

    private func nextPatchStep(
        for text: String,
        diffPath: String?,
        sourceURL: URL,
        patchBundles: PatchBundles
    ) async throws -> PatchStep {
        guard let ref = DifferentialPatcher.parseDiffReference(diffPath: diffPath, sourceURL: sourceURL) else {
            return .unusable
        }
        switch try await patchBundles.bundle(at: ref.patchURL) {
        case .notPublished:
            return .upToDate
        case .unavailable:
            return .unusable
        case .published(let bundleText, let bytes):
            switch DifferentialPatcher.extractPatchBlock(from: bundleText, patchName: ref.patchName) {
            case .unchangedInBundle:
                return .upToDate
            case .invalidPatchFile:
                return .unusable
            case .found(let block):
                let patched = try? DifferentialPatcher.applyRCSPatch(
                    baseText: text,
                    commands: block.commands,
                    expectedSHA1Prefix: block.expectedSHA1Prefix
                )
                return patched.map { .patched(text: $0, bytes: bytes) } ?? .unusable
            }
        }
    }

    private func fetchWithMirrors(
        targetID: String,
        urls: [URL],
        localText: String?,
        requiresExpandedIncludes: Bool,
        defaultIntervalSeconds: TimeInterval,
        networks: AllowedNetworks,
        isConditional: Bool,
        state: inout ListSyncState,
        now: Date
    ) async throws -> ListFetchOutcome {
        var lastErrorDescription = "No valid HTTPS URL configured."
        // A server that keeps sending a much shorter list probably means it.
        let acceptsShortList = state.shortAnswerCount >= 5
        var gotShortAnswer = false

        for url in urls {
            try Task.checkCancellation()

            // Only send ETag / If-Modified-Since when contacting the exact origin URL that issued them
            // so conditional headers never leak or misfire across different mirrors/CDNs, and only
            // while the copy they describe exists: a 304 cannot restore a missing file.
            let isMatchingOrigin = isConditional && localText != nil
                && (state.etagOriginURLString ?? state.sourceURLString) == url.absoluteString
            let requestETag = isMatchingOrigin ? state.etag : nil
            let requestLastModified = isMatchingOrigin ? state.lastModified : nil

            do {
                let result = try await httpClient.fetch(
                    url: url,
                    etag: requestETag,
                    lastModified: requestLastModified,
                    networks: networks
                )

                if result.statusCode == 304 {
                    let preservedExpiry = state.parsedExpiresSeconds ?? defaultIntervalSeconds
                    state.etag = result.etag ?? requestETag
                    state.lastModified = result.lastModified ?? requestLastModified
                    state.etagOriginURLString = url.absoluteString
                    state.expiresAt = now.addingTimeInterval(preservedExpiry)
                    if state.diffExpiresAt != nil {
                        state.diffExpiresAt = now.addingTimeInterval(min(preservedExpiry, 21_600))
                    }
                    state.clearFailures()
                    state.shortAnswerCount = 0
                    return .notModified304
                }

                guard let text = String(data: result.data, encoding: .utf8) else {
                    lastErrorDescription = "Response was not valid UTF-8."
                    continue
                }

                let sha = result.data.sha256Hex
                // Compared with the copy itself, which can be damaged, and not with what is stored about it.
                let isSameContent = localText.map { Data($0.utf8) == result.data } ?? false
                if !isSameContent,
                   let rejection = FilterListContentCheck.rejection(
                       of: text,
                       replacing: localText,
                       requiresExpandedIncludes: requiresExpandedIncludes,
                       acceptsShortList: acceptsShortList
                   )
                {
                    lastErrorDescription = rejection.localizedDescription
                    if case .suspiciouslyShort = rejection { gotShortAnswer = true }
                    continue
                }

                let metadata = FilterListMetadata(of: text)
                state.etag = result.etag
                state.lastModified = result.lastModified
                state.etagOriginURLString = url.absoluteString
                state.sourceURLString = url.absoluteString
                state.adopt(metadata, defaultIntervalSeconds: defaultIntervalSeconds, now: now)
                state.diffExpiresAt = metadata.diffExpiresSeconds.map { now.addingTimeInterval($0) }
                state.clearFailures()
                state.shortAnswerCount = 0
                state.contentSHA256 = sha

                if isSameContent {
                    return .unchangedContent
                }

                try await store.saveRawFilterList(text, listID: targetID)
                state.byteCount = result.data.count
                state.lastUpdatedAt = now
                state.lastUpdateWasDifferential = false
                return .updated(bytes: result.data.count)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastErrorDescription = error.localizedDescription
            }
        }

        state.lastError = lastErrorDescription
        state.shortAnswerCount = gotShortAnswer ? state.shortAnswerCount + 1 : 0
        state.consecutiveFailures += 1
        state.nextRetryAfter = now.addingTimeInterval(
            ListSyncState.failureBackoffInterval(forFailureCount: state.consecutiveFailures)
        )
        return .failed(lastErrorDescription)
    }

    /// Beside this actor, which compiles the web extension's rules meanwhile.
    private nonisolated static func compileForSafari(_ lists: [ParsedFilterList], paused: [ContentBlockerSlot: [String]], now: Date) async -> CompilationOutput {
        SafariRuleCompiler().compile(parsedLists: lists, paused: paused, now: now)
    }

    private func compileAndPersist(
        config: AspisConfiguration,
        forceReloadAll: Bool,
        now: Date
    ) async throws -> CompileRecord {
        // Safari has to load a slot again if its file was missing, even when the content is the same.
        let filesWereComplete = await store.hasAllCompiledFiles()
        let reloadAll = forceReloadAll || !filesWereComplete
        var texts: [(text: String, id: String, slot: ContentBlockerSlot)] = []

        // 1. Enabled built-in lists (preferring downloaded copy, falling back to bundled offline starter)
        for builtIn in catalog where config.enabledListIDs.contains(builtIn.id) {
            let cached = await store.loadRawFilterList(listID: builtIn.id)
            if let text = cached ?? builtIn.bundledFallbackName.flatMap(BundledStarterLists.load) {
                texts.append((text, builtIn.id, builtIn.slot))
            }
        }

        // 2. Enabled custom subscriptions
        for custom in config.activeSubscriptions {
            if let text = await store.loadRawFilterList(listID: custom.listID) {
                texts.append((text, custom.listID, custom.slot))
            }
        }

        // 3. The user's own uBO rules, in the Custom slot
        let trimmedCustom = config.activeRulesText
        if !trimmedCustom.isEmpty {
            texts.append((trimmedCustom, ParsedFilterList.ownRulesID, .custom))
        }

        let parsedLists = texts.concurrentMap { [parser] in parser.parse($0.text, listID: $0.id, slot: $0.slot) }

        async let safariOutput = Self.compileForSafari(parsedLists, paused: config.exemptions.bySlot, now: now)

        let starterExtra = BundledStarterLists.webExtensionStarterBaseline()
            .map { parser.parse($0, listID: "starter-extra", slot: .custom) }
        let webExtBundle = WebExtensionCompiler().compile(
            parsedLists: [starterExtra].compactMap(\.self) + parsedLists,
            allowlistedDomains: config.exemptions.websites(without: .links),
            enableBaselineTrackingCleanup: config.webExtensionSettings.enableTrackingParamStripping,
            now: now
        )
        _ = try await store.saveWebExtensionBundle(webExtBundle)
        let output = await safariOutput

        var combinedDNSDomains = output.dnsDomains
        for customBlocked in config.dnsShieldSettings.customBlockedDomains {
            let clean = DNSDomainListCodec.normalizeDomain(customBlocked)
            // The extensions read names with a `*` from the settings; the table is only for whole names.
            if !clean.isEmpty, !DNSNames.isPattern(clean) { combinedDNSDomains.insert(clean) }
        }
        // Not the paused websites: the extensions read them from the settings, and here they would stay after someone resumes one in Safari.
        let allowedDNSSet = Set(
            config.dnsShieldSettings.customAllowedDomains
                .map(DNSDomainListCodec.normalizeDomain)
                .filter { !$0.isEmpty && !DNSNames.isPattern($0) }
        ).union(output.dnsAllowedDomains)

        let binaryTable = DNSBlocklistMatcher.serializeBinaryTable(
            blocked: combinedDNSDomains,
            allowed: allowedDNSSet
        )
        _ = try await store.saveDNSBlocklistBinary(binaryTable.data)
        _ = try await store.saveDNSBlocklist(combinedDNSDomains)

        var changedSlots: [ContentBlockerSlot] = []
        var newSlotHashes: [ContentBlockerSlot: String] = [:]
        for slot in ContentBlockerSlot.allCases {
            guard let payload = output.payloads[slot] else { continue }
            let previousHash = config.compiledSlotHashes[slot]
            _ = try await store.saveCompiledSlot(payload)
            if reloadAll || previousHash != payload.sha256 {
                changedSlots.append(slot)
            }
            newSlotHashes[slot] = payload.sha256
        }

        var enrichedReport = output.report
        enrichedReport.activeScriptletRules = webExtBundle.activeScriptletCount
        enrichedReport.activeProceduralRules = webExtBundle.activeProceduralCount
        enrichedReport.dnrRemoveParamRules = webExtBundle.dnrRuleCount
        enrichedReport.webExtensionBundleSHA256 = webExtBundle.sha256

        return CompileRecord(
            report: enrichedReport,
            changedSlots: changedSlots,
            slotHashes: newSlotHashes,
            webExtensionBundleHash: webExtBundle.sha256,
            dnsBlocklistHash: binaryTable.sha256Hex,
            choices: config.ruleChoicesFingerprint,
            lists: config.listContents
        )
    }
}

private extension AspisConfiguration {
    /// Names the copy of each list that is on this device.
    var listContents: [String: String] { listStates.compactMapValues(\.contentSHA256) }
}

private extension ListSyncState {
    mutating func clearFailures() {
        lastError = nil
        consecutiveFailures = 0
        nextRetryAfter = nil
    }

    /// Takes over what the header of a new copy says.
    mutating func adopt(_ metadata: FilterListMetadata, defaultIntervalSeconds: TimeInterval, now: Date) {
        let expiry = metadata.expiresSeconds ?? defaultIntervalSeconds
        parsedExpiresSeconds = expiry
        expiresAt = now.addingTimeInterval(expiry)
        diffPath = metadata.diffPath
        title = metadata.title ?? title
        version = metadata.version ?? version
    }
}

/// Answer for one patch URL.
private enum PatchBundle: Sendable {
    case published(text: String, bytes: Int)
    /// 404: the list version that would use this patch is still the newest one.
    case notPublished
    case unavailable
}

/// The patches of one sync. Lists published together share them, so each is asked for once.
private actor PatchBundles {
    private let client: any HTTPFetching
    private let networks: AllowedNetworks
    private var requests: [URL: Task<PatchBundle, any Error>] = [:]

    init(client: any HTTPFetching, networks: AllowedNetworks) {
        self.client = client
        self.networks = networks
    }

    func bundle(at url: URL) async throws -> PatchBundle {
        let request = requests[url] ?? Task { [client, networks] in
            try await Self.fetch(url, client: client, networks: networks)
        }
        requests[url] = request
        // The lists of a sync are only ever stopped together, so none loses a patch it still waits for.
        return try await withTaskCancellationHandler { try await request.value } onCancel: { request.cancel() }
    }

    private static func fetch(_ url: URL, client: any HTTPFetching, networks: AllowedNetworks) async throws -> PatchBundle {
        do {
            let result = try await client.fetch(url: url, etag: nil, lastModified: nil, networks: networks)
            guard result.statusCode == 200, let text = String(data: result.data, encoding: .utf8) else { return .unavailable }
            return .published(text: text, bytes: result.data.count)
        } catch is CancellationError {
            throw CancellationError()
        } catch HTTPClientError.unexpectedStatus(404) {
            return .notPublished
        } catch {
            return .unavailable
        }
    }
}
