// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
import SafariServices

/// An answer to Aspis: Extra. `Any` cannot be `Sendable`, but there are only texts, numbers, lists and dictionaries in it.
public struct NativeJSONResponse: @unchecked Sendable {
    public let dictionary: [String: Any]
    public init(_ dictionary: [String: Any]) {
        self.dictionary = dictionary
    }
}

/// Answers the messages of Aspis: Extra (`browser.runtime.sendNativeMessage`).
///
/// This runs in the extension's process, which iOS gives much less memory than an app, too little to read all lists. So a paused
/// website or a new rule changes the compiled files instead. A page has no way to send a message here, but a rule that comes
/// with one passes through `RuleSuggestionValidator` all the same.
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

        case "setPauseLength":
            return try await handleSetPauseLength(PauseLength(rawValue: field("length")), rawDomain: field("domain"))

        case "turnBlockingOn":
            return try await handleTurnBlockingOn()

        case "setAddOn":
            return try await handleSetAddOn(setting: field("setting"), isOn: message["isOn"] == "true")

        case "addCustomRule":
            return try await handleAddCustomRule(rawRule: field("rule"), hostname: field("hostname"), kind: field("kind"), text: field("text"))

        case "website":
            return await handleWebsite(DomainNormalizer.website(from: field("hostname")) ?? "")

        case "cleanLink":
            guard let link = URL(string: field("link")) else { return ["ok": false, "error": "Invalid link."] }
            return ["ok": true, "link": await LinkCleaner(store: store).clean(link).absoluteString]

        case "reportAddress":
            guard features.contains(.websiteReports), let website = DomainNormalizer.website(from: field("domain")), !website.isEmpty,
                  let address = WebsiteReport(website: website, part: field("part"), system: await WebsiteReport.thisDevice).address
            else { return ["ok": false, "error": "No report."] }
            return ["ok": true, "address": address.absoluteString]

        case "setPartsOff":
            return try await handleSetPartsOff(
                Set(field("parts").split(separator: ",").compactMap { WebsitePart(rawValue: String($0)) }),
                rawDomain: field("domain"), isPaused: message["isPaused"].map { $0 == "true" }
            )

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
        var config = await settingsWithoutOldPauses()

        // Mostly nothing is new, and then the file with the rules need not be read.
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

        // Nobody has opened the app yet: begin with the rules that come with it.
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
            "enableStandIns": extra.enableStandIns,
            "enableHTMLFilters": extra.enableHTMLFilters,
            "enablePagePolicies": extra.enablePagePolicies,
            "enableProceduralCosmetics": extra.enableProceduralCosmetics,
            "enableBannerClicks": extra.enableBannerClicks,
            "enableTrackingParamStripping": extra.enableTrackingParamStripping,
            "skipsTrackingPages": extra.skipsTrackingPages,
            "showBadgeCounts": extra.showBadgeCounts,
            "videoQuality": addOns.videoQuality.rawValue,
            "hiddenOnYouTube": addOns.hiddenOnYouTube.map(\.rawValue).sorted(),
            "redirects": features.contains(.ownRedirects) ? config.redirects.filter(\.isOn).map { ["from": $0.from, "to": $0.to] } : [],
            "offersReports": features.contains(.websiteReports),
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
            "allowlistedDomains": config.pausedWebsites,
            "nextPauseEnd": Self.milliseconds(config.nextPauseEnd),
            "partsOff": Dictionary(uniqueKeysWithValues: WebsitePart.allCases.map { part in
                (part.rawValue, WebsiteExemptions(exceptions: config.websiteExceptions).websites(without: part))
            }),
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
        let normalized = DomainNormalizer.website(from: rawDomain) ?? ""
        guard !normalized.isEmpty else {
            return ["ok": false, "error": "Invalid domain."]
        }

        let (old, new) = try await store.mutateConfiguration { config in
            let old = config.exemptions
            config.setPaused(!config.isPaused(on: normalized), on: normalized)
            return (old, config.exemptions)
        }
        return [
            "ok": true,
            "reloadFailed": await reloadInSafari(try patchExemptionsOrCompile(from: old, to: new)) == false,
            "domain": normalized,
            "isAllowlisted": new.paused.count > old.paused.count,
            "removedDomains": old.paused.filter { !new.paused.contains($0) }
        ]
    }

    /// Ends the pauses that are over, for a website opened while the app is closed. If that fails, they go on until the next try.
    private func settingsWithoutOldPauses() async -> AspisConfiguration {
        let config = await store.loadConfiguration()
        guard let end = config.nextPauseEnd, end <= .now else { return config }
        do {
            let (old, new) = try await store.mutateConfiguration { config in
                let old = config.exemptions
                config.endPauses()
                return (old, config.exemptions)
            }
            _ = await reloadInSafari(try patchExemptionsOrCompile(from: old, to: new))
        } catch {
            AspisLog.safari.error("A pause could not be ended: \(error.localizedDescription, privacy: .public)")
        }
        return await store.loadConfiguration()
    }

    /// Since 1970, as JavaScript counts.
    private static func milliseconds(_ date: Date?) -> Any { date.map { ($0.timeIntervalSince1970 * 1_000).rounded() } ?? NSNull() }

    /// For a website where Aspis is paused already, so the rules stay as they are.
    private func handleSetPauseLength(_ length: PauseLength?, rawDomain: String) async throws -> [String: Any] {
        guard let length, let website = DomainNormalizer.website(from: rawDomain), !website.isEmpty else {
            return ["ok": false, "error": "Invalid domain or length."]
        }
        let end = try await store.mutateConfiguration { config -> Date?? in
            guard config.isPaused(on: website) else { return nil }
            config.setPauseEnd(length.end(), on: website)
            return config.pauseEnd(on: website)
        }
        guard let end else { return ["ok": false, "error": "Not paused."] }
        return ["ok": true, "pauseEnd": Self.milliseconds(end)]
    }

    /// What the popup shows about a website.
    private func handleWebsite(_ website: String) async -> [String: Any] {
        let config = await store.loadConfiguration()
        let off = config.partsOff(on: website)
        return [
            "ok": true,
            "pauseEnd": Self.milliseconds(config.pauseEnd(on: website)),
            "hiddenParts": config.hiddenParts(on: website).map { ["rule": $0.rule, "selector": $0.selector, "title": $0.title, "detail": $0.detail] },
            "inUse": config.partsInUse.map(\.rawValue),
            "off": WebsitePart.allCases.filter(off.contains).map(\.rawValue)
        ]
    }

    /// Leaves out exactly these parts on the website, and pauses or resumes it if asked to.
    private func handleSetPartsOff(_ parts: Set<WebsitePart>, rawDomain: String, isPaused: Bool?) async throws -> [String: Any] {
        guard let website = DomainNormalizer.website(from: rawDomain), !website.isEmpty else {
            return ["ok": false, "error": "Invalid domain."]
        }
        let (old, new) = try await store.mutateConfiguration { config in
            let old = config.exemptions
            config.setPartsOff(parts, on: website)
            if let isPaused { config.setPaused(isPaused, on: website) }
            return (old, config.exemptions)
        }
        return ["ok": true, "reloadFailed": await reloadInSafari(try patchExemptionsOrCompile(from: old, to: new)) == false]
    }

    private func handleAddCustomRule(
        rawRule: String,
        hostname: String,
        kind: String,
        text: String
    ) async throws -> [String: Any] {
        let trimmed = rawRule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.count <= 2_048,
              !trimmed.contains("\n"),
              !trimmed.contains("\r")
        else {
            return ["ok": false, "error": "Rule must be a single non-empty line."]
        }

        // With the website it was made on, a rule may only hide something, and only there. Never a scriptlet.
        let host = DomainNormalizer.website(from: hostname) ?? ""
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

        // If the own rules were off, this adds only the new one: compiling all lists needs more memory than iOS gives an
        // extension. The app adds the others, at once if it runs, or when it next does.
        let ownRulesWereOff = try await store.mutateConfiguration { settings in
            defer {
                // Only the picker says what it was, and it always says the kind.
                if !host.isEmpty, let kind = HiddenPartNote.Kind(rawValue: kind) {
                    settings.hide(trimmed, as: HiddenPartNote(kind: kind, text: text))
                } else {
                    settings.addOwnRules([trimmed])
                }
            }
            return !settings.usesOwnRules
        }
        let changedSlots = try await patchCustomRuleIncrementallyOrCompile(ruleText: trimmed)
        if ownRulesWereOff { BlockingSwitchNotice.post() }
        return ["ok": true, "reloadFailed": await reloadInSafari(changedSlots) == false, "rule": trimmed]
    }

    private func handleShowHiddenPart(rule: String, hostname: String) async throws -> [String: Any] {
        let host = DomainNormalizer.website(from: hostname) ?? ""
        let part = try await store.mutateConfiguration { config -> HiddenPart? in
            let part = config.hiddenParts(on: host).first { $0.rule == rule }
            if let part { config.showAgain([part]) }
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

        let normalizedHost = DomainNormalizer.website(from: hostname) ?? ""
        guard !normalizedHost.isEmpty else {
            return ["ok": false, "error": "Invalid hostname."]
        }

        guard let data = candidatesJSON.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([DOMElementCandidate].self, from: data)
        else {
            return ["ok": false, "error": "Could not decode DOM element candidates."]
        }

        // Without forms, and without selectors such as `section`, which stand for more than the part they came from
        let safeCandidates = decoded.prefix(20).filter { candidate in
            let tag = candidate.tagName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let sel = candidate.selector.trimmingCharacters(in: .whitespacesAndNewlines)
            if tag == "form" || sel.isEmpty { return false }
            if sel.allSatisfy({ $0.isASCII && $0.isLetter }) { return false }
            return true
        }

        // Never Apple Intelligence: an extension has too little memory for a language model.
        var appexAISettings = config.aiSettings
        appexAISettings.allowHeuristicFallback = true

        let batch = await aiAssistant.classifyElements(
            Array(safeCandidates),
            hostname: normalizedHost,
            settings: appexAISettings
        )

        // The names and texts come from the page, which could try to talk the helper into another rule.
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

    // MARK: - Changing compiled rules

    /// Puts the websites into the compiled files, where the last rule of each blocker names those it does nothing on. Compiles the lists
    /// if a file is missing. Returns the blockers that changed.
    private func patchExemptionsOrCompile(from old: WebsiteExemptions, to new: WebsiteExemptions) async throws -> [ContentBlockerSlot] {
        let decoder = JSONDecoder()
        var payloads: [CompiledSlotPayload] = []
        for slot in ContentBlockerSlot.allCases {
            let oldPause = SafariContentBlockerRule.pausing(on: old.websites(without: slot))
            let newPause = SafariContentBlockerRule.pausing(on: new.websites(without: slot))
            guard oldPause != newPause else { continue }
            let url = await store.compiledSlotURL(for: slot)
            guard let data = try? Data(contentsOf: url), var rules = try? decoder.decode([SafariContentBlockerRule].self, from: data) else {
                return try await updater.compileLocal(forceReloadAll: false).changedSlots
            }
            if rules == [.inertSentinel] { rules.removeAll() }
            if let oldPause, rules.last == oldPause { rules.removeLast() }
            if let newPause {
                if rules.count >= ContentBlockerSlot.maxRulesPerSlot { rules.removeLast() }
                rules.append(newPause)
            }
            payloads.append(CompiledSlotPayload(slot: slot, rules: rules))
        }
        guard let bundle = await store.loadWebExtensionBundle() else {
            return try await updater.compileLocal(forceReloadAll: false).changedSlots
        }

        for payload in payloads { _ = try await store.saveCompiledSlot(payload) }
        let links = (old: old.websites(without: .links), new: new.websites(without: .links))
        let patched = links.old == links.new ? bundle : bundle.patchingAllowlist(oldAllowlist: links.old, newAllowlist: links.new)
        if patched != bundle { _ = try await store.saveWebExtensionBundle(patched) }

        try await store.mutateConfiguration { [hashes = payloads.map { ($0.slot, $0.sha256) }] config in
            config.compiledSlotHashes.merge(hashes) { $1 }
            config.webExtensionBundleHash = patched.sha256
        }
        return payloads.map(\.slot)
    }

    /// Adds one rule to the compiled files. Compiles the lists if the rule is an exception, because that can touch every blocker.
    private func patchCustomRuleIncrementallyOrCompile(ruleText: String) async throws -> [ContentBlockerSlot] {
        let parsedDelta = FilterParser().parse(ruleText, listID: ParsedFilterList.ownRulesID, slot: .custom)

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

        // What Safari's content blockers can do
        let deltaNative = SafariRuleCompiler().compile(parsedLists: [parsedDelta])
        if let deltaPayload = deltaNative.payloads[.custom],
           !deltaPayload.isSentinelOnly,
           let deltaRules = try? JSONDecoder().decode([SafariContentBlockerRule].self, from: deltaPayload.jsonData)
        {
            if customRules.count == 1 && customRules[0] == .inertSentinel {
                customRules.removeAll()
            }
            // Before the exceptions for whole pages, which lift only what stands before them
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

        // What only Aspis: Extra can do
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
        let parsed = FilterParser().parse(part.rule, listID: ParsedFilterList.ownRulesID, slot: .custom)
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
}

/// What `SafariWebExtensionHandler` calls for each message.
public enum SafariWebExtensionBridge {
    private static let sharedHandler = WebExtensionNativeMessageHandler()

    public static func beginRequest(with context: NSExtensionContext) {
        let requestItem = context.inputItems.first as? NSExtensionItem
        let rawMessage = (requestItem?.userInfo?[SFExtensionMessageKey] as? [String: Any]) ?? [:]
        let sendableMessage = transferableMessage(rawMessage)

        nonisolated(unsafe) let context = context // Used once more, for the answer.

        Task {
            let response = await sharedHandler.handleMessageResponse(sendableMessage)
            let responseItem = NSExtensionItem()
            responseItem.userInfo = [SFExtensionMessageKey: response.dictionary]
            context.completeRequest(returningItems: [responseItem], completionHandler: nil)
        }
    }

    /// The string fields of a message from the extension; anything else is dropped.
    public static func transferableMessage(_ dict: [String: Any]) -> [String: String] {
        dict.compactMapValues { $0 as? String }
    }
}
