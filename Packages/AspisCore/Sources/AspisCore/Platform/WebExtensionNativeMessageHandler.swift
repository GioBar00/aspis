// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
import SafariServices

/// Lightweight Sendable box for JSON-safe dictionary values (`String`, `Int`, `Bool`, arrays, dicts)
/// crossing the actor boundary into `NSExtensionContext` without redundant JSON serialization passes.
public struct NativeJSONResponse: @unchecked Sendable {
    public let dictionary: [String: Any]
    public init(_ dictionary: [String: Any]) {
        self.dictionary = dictionary
    }
}

/// Handles native messages (`browser.runtime.sendNativeMessage`) between the Safari Web Extension
/// ("Aspis: Extra") and the shared App Group container (`group.dev.barbiero.aspis`).
///
/// Designed for iOS/macOS `.appex` memory budgets:
/// - Checks `config.webExtensionBundleHash` before reading `web-extension-rules.json`.
/// - Streams raw bundle JSON directly via `JSONSerialization` (1 pass instead of 4× re-encoding).
/// - Incrementally patches compiled slot JSONs and Layer 2 bundle on `toggleAllowlist` and
///   `addCustomRule` in <5 ms / <5 MB instead of re-parsing 200k+ filter lines inside `.appex`.
/// - Enforces strict `RuleSuggestionValidator` + hostname scoping on extension & AI rules.
public actor WebExtensionNativeMessageHandler {
    private let store: any AspisStoring
    private let updater: SmartListUpdater
    private let safariCoordinator: any SafariBlockerCoordinating
    private let buildFlavor: BuildFlavor
    private let features: Set<BuildFeature>
    private let aiAssistant: LocalAIAssistant
    private let updatesLists: Bool
    private let sponsorParts: SponsorPartsService
    private let videoDislikes: VideoDislikesService
    private let videoTitles: VideoTitlesService

    /// On the Mac the lists are also updated from here, since the app's own schedule stops when it is closed.
    /// iOS gives extensions too little memory to compile the lists, and runs the app in the background instead.
    public static var canUpdateLists: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    public init(
        store: any AspisStoring = AspisStore(),
        safariCoordinator: any SafariBlockerCoordinating = SafariServicesBlockerCoordinator(),
        buildFlavor: BuildFlavor = .current,
        features: Set<BuildFeature> = BuildFeature.included,
        aiAssistant: LocalAIAssistant = LocalAIAssistant(),
        httpClient: any HTTPFetching = EphemeralHTTPSClient(),
        updatesLists: Bool = WebExtensionNativeMessageHandler.canUpdateLists
    ) {
        self.store = store
        self.updater = SmartListUpdater(store: store, httpClient: httpClient)
        self.updatesLists = updatesLists
        self.sponsorParts = SponsorPartsService(httpClient: httpClient)
        self.videoDislikes = VideoDislikesService(httpClient: httpClient)
        self.videoTitles = VideoTitlesService(httpClient: httpClient)
        self.safariCoordinator = safariCoordinator
        self.buildFlavor = buildFlavor
        self.features = features
        self.aiAssistant = aiAssistant
    }

    /// Processes a native message and returns a JSON-compatible dictionary directly (avoids double serialization in XPC).
    public func handleMessageResponse(_ message: [String: String]) async -> NativeJSONResponse {
        do {
            return NativeJSONResponse(try await answer(to: message))
        } catch {
            return NativeJSONResponse(["ok": false, "error": error.localizedDescription])
        }
    }

    private func answer(to message: [String: String]) async throws -> [String: Any] {
        func field(_ name: String) -> String { message[name] ?? "" }

        switch field("action") {
        case "getBundle":
            if message["everyWebsite"] == "true", await store.loadConfiguration().extraRunsOnEveryWebsite == false {
                _ = try? await store.mutateConfiguration { $0.extraRunsOnEveryWebsite = true }
            }
            return await handleGetBundle(currentHash: field("currentHash"))
                .merging(["listsAreDue": updatesLists ? await updater.listsAreDue() : false]) { $1 }

        case "updateLists":
            return try await handleUpdateLists()

        case "toggleAllowlist":
            return try await handleToggleAllowlist(rawDomain: field("domain"))

        case "turnBlockingOn":
            return try await handleTurnBlockingOn()

        case "setAddOn":
            return try await handleSetAddOn(setting: field("setting"), isOn: message["isOn"] == "true")

        case "addCustomRule":
            return try await handleAddCustomRule(rawRule: field("rule"), hostname: field("hostname"))

        case "hiddenParts":
            let parts = await store.loadConfiguration().hiddenParts(on: Self.normalizeDomain(field("hostname")))
            return ["ok": true, "parts": parts.map { ["rule": $0.rule, "selector": $0.selector] }]

        case "showHiddenPart":
            return try await handleShowHiddenPart(rule: field("rule"), hostname: field("hostname"))

        case "classifyElements":
            return await handleClassifyElements(hostname: field("hostname"), candidatesJSON: message["candidatesJSON"] ?? "[]")

        case "sponsorParts":
            return try await handleSponsorParts(videoID: field("videoID"), length: Double(field("length")) ?? 0)

        case "dislikes":
            return try await handleDislikes(videoID: field("videoID"))

        case "videoTitles":
            return await handleVideoTitles(videoIDs: field("videoIDs").components(separatedBy: ","))

        case "openAdvancedSettings":
            #if os(macOS)
            return ["ok": await AspisLink.openInContainingApp(AspisLink.advancedMode)]
            #else
            return ["ok": false] // An extension cannot open its app on iOS. The popup follows the link itself.
            #endif

        case let action:
            return ["ok": false, "error": "Unsupported native action: \(action)"]
        }
    }

    // MARK: - Actions

    /// The extension asks for this when `getBundle` said that lists are due. Another process updating at the
    /// same time is harmless: every file is replaced as a whole.
    private func handleUpdateLists() async throws -> [String: Any] {
        guard updatesLists, await updater.listsAreDue() else { return ["ok": true, "updated": false] }
        let summary = try await updater.syncAndCompile(.automatic)
        let config = await store.loadConfiguration()
        await safariCoordinator.reload(config.slotsToReload(changed: summary.changedSlots), recordingIn: store)
        return ["ok": true, "updated": summary.updatedCount > 0]
    }

    /// The settings, if this add-on is on and part of this build. Read for each question, so that switching it off ends them at once.
    private func settings(ifOn addOn: AddOn) async -> AddOnSettings? {
        let addOns = await store.loadConfiguration().addOns.limited(to: features)
        return addOns[addOn] ? addOns : nil
    }

    /// From the popup, on a website where the add-on runs. No rule depends on it, so there is nothing to reload in Safari.
    private func handleSetAddOn(setting: String, isOn: Bool) async throws -> [String: Any] {
        guard let addOn = AddOn.included(in: features).first(where: { $0.extensionSetting == setting }) else {
            return ["ok": false, "error": "Unknown add-on."]
        }
        try await store.mutateConfiguration { $0.addOns[addOn] = isOn }
        BlockingSwitchNotice.post() // The app may show the switch right now.
        return ["ok": true]
    }

    private static let addOnIsOff: [String: any Sendable] = ["ok": false, "error": "The add-on is off."]

    private func handleDislikes(videoID: String) async throws -> [String: Any] {
        guard await settings(ifOn: .showDislikes) != nil else { return Self.addOnIsOff }
        let dislikes = try await videoDislikes.dislikes(videoID: videoID)
        return ["ok": true, "dislikes": dislikes.map { $0 as Any } ?? NSNull()]
    }

    private func handleVideoTitles(videoIDs: [String]) async -> [String: Any] {
        guard await settings(ifOn: .betterTitles) != nil else { return Self.addOnIsOff }
        return ["ok": true, "titles": await videoTitles.titles(videoIDs: videoIDs)]
    }

    private func handleSponsorParts(videoID: String, length: Double) async throws -> [String: Any] {
        guard let addOns = await settings(ifOn: .skipSponsors) else { return Self.addOnIsOff }
        let parts = try await sponsorParts.parts(videoID: videoID, length: length, categories: addOns.skippedCategories)
        return [
            "ok": true,
            "parts": parts.skips.map { ["start": $0.start, "end": $0.end, "category": $0.category.rawValue] },
            "marks": parts.marks.map { ["start": $0.start, "end": $0.end, "color": String(format: "#%06x", $0.category.color)] }
        ]
    }

    private func handleGetBundle(currentHash: String) async -> [String: Any] {
        var config = await store.loadConfiguration()

        // Fast path: check `config.webExtensionBundleHash` BEFORE loading/decoding `web-extension-rules.json`!
        if !currentHash.isEmpty,
           let savedHash = config.webExtensionBundleHash,
           savedHash == currentHash
        {
            return makeBundleMetadataResponse(
                config: config,
                hash: savedHash,
                unchanged: true,
                bundleObject: nil,
                reportCounts: nil
            )
        }

        var rawBundleData = await store.loadWebExtensionBundleData()

        // Ensure bundled starter Layer 1 + Layer 2 rules exist on first-ever cold launch before main app ran.
        if rawBundleData == nil {
            _ = try? await updater.compileLocal(forceReloadAll: false)
            config = await store.loadConfiguration()
            rawBundleData = await store.loadWebExtensionBundleData()
        }

        guard let rawBundleData,
              let bundleObject = try? JSONSerialization.jsonObject(with: rawBundleData) as? [String: Any]
        else {
            return makeBundleMetadataResponse(
                config: config,
                hash: "empty",
                unchanged: currentHash == "empty",
                bundleObject: nil,
                reportCounts: (0, 0, 0)
            )
        }

        let bundleHash = (bundleObject["sha256"] as? String) ?? config.webExtensionBundleHash ?? "empty"
        let counts = (
            scriptlets: (bundleObject["activeScriptletCount"] as? Int) ?? config.lastCompilationReport?.activeScriptletRules ?? 0,
            procedural: (bundleObject["activeProceduralCount"] as? Int) ?? config.lastCompilationReport?.activeProceduralRules ?? 0,
            dnr: (bundleObject["dnrRuleCount"] as? Int) ?? config.lastCompilationReport?.dnrRemoveParamRules ?? 0
        )

        let unchanged = !currentHash.isEmpty && currentHash == bundleHash
        return makeBundleMetadataResponse(
            config: config,
            hash: bundleHash,
            unchanged: unchanged,
            bundleObject: unchanged ? nil : bundleObject,
            reportCounts: counts
        )
    }

    private func makeBundleMetadataResponse(
        config: AspisConfiguration,
        hash: String,
        unchanged: Bool,
        bundleObject: [String: Any]?,
        reportCounts: (scriptlets: Int, procedural: Int, dnr: Int)?
    ) -> [String: Any] {
        let extra = config.effectiveWebExtensionSettings
        let addOns = config.addOns.limited(to: features)
        var settingsDict: [String: Any] = [
            "isBlockingOn": config.isBlockingOn,
            "enableScriptlets": extra.enableScriptlets,
            "enableProceduralCosmetics": extra.enableProceduralCosmetics,
            "enableTrackingParamStripping": extra.enableTrackingParamStripping,
            "showBadgeCounts": extra.showBadgeCounts,
            "theme": config.interfaceSettings.theme.rawValue,
            "isAdvanced": config.interfaceSettings.isAdvanced,
            "aiEnabled": config.aiSettings.isEnabled,
            "allowWebExtensionPageScan": config.aiSettings.isEnabled && config.aiSettings.allowWebExtensionPageScan
        ]
        for addOn in AddOn.allCases { settingsDict[addOn.extensionSetting] = addOns[addOn] }

        let report = config.lastCompilationReport
        var response: [String: Any] = [
            "ok": true,
            "hash": hash,
            "unchanged": unchanged,
            "buildFlavor": buildFlavor.rawValue,
            "allowlistedDomains": config.allowlistedDomains,
            "settings": settingsDict,
            "totalNativeRules": report?.totalNativeRules ?? 0,
            "activeScriptletRules": reportCounts?.scriptlets ?? report?.activeScriptletRules ?? 0,
            "activeProceduralRules": reportCounts?.procedural ?? report?.activeProceduralRules ?? 0,
            "dnrRemoveParamRules": reportCounts?.dnr ?? report?.dnrRemoveParamRules ?? 0
        ]
        if let bundleObject {
            response["bundle"] = bundleObject
        }
        return response
    }

    /// The app starts the DNS Shield again, now or when it is next opened: an extension cannot.
    private func handleTurnBlockingOn() async throws -> [String: Any] {
        let config = try await store.mutateConfiguration { config in
            config.isBlockingOn = true
            return config
        }
        let isReloaded = await reloadInSafari(config.slotsPendingSafariReload)
        BlockingSwitchNotice.post()
        return ["ok": true, "reloadFailed": !isReloaded]
    }

    private func handleToggleAllowlist(rawDomain: String) async throws -> [String: Any] {
        let normalized = Self.normalizeDomain(rawDomain)
        guard !normalized.isEmpty else {
            return ["ok": false, "error": "Invalid domain."]
        }

        // Cross-process flock-protected mutation + ancestor-domain unpausing:
        // If `example.com` is allowlisted and user toggles `sub.example.com`, remove `example.com`
        // so subdomains are never trapped permanently paused!
        let mutation: (oldAllowlist: [String], newAllowlist: [String], isNowAllowlisted: Bool, removed: [String]) =
            try await store.mutateConfiguration { config in
                let previous = config.allowlistedDomains
                let matching = previous.filter { entry in
                    DomainNormalizer.domain(normalized, matchesScope: entry)
                }
                if !matching.isEmpty {
                    let matchingSet = Set(matching)
                    config.allowlistedDomains.removeAll { matchingSet.contains($0) }
                    return (previous, config.allowlistedDomains, false, matching)
                } else {
                    config.allowlistedDomains.append(normalized)
                    config.allowlistedDomains.sort()
                    return (previous, config.allowlistedDomains, true, [])
                }
            }

        let changedSlots = try await patchAllowlistIncrementallyOrCompile(
            oldAllowlist: mutation.oldAllowlist,
            newAllowlist: mutation.newAllowlist
        )
        return [
            "ok": true,
            "reloadFailed": await reloadInSafari(changedSlots) == false,
            "domain": normalized,
            "isAllowlisted": mutation.isNowAllowlisted,
            "removedDomains": mutation.removed
        ]
    }

    private func handleAddCustomRule(
        rawRule: String,
        hostname: String
    ) async throws -> [String: Any] {
        let trimmed = rawRule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= 2_048,
              !trimmed.contains("\n"),
              !trimmed.contains("\r")
        else {
            return ["ok": false, "error": "Rule must be a single non-empty line."]
        }

        // Enforce strict security validation on every extension-submitted rule:
        // - Forbid scriptlets from extension messages (never let picker/web context inject scriptlets)
        // - Enforce cosmetic-only + hostname scoping when `hostname` is supplied
        // - Always ban wildcards (`*`, `@@*`, `##*`), TLD-only blocks, bare HTML tags, invalid CSS
        let host = Self.normalizeDomain(hostname)
        guard hostname.isEmpty || !host.isEmpty else {
            return ["ok": false, "error": "Invalid tab hostname."]
        }

        let validated = RuleSuggestionValidator.validate(
            rawRule: trimmed,
            rationale: "extension-custom-rule",
            requiredHostname: host.isEmpty ? nil : host,
            cosmeticOnly: !host.isEmpty,
            allowScriptlets: false
        )
        guard validated.isValid else {
            var reason = "Rule was rejected by Aspis validator."
            if case .invalid(let detail) = validated.layer { reason = detail }
            return ["ok": false, "refused": true, "error": reason]
        }

        let usedOwnRules = try await store.mutateConfiguration { config -> Bool in
            let usedOwnRules = config.usesOwnRules
            config.usesOwnRules = true // Whoever hides a part wants it gone.
            let existingLines = Set(
                config.customRulesText
                    .split(whereSeparator: \.isNewline)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
            )
            if !existingLines.contains(trimmed) {
                if !config.customRulesText.isEmpty, !config.customRulesText.hasSuffix("\n") {
                    config.customRulesText += "\n"
                }
                config.customRulesText += trimmed
            }
            return usedOwnRules
        }

        let changedSlots = usedOwnRules
            ? try await patchCustomRuleIncrementallyOrCompile(ruleText: trimmed)
            : try await updater.compileLocal().changedSlots
        return ["ok": true, "reloadFailed": await reloadInSafari(changedSlots) == false, "rule": trimmed]
    }

    private func handleShowHiddenPart(rule: String, hostname: String) async throws -> [String: Any] {
        let host = Self.normalizeDomain(hostname)
        let part = try await store.mutateConfiguration { config -> HiddenPart? in
            let part = config.hiddenParts(on: host).first { $0.rule == rule }
            if let part { config.showAgain(part) }
            return part
        }
        guard let part else { return ["ok": false, "error": "This part is not hidden."] }
        let changedSlots = try await unpatchHiddenPartOrCompile(part)
        return ["ok": true, "reloadFailed": await reloadInSafari(changedSlots) == false]
    }

    /// Reloads the slots and records those Safari took, so the app does not reload them again. Returns false
    /// if Safari still uses old rules; the app retries those slots when it next opens or syncs. A blocker
    /// that is turned off in Safari uses no rules at all, so it does not count.
    private func reloadInSafari(_ slots: [ContentBlockerSlot]) async -> Bool {
        guard !slots.isEmpty else { return true }
        let failures = await safariCoordinator.reload(slots, recordingIn: store)
        for slot in failures.keys where await safariCoordinator.state(for: slot) != .disabled {
            return false
        }
        return true
    }

    private func handleClassifyElements(hostname: String, candidatesJSON: String) async -> [String: Any] {
        let config = await store.loadConfiguration()
        guard config.aiSettings.isEnabled && config.aiSettings.allowWebExtensionPageScan else {
            return [
                "ok": false,
                "disabled": true,
                "error": "On-device Smart AI Scan is disabled in Aspis Settings."
            ]
        }

        let normalizedHost = Self.normalizeDomain(hostname)
        guard !normalizedHost.isEmpty else {
            return ["ok": false, "error": "Invalid hostname."]
        }

        guard let data = candidatesJSON.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([DOMElementCandidate].self, from: data)
        else {
            return ["ok": false, "error": "Could not decode DOM element candidates."]
        }

        // Filter out bare-tag selectors and <form> elements before classification
        let safeCandidates = decoded.prefix(20).filter { candidate in
            let tag = candidate.tagName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let sel = candidate.selector.trimmingCharacters(in: .whitespacesAndNewlines)
            if tag == "form" || sel.isEmpty { return false }
            // Reject bare HTML tags like `div`, `section`, `aside`, `article`, `header`
            if sel.allSatisfy({ $0.isASCII && $0.isLetter }) { return false }
            return true
        }

        // Run deterministic rule-based DOM classification inside `.appex` to stay fast and well
        // within iOS/macOS Web Extension memory limits (never cold-load an LLM inside `.appex`).
        var appexAISettings = config.aiSettings
        appexAISettings.allowHeuristicFallback = true

        let batch = await aiAssistant.classifyElements(
            Array(safeCandidates),
            hostname: normalizedHost,
            settings: appexAISettings
        )

        // Defense-in-depth against indirect LLM prompt injection:
        // Re-validate EVERY suggested rule strictly as cosmetic-only and scoped to `normalizedHost`!
        let findings: [[String: Any]] = batch.actionableFindings.compactMap { finding in
            guard let suggestion = finding.suggestedRule, suggestion.isValid else { return nil }
            let hardened = RuleSuggestionValidator.validate(
                rawRule: suggestion.rule,
                rationale: finding.rationale,
                requiredHostname: normalizedHost,
                cosmeticOnly: true,
                allowScriptlets: false
            )
            guard hardened.isValid else { return nil }
            return [
                "selector": finding.candidate.selector,
                "category": finding.category.rawValue,
                "categoryLabel": finding.category.title,
                "confidence": finding.confidence,
                "rationale": finding.rationale,
                "suggestedRule": hardened.rule
            ]
        }

        return [
            "ok": true,
            "findings": findings
        ]
    }

    // MARK: - Fast Incremental Appex Patching (Avoids 200k-line Recompile & Jetsam OOM)

    /// Patches the trailing user allowlist rule inside existing compiled slot JSON files and
    /// updates DNR allowlists in `web-extension-rules.json` in <5 ms / <5 MB RAM.
    /// Falls back to `updater.compileLocal()` ONLY if compiled artifacts do not exist yet.
    private func patchAllowlistIncrementallyOrCompile(
        oldAllowlist: [String],
        newAllowlist: [String]
    ) async throws -> [ContentBlockerSlot] {
        // Verify existing compiled slots + Layer 2 bundle exist before attempting incremental patch
        var existingSlotRules: [ContentBlockerSlot: [SafariContentBlockerRule]] = [:]
        let decoder = JSONDecoder()
        for slot in ContentBlockerSlot.allCases {
            let url = await store.compiledSlotURL(for: slot)
            guard let data = try? Data(contentsOf: url),
                  let rules = try? decoder.decode([SafariContentBlockerRule].self, from: data)
            else {
                return try await updater.compileLocal(forceReloadAll: false).changedSlots
            }
            existingSlotRules[slot] = rules
        }
        guard let existingBundle = await store.loadWebExtensionBundle() else {
            return try await updater.compileLocal(forceReloadAll: false).changedSlots
        }

        let oldWebKitDomains = oldAllowlist.compactMap { DomainNormalizer.normalizeWebKitDomain($0) }.sorted()
        let newWebKitDomains = newAllowlist.compactMap { DomainNormalizer.normalizeWebKitDomain($0) }.sorted()
        let newAllowlistRule: SafariContentBlockerRule? = newWebKitDomains.isEmpty
            ? nil
            : SafariContentBlockerRule(
                trigger: .init(urlFilter: ".*", ifDomain: newWebKitDomains),
                action: .init(type: .ignorePreviousRules)
            )

        var updatedHashes: [ContentBlockerSlot: String] = [:]

        for slot in ContentBlockerSlot.allCases {
            var rules = existingSlotRules[slot] ?? []
            // Remove sentinel if present before mutating
            if rules.count == 1 && rules[0] == .inertSentinel {
                rules.removeAll()
            }
            // Strip trailing previous user allowlist rule if present
            if let last = rules.last,
               last.action.type == .ignorePreviousRules,
               last.trigger.urlFilter == ".*",
               last.trigger.resourceType == nil,
               last.trigger.loadType == nil,
               last.trigger.loadContext == nil,
               last.trigger.unlessDomain == nil,
               !oldWebKitDomains.isEmpty,
               last.trigger.ifDomain == oldWebKitDomains
            {
                rules.removeLast()
            }

            if let newAllowlistRule {
                if rules.count >= ContentBlockerSlot.maxRulesPerSlot {
                    rules.removeLast()
                }
                rules.append(newAllowlistRule)
            }

            let payload = CompiledSlotPayload(slot: slot, rules: rules)
            _ = try await store.saveCompiledSlot(payload)
            updatedHashes[slot] = payload.sha256
        }

        // Incrementally patch Layer 2 bundle DNR allowlist exclusions
        let patchedBundle = existingBundle.patchingAllowlist(
            oldAllowlist: oldAllowlist,
            newAllowlist: newAllowlist
        )
        _ = try await store.saveWebExtensionBundle(patchedBundle)

        try await store.mutateConfiguration { [updatedHashes] config in
            config.compiledSlotHashes.merge(updatedHashes) { $1 }
            config.webExtensionBundleHash = patchedBundle.sha256
        }

        return ContentBlockerSlot.allCases
    }

    /// Incrementally patches ONLY `.custom` slot JSON (for declarative cosmetic/network rules)
    /// and/or `web-extension-rules.json` (for procedural rules) without re-parsing all 9 filter lists.
    private func patchCustomRuleIncrementallyOrCompile(ruleText: String) async throws -> [ContentBlockerSlot] {
        let parsedDelta = FilterParser().parse(ruleText, listID: "user-custom-rules", slot: .custom)

        // If the rule is an exception (`@@` or `#@#`) that affects cross-slot rules, run full compile
        let isCrossSlotException = parsedDelta.networkRules.contains(where: { $0.isException || $0.isBadFilter })
            || parsedDelta.cosmeticRules.contains(where: \.isException)
            || parsedDelta.proceduralRules.contains(where: \.isException)
        if isCrossSlotException {
            return try await updater.compileLocal(forceReloadAll: false).changedSlots
        }

        let customURL = await store.compiledSlotURL(for: .custom)
        guard let existingCustomData = try? Data(contentsOf: customURL),
              var customRules = try? JSONDecoder().decode([SafariContentBlockerRule].self, from: existingCustomData),
              let existingBundle = await store.loadWebExtensionBundle()
        else {
            return try await updater.compileLocal(forceReloadAll: false).changedSlots
        }

        var newCustomHash: String?
        var newBundleHash: String?

        // 1. Patch Layer 1 `.custom` slot if the delta produced native Safari rules
        let deltaNative = SafariRuleCompiler().compile(parsedLists: [parsedDelta])
        if let deltaPayload = deltaNative.payloads[.custom],
           !deltaPayload.isSentinelOnly,
           let deltaRules = try? JSONDecoder().decode([SafariContentBlockerRule].self, from: deltaPayload.jsonData)
        {
            if customRules.count == 1 && customRules[0] == .inertSentinel {
                customRules.removeAll()
            }
            // Insert BEFORE any trailing `ignore-previous-rules` allowlist/document exception
            let insertIndex = customRules.firstIndex {
                $0.action.type == .ignorePreviousRules && $0.trigger.urlFilter == ".*"
            } ?? customRules.endIndex

            let existingSet = Set(customRules)
            let headroom = max(0, ContentBlockerSlot.maxRulesPerSlot - customRules.count)
            let newRules = deltaRules.filter { !existingSet.contains($0) }.prefix(headroom)
            if !newRules.isEmpty {
                customRules.insert(contentsOf: newRules, at: insertIndex)
                let payload = CompiledSlotPayload(slot: .custom, rules: customRules)
                _ = try await store.saveCompiledSlot(payload)
                newCustomHash = payload.sha256
            }
        }

        // 2. Patch Layer 2 `web-extension-rules.json` if the delta produced procedural rules
        if !parsedDelta.proceduralRules.isEmpty {
            let deltaBundle = WebExtensionCompiler().compile(
                parsedLists: [parsedDelta],
                enableBaselineTrackingCleanup: false
            )
            if deltaBundle.activeProceduralCount > 0 {
                let merged = existingBundle.mergingProcedural(from: deltaBundle)
                _ = try await store.saveWebExtensionBundle(merged)
                newBundleHash = merged.sha256
            }
        }

        if newCustomHash != nil || newBundleHash != nil {
            try await store.mutateConfiguration { [newCustomHash, newBundleHash] config in
                if let newCustomHash {
                    config.compiledSlotHashes[.custom] = newCustomHash
                }
                if let newBundleHash {
                    config.webExtensionBundleHash = newBundleHash
                }
            }
        }

        return newCustomHash == nil ? [] : [.custom]
    }

    /// Takes one selector out of the `.custom` slot, where it can share a rule with others of its website.
    private func unpatchHiddenPartOrCompile(_ part: HiddenPart) async throws -> [ContentBlockerSlot] {
        let parsed = FilterParser().parse(part.rule, listID: "user-custom-rules", slot: .custom)
        let customURL = await store.compiledSlotURL(for: .custom)
        guard let own = SafariRuleCompiler().compile(parsedLists: [parsed]).payloads[.custom],
              let hide = try? JSONDecoder().decode([SafariContentBlockerRule].self, from: own.jsonData).first,
              let shown = hide.action.selector.map(CSSSelectorValidator.splitList),
              let data = try? Data(contentsOf: customURL),
              var rules = try? JSONDecoder().decode([SafariContentBlockerRule].self, from: data),
              let index = rules.firstIndex(where: {
                  $0.trigger == hide.trigger
                      && Set(shown).isSubset(of: CSSSelectorValidator.splitList($0.action.selector ?? ""))
              })
        else {
            return try await updater.compileLocal(forceReloadAll: false).changedSlots
        }

        let others = CSSSelectorValidator.splitList(rules[index].action.selector ?? "").filter { !shown.contains($0) }
        if others.isEmpty {
            rules.remove(at: index)
        } else {
            rules[index] = SafariContentBlockerRule(
                trigger: hide.trigger,
                action: .init(type: .cssDisplayNone, selector: others.joined(separator: ", "))
            )
        }
        let payload = CompiledSlotPayload(slot: .custom, rules: rules)
        _ = try await store.saveCompiledSlot(payload)
        try await store.mutateConfiguration { $0.compiledSlotHashes[.custom] = payload.sha256 }
        return [.custom]
    }

    private static func normalizeDomain(_ raw: String) -> String {
        guard var cleaned = DomainNormalizer.normalizeDomain(raw, stripSchemeAndPath: true, allowIPv4: true) else {
            return ""
        }
        if cleaned.hasPrefix("www.") {
            let stripped = String(cleaned.dropFirst(4))
            if stripped.contains(".") { cleaned = stripped }
        }
        return cleaned
    }
}

/// Convenience helper invoked from `SafariWebExtensionHandler.beginRequest(with:)`.
public enum SafariWebExtensionBridge {
    private static let sharedHandler = WebExtensionNativeMessageHandler()

    public static func beginRequest(with context: NSExtensionContext) {
        let requestItem = context.inputItems.first as? NSExtensionItem
        let rawMessage = (requestItem?.userInfo?[SFExtensionMessageKey] as? [String: Any]) ?? [:]
        let sendableMessage = transferableMessage(rawMessage)

        final class LockedContext: @unchecked Sendable {
            let context: NSExtensionContext
            init(_ context: NSExtensionContext) { self.context = context }
        }
        let boxed = LockedContext(context)

        Task {
            // Single-pass direct dictionary handoff (eliminates redundant JSON encode/decode round-trip)
            let response = await sharedHandler.handleMessageResponse(sendableMessage)
            let responseItem = NSExtensionItem()
            responseItem.userInfo = [SFExtensionMessageKey: response.dictionary]
            boxed.context.completeRequest(returningItems: [responseItem], completionHandler: nil)
        }
    }

    /// The string fields of a message from the extension; anything else is dropped.
    public static func transferableMessage(_ dict: [String: Any]) -> [String: String] {
        dict.compactMapValues { $0 as? String }
    }
}
