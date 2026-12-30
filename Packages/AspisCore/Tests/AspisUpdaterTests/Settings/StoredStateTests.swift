// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
@testable import AspisEngine
@testable import AspisExtensionKit
import Foundation
import Testing

/// What survives an app update, a restored backup and a damaged settings file.
@Suite("Stored state")
struct StoredStateTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeSyncedInstall() async throws -> (updater: SmartListUpdater, store: AspisStore) {
        let url = "https://installed.example/list.txt"
        StubWebServer.serve("! Expires: 5 days\n||ad.example^\n", etag: "\"v1\"", at: url)
        let catalog = [makeList("installed", urls: [url])]
        let store = makeTempStore()
        var config = AspisConfiguration(enabledListIDs: ["installed"])
        config.customRulesText = "||mine.example^"
        config.allowlistedDomains = ["bank.example"]
        try await store.saveConfiguration(config)

        let updater = SmartListUpdater(store: store, httpClient: StubWebServer.makeClient(), catalog: catalog)
        _ = try await updater.syncAndCompile(now: start)
        try await store.recordReloadedSlots(ContentBlockerSlot.allCases, served: store.loadConfiguration())
        #expect(try await !updater.needsLocalCompile())
        #expect(await store.loadConfiguration().slotsPendingSafariReload.isEmpty)
        return (updater, store)
    }

    private func editJSON(at url: URL, _ edit: (inout [String: Any]) -> Void) throws {
        var object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        edit(&object)
        try JSONSerialization.data(withJSONObject: object).write(to: url, options: .atomic)
    }

    // MARK: Restore and update

    @Test("After restoring a backup, only the user's settings remain and everything is rebuilt and reloaded")
    func restoredDeviceRebuilds() async throws {
        let (updater, store) = try await makeSyncedInstall()
        // Device backups leave these two directories out.
        try FileManager.default.removeItem(at: store.container.compiledRulesDirectory)
        try FileManager.default.removeItem(at: store.container.filterListsDirectory)

        let restored = await store.loadConfiguration()
        #expect(restored.customRulesText == "||mine.example^")
        #expect(restored.allowlistedDomains == ["bank.example"])
        #expect(restored.lastCompilationReport == nil)
        #expect(restored.updatePolicy.lastSuccessfulSyncAt == nil)

        #expect(try await updater.needsLocalCompile())
        let sync = try await updater.syncAndCompile(now: start.addingTimeInterval(60))
        #expect(sync.updatedCount == 1)
        #expect(Set(sync.changedSlots) == Set(ContentBlockerSlot.allCases))
        #expect(await store.hasAllCompiledFiles())
    }

    // MARK: Blocking switched off

    /// Takes every reload and remembers it.
    private actor Safari {
        private(set) var reloaded: [ContentBlockerSlot] = []
        func reload(_ slot: ContentBlockerSlot) { reloaded.append(slot) }
        func takeReloaded() -> Set<ContentBlockerSlot> { defer { reloaded = [] }; return Set(reloaded) }
    }

    private func makeCoordinator(_ safari: Safari, _ store: AspisStore) -> SafariServicesBlockerCoordinator {
        SafariServicesBlockerCoordinator(store: store, reloadInSafari: { await safari.reload($0) }, retryDelays: [])
    }

    @Test("Switching blocking off and on reloads every blocker each time, and compiles nothing")
    func switchingBlocking() async throws {
        let (updater, store) = try await makeSyncedInstall()
        let safari = Safari(), coordinator = makeCoordinator(safari, store)
        for isOn in [false, true] {
            let config = try await store.mutateConfiguration { $0.isBlockingOn = isOn; return $0 }
            #expect(store.container.isBlockingOff == !isOn)
            #expect(Set(config.slotsPendingSafariReload) == Set(ContentBlockerSlot.allCases))
            await coordinator.reload(config.slotsPendingSafariReload, recordingIn: store)
            #expect(await safari.takeReloaded() == Set(ContentBlockerSlot.allCases))
            #expect(await store.loadConfiguration().slotsPendingSafariReload.isEmpty)
            #expect(try await !updater.needsLocalCompile())
        }
    }

    @Test("Rules that change while blocking is off reach Safari when it is on again")
    func updateWhileOff() async throws {
        let (updater, store) = try await makeSyncedInstall()
        let coordinator = makeCoordinator(Safari(), store)
        await coordinator.reload(try await store.mutateConfiguration { $0.isBlockingOn = false; return $0.slotsPendingSafariReload }, recordingIn: store)
        try await store.mutateConfiguration { $0.customRulesText = "||other.example^" }
        let changed = try await updater.compileLocal().changedSlots
        #expect(!changed.isEmpty)
        let stillOff = await store.loadConfiguration()
        #expect(!stillOff.isBlockingOn && store.container.isBlockingOff)
        await coordinator.reload(stillOff.slotsToReload(changed: changed), recordingIn: store)
        let on = try await store.mutateConfiguration { $0.isBlockingOn = true; return $0 }
        #expect(Set(on.slotsToReload(changed: [])) == Set(ContentBlockerSlot.allCases))
    }

    @Test("A switch used while Safari reloads is not taken for what Safari was given")
    func switchedDuringReload() async throws {
        let (_, store) = try await makeSyncedInstall()
        let off = try await store.mutateConfiguration { $0.isBlockingOn = false; return $0 }
        let coordinator = SafariServicesBlockerCoordinator(
            store: store,
            reloadInSafari: { _ in try await store.mutateConfiguration { $0.isBlockingOn = true } },
            retryDelays: []
        )
        await coordinator.reload(off.slotsPendingSafariReload, recordingIn: store)
        #expect(Set(await store.loadConfiguration().slotsPendingSafariReload) == Set(ContentBlockerSlot.allCases))
    }

    @Test("While blocking is off, a content blocker has no rules for Safari, not even the starter rules")
    func blockerServesNothing() async throws {
        let (_, store) = try await makeSyncedInstall()
        let compiled = store.container.compiledSlotURL(for: .ads)
        #expect(ContentBlockerExtensionHandler.rules(for: .ads, in: store.container, starterRules: compiled) == compiled)
        try await store.mutateConfiguration { $0.isBlockingOn = false }
        #expect(ContentBlockerExtensionHandler.rules(for: .ads, in: store.container, starterRules: compiled) == nil)
        try await store.mutateConfiguration { $0.isBlockingOn = true }
        try FileManager.default.removeItem(at: compiled)
        let starter = store.container.compiledSlotURL(for: .privacy)
        #expect(ContentBlockerExtensionHandler.rules(for: .ads, in: store.container, starterRules: starter) == starter)
    }

    @Test("Settings without the switch, and a restored backup, leave blocking as it is")
    func switchIsNotRestored() async throws {
        let (_, store) = try await makeSyncedInstall()
        try editJSON(at: store.container.configurationFileURL) { $0["isBlockingOn"] = nil }
        #expect(await store.loadConfiguration().isBlockingOn)
        let backup = try await store.exportBackup()
        try await store.mutateConfiguration { $0.isBlockingOn = false }
        #expect(try await store.importBackup(backup).isBlockingOn == false)
        #expect(store.container.isBlockingOff)
    }

    // MARK: Files of other versions

    @Test("Who had scriptlets off does not get newer features like them with the update", arguments: [
        \WebExtensionSettings.enableBannerClicks, \.enableStandIns, \.enableHTMLFilters, \.enablePagePolicies
    ] as [WritableKeyPath<WebExtensionSettings, Bool> & Sendable], [true, false])
    func newerFeaturesFollowScriptletsOnce(field: WritableKeyPath<WebExtensionSettings, Bool> & Sendable, scriptlets: Bool) throws {
        let old = Data(#"{"enableScriptlets":\#(scriptlets)}"#.utf8)
        #expect(try JSONDecoder().decode(WebExtensionSettings.self, from: old)[keyPath: field] == scriptlets)
        var chosen = WebExtensionSettings()
        chosen.enableScriptlets = scriptlets
        chosen[keyPath: field] = !scriptlets
        #expect(try JSONDecoder().decode(WebExtensionSettings.self, from: JSONEncoder().encode(chosen)) == chosen)
    }

    @Test("Who had tracking left in links gets no tracking pages skipped with the update", arguments: [true, false])
    func skipsFollowParametersOnce(strips: Bool) throws {
        let old = Data(#"{"enableTrackingParamStripping":\#(strips)}"#.utf8)
        #expect(try JSONDecoder().decode(WebExtensionSettings.self, from: old).skipsTrackingPages == strips)
    }

    /// If this fails, a new setting has no default for files that do not have it yet. Whoever updates would be told that
    /// their settings are lost.
    @Test("Settings an older version did not know keep their defaults, and nothing else changes")
    func missingSettings() async throws {
        let store = makeTempStore()
        var chosen = AspisConfiguration()
        chosen.updatePolicy.preferUnmeteredNetwork = false
        chosen.webExtensionSettings.showBadgeCounts = false
        chosen.aiSettings.allowHeuristicFallback = false
        chosen.dnsShieldSettings.sinkholeMode = .refused
        chosen.interfaceSettings = InterfaceSettings(isAdvanced: true, theme: .indigo)
        chosen.addOns[.skipSponsors] = true
        try await store.saveConfiguration(chosen)
        let url = store.container.configurationFileURL
        let complete = try Data(contentsOf: url)
        let all = try #require(JSONSerialization.jsonObject(with: complete) as? [String: Any])
        var tried = 0
        for group in all.keys {
            let fields = (all[group] as? [String: Any])?.keys.map { Optional($0) } ?? []
            for field in [nil] + fields {
                try complete.write(to: url)
                try editJSON(at: url) { config in
                    guard let field else { return config[group] = nil }
                    var settings = config[group] as! [String: Any]
                    settings[field] = nil
                    config[group] = settings
                }
                let read = try await store.loadConfigurationStrictly()
                #expect(read.pendingRecovery == nil, "\(group).\(field ?? "")")
                if group != "interfaceSettings" { #expect(read.interfaceSettings == chosen.interfaceSettings) }
                if group != "addOns" { #expect(read.addOns == chosen.addOns) }
                tried += 1
            }
        }
        #expect(tried > 35)
    }

    @Test("Files nothing uses any more are deleted, and everything in use stays")
    func leftovers() async throws {
        let (updater, store) = try await makeSyncedInstall()
        let catalog = [makeList("installed", urls: ["https://installed.example/list.txt"])]
        let own = CustomSubscription(name: "Mine", urlString: "https://own.example/list.txt")
        _ = try await store.mutateConfiguration { $0.customSubscriptions = [own] }
        for id in ["custom-\(own.id)", "custom-removed", "retired-list"] { try await store.saveRawFilterList("||a.example^", listID: id) }
        let base = store.container.baseURL, compiled = store.container.compiledRulesDirectory
        try Data("old".utf8).write(to: compiled.appendingPathComponent("rules-of-an-old-version.json"))
        for time in 1...5 { try Data("{".utf8).write(to: base.appendingPathComponent("config.corrupt-180000000\(time)-aaaa.json")) }
        let before = await store.loadConfiguration()

        let removed = try await store.removeLeftovers(catalog: catalog)
        #expect(Set(removed) == [
            "custom-removed.txt", "retired-list.txt", "rules-of-an-old-version.json",
            "config.corrupt-1800000001-aaaa.json", "config.corrupt-1800000002-aaaa.json",
        ])
        #expect(await store.loadConfiguration() == before)
        #expect(await store.loadRawFilterList(listID: "custom-\(own.id)") != nil)
        #expect(await store.hasAllCompiledFiles())
        #expect(try await store.removeLeftovers(catalog: catalog).isEmpty)
        #expect(try await updater.compileLocal().changedSlots.isEmpty == false) // Because of the new list only.
        #expect(await store.loadRawFilterList(listID: "installed") != nil)
    }

    // MARK: Lost and damaged files

    @Test("A lost slot file is rebuilt and reloaded even though its content hash is unchanged")
    func lostSlotFileIsReloaded() async throws {
        let (updater, store) = try await makeSyncedInstall()
        try FileManager.default.removeItem(at: store.container.compiledSlotURL(for: .ads))

        #expect(try await updater.needsLocalCompile())
        let sync = try await updater.syncAndCompile(now: start.addingTimeInterval(60))
        #expect(sync.changedSlots.contains(.ads))
        #expect(await store.loadConfiguration().slotsPendingSafariReload.contains(.ads))
    }

    @Test("Rules from another compiler version are rebuilt, at launch or by the next sync")
    func compilerUpdateRebuilds() async throws {
        let (updater, store) = try await makeSyncedInstall()
        _ = try await store.mutateConfiguration { $0.compilerRevision = RuleCompilerRevision.current - 1 }

        #expect(try await updater.needsLocalCompile())
        _ = try await updater.syncAndCompile(now: start.addingTimeInterval(60))
        #expect(await store.loadConfiguration().compilerRevision == RuleCompilerRevision.current)
        #expect(try await !updater.needsLocalCompile())
    }

    @Test("A change that was saved but not compiled, because the app was closed, is compiled at the next launch")
    func interruptedChangeIsCompiled() async throws {
        let (updater, store) = try await makeSyncedInstall()
        let changes: [@Sendable (inout AspisConfiguration) -> Void] = [
            { $0.customRulesText += "\n||new.example^" },
            { $0.allowlistedDomains.append("shop.example") },
            { $0.enabledListIDs.removeAll() },
            { $0.dnsShieldSettings.customBlockedDomains = ["dns.example"] },
        ]
        for change in changes {
            _ = try await store.mutateConfiguration { change(&$0) }
            #expect(try await updater.needsLocalCompile())
            _ = try await updater.compileLocal()
            #expect(try await !updater.needsLocalCompile())
        }
        // Settings that do not affect the rules do not cause a compile.
        _ = try await store.mutateConfiguration { $0.updatePolicy.minimumRefreshIntervalHours += 1 }
        #expect(try await !updater.needsLocalCompile())
    }

    @Test("Own rules and lists can rest, without being lost and without a compile because the switch exists")
    func ownRulesRest() async throws {
        let (updater, store) = try await makeSyncedInstall()
        let before = await store.loadConfiguration()
        let customURL = await store.compiledSlotURL(for: .custom)
        func blocksMine() throws -> Bool { try String(contentsOf: customURL, encoding: .utf8).contains("mine\\\\.example") }
        #expect(try blocksMine())

        _ = try await store.mutateConfiguration { $0.usesOwnRules = false }
        #expect(try await updater.needsLocalCompile())
        _ = try await updater.compileLocal()
        #expect(try !blocksMine())
        let resting = await store.loadConfiguration()
        #expect(resting.customRulesText == before.customRulesText)
        #expect(resting.customSubscriptions == before.customSubscriptions)

        // Neither a backup nor another device brings it.
        let backup = try JSONEncoder().encode(AspisBackup(from: resting))
        #expect(!String(decoding: backup, as: UTF8.self).contains("usesOwnRules"))

        _ = try await store.mutateConfiguration { $0.usesOwnRules = true }
        #expect(await store.loadConfiguration().ruleChoicesFingerprint == before.ruleChoicesFingerprint)
        _ = try await updater.compileLocal()
        #expect(try blocksMine())
    }

    @Test("A config.json from before the split keeps the user's data and drops the old state")
    func configurationFromEarlierVersion() async throws {
        let store = makeTempStore()
        try store.container.ensureDirectoriesExist()
        try Data("""
        {"schemaVersion":4,"customRulesText":"||mine.example^","allowlistedDomains":["bank.example"],
         "updatePolicy":{"backgroundRefreshEnabled":true,"minimumRefreshIntervalHours":12,
                         "preferUnmeteredNetwork":true,"lastSuccessfulSyncAt":"2026-12-14T00:00:00Z"},
         "compiledSlotHashes":["ads","abc"],"webExtensionBundleHash":"abc","dnsBlocklistHash":"abc",
         "lastCompilationReport":{"anything":["this version", "does not know"]}}
        """.utf8).write(to: store.container.configurationFileURL)

        let config = try await store.loadConfigurationStrictly()
        #expect(config.customRulesText == "||mine.example^")
        #expect(config.allowlistedDomains == ["bank.example"])
        #expect(config.pendingRecovery == nil)
        #expect(config.compiledSlotHashes.isEmpty)
        #expect(config.updatePolicy.lastSuccessfulSyncAt == nil)
    }

    @Test("Importing a backup file does not import another device's sync dates")
    func backupFileKeepsLocalSyncDates() async throws {
        let (_, source) = try await makeSyncedInstall()
        #expect(await source.loadConfiguration().updatePolicy.lastSuccessfulSyncAt != nil)
        let imported = try await makeTempStore().importBackup(source.exportBackup())
        #expect(imported.updatePolicy.lastSuccessfulSyncAt == nil)
    }

    @Test("Going back to version 1.0.0 and forward again does not trust state from before")
    func downgradeAndUpgrade() async throws {
        let (updater, store) = try await makeSyncedInstall()
        // Version 1.0.0 replaces the lists and writes its state into config.json.
        try editJSON(at: store.container.configurationFileURL) { $0["listStates"] = [String: Any]() }
        try await store.saveRawFilterList("||from-1-0-0.example^\n", listID: "installed")

        #expect(try await updater.needsLocalCompile())
        let sync = try await updater.syncAndCompile(now: start.addingTimeInterval(60))
        #expect(sync.updatedCount == 1)
        #expect(await store.loadRawFilterList(listID: "installed")?.contains("ad.example") == true)
        #expect(Set(await store.loadConfiguration().slotsPendingSafariReload) == Set(ContentBlockerSlot.allCases))
    }

    @Test("Missing web extension or DNS state alone causes a compile", arguments: [true, false])
    func missingBundleState(webExtension: Bool) async throws {
        let (updater, store) = try await makeSyncedInstall()
        _ = try await store.mutateConfiguration {
            if webExtension { $0.webExtensionBundleHash = nil } else { $0.dnsBlocklistHash = nil }
        }
        #expect(try await updater.needsLocalCompile())
    }

    @Test("config.json holds no sync dates")
    func configurationHasNoSyncDates() async throws {
        let (_, store) = try await makeSyncedInstall()
        let text = try String(contentsOf: store.container.configurationFileURL, encoding: .utf8)
        #expect(!text.contains("lastSuccessfulSyncAt") && !text.contains("lastSyncAttemptAt"))
        #expect(await store.loadConfiguration().updatePolicy.lastSuccessfulSyncAt != nil)
    }

    @Test("Two processes editing at the same time lose nothing")
    func concurrentEdits() async throws {
        let store = makeTempStore()
        let stores = [store, AspisStore(container: store.container)]
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (index, writer) in stores.enumerated() {
                group.addTask {
                    for edit in 0..<60 {
                        _ = try await writer.mutateConfiguration { $0.allowlistedDomains.append("\(index)-\(edit).example") }
                    }
                }
            }
            try await group.waitForAll()
        }
        #expect(Set(await store.loadConfiguration().allowlistedDomains).count == 120)
    }

    @Test("The first screen shows the stored settings, and reading them changes nothing")
    func firstScreen() async throws {
        #expect(makeTempStore().configurationForFirstScreen() == nil)
        let (_, store) = try await makeSyncedInstall()
        let shown = try #require(store.configurationForFirstScreen())
        #expect(try await shown == store.loadConfigurationStrictly())
        #expect(shown.updatePolicy.lastSuccessfulSyncAt != nil)

        let damaged = Data("{".utf8)
        try damaged.write(to: store.container.configurationFileURL)
        #expect(store.configurationForFirstScreen() == nil)
        #expect(try Data(contentsOf: store.container.configurationFileURL) == damaged)
    }

    // MARK: Damage

    @Test("Derived state that exists but cannot be read is an error, not an empty state")
    func unreadableDerivedState() async throws {
        let (_, store) = try await makeSyncedInstall()
        let url = store.container.derivedStateFileURL
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        await #expect(throws: AspisStoreError.self) { try await store.loadConfigurationStrictly() }
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        #expect(try await store.loadConfigurationStrictly().listStates["installed"] != nil)
    }

    @Test("If saving a repair stops halfway, the repair is done again")
    func interruptedRepair() async throws {
        let (updater, store) = try await makeSyncedInstall()
        try editJSON(at: store.container.configurationFileURL) { $0["allowlistedDomains"] = ["bank.example", 42] }
        // Readable, but it cannot be replaced.
        let path = store.container.derivedStateFileURL.path
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: path)
        await #expect(throws: (any Error).self) { try await store.loadConfigurationStrictly() }
        try FileManager.default.setAttributes([.immutable: false], ofItemAtPath: path)

        #expect(try await store.loadConfigurationStrictly().pendingRecovery != nil)
        #expect(try await updater.needsLocalCompile())
    }

    @Test("One unreadable DNS value does not cost the other DNS settings, and notices add up")
    func damageInsideOneSetting() async throws {
        let (_, store) = try await makeSyncedInstall()
        _ = try await store.mutateConfiguration {
            $0.dnsShieldSettings.isEnabled = true
            $0.dnsShieldSettings.customBlockedDomains = ["tracker.example"]
            $0.updatePolicy.backgroundRefreshEnabled = false
        }
        try editJSON(at: store.container.configurationFileURL) { config in
            var dns = config["dnsShieldSettings"] as! [String: Any]
            dns["sinkholeMode"] = "modeFromAnotherVersion"
            config["dnsShieldSettings"] = dns
            var policy = config["updatePolicy"] as! [String: Any]
            policy["minimumRefreshIntervalHours"] = "often"
            config["updatePolicy"] = policy
        }
        let first = try await store.loadConfigurationStrictly()
        #expect(first.dnsShieldSettings.isEnabled)
        #expect(first.dnsShieldSettings.customBlockedDomains == ["tracker.example"])
        #expect(!first.updatePolicy.backgroundRefreshEnabled)
        #expect(first.pendingRecovery?.lostItems == [.settings])

        try editJSON(at: store.container.configurationFileURL) { $0["customRulesText"] = 7 }
        let second = try await store.loadConfigurationStrictly()
        #expect(second.pendingRecovery?.lostItems == [.customRules, .settings])
    }

    @Test("An unknown value in the rebuildable state costs a recompile, not the settings or download state")
    func unknownDerivedValue() async throws {
        let (updater, store) = try await makeSyncedInstall()
        try editJSON(at: store.container.derivedStateFileURL) { state in
            var report = state["lastCompilationReport"] as! [String: Any]
            report["skippedRuleCounts"] = ["reasonFromAnotherVersion", 3]
            state["lastCompilationReport"] = report
        }

        let config = try await store.loadConfigurationStrictly()
        #expect(config.customRulesText == "||mine.example^")
        #expect(config.pendingRecovery == nil)
        #expect(config.listStates["installed"]?.etag == "\"v1\"")
        #expect(try await updater.needsLocalCompile())
    }

    @Test("One unreadable setting is reported and the rest is kept")
    func damagedSettingIsRepaired() async throws {
        let (_, store) = try await makeSyncedInstall()
        let original = store.container.configurationFileURL
        try editJSON(at: original) { config in
            config["dnsShieldSettings"] = ["upstreamPreset": "presetFromAnotherVersion"]
            config["allowlistedDomains"] = ["bank.example", 42]
        }
        let damagedBytes = try Data(contentsOf: original)

        let repaired = try await store.loadConfigurationStrictly()
        #expect(repaired.customRulesText == "||mine.example^")
        #expect(repaired.allowlistedDomains == ["bank.example"])
        #expect(repaired.enabledListIDs == ["installed"])
        let recovery = try #require(repaired.pendingRecovery)
        #expect(recovery.lostItems == [.allowlist, .settings])
        let copy = store.container.baseURL.appendingPathComponent(recovery.quarantinedFileName)
        #expect(try Data(contentsOf: copy) == damagedBytes)

        // The notice outlives a compile and another process loading the file, until it is dismissed.
        let otherProcess = AspisStore(container: store.container)
        _ = try await SmartListUpdater(store: otherProcess, catalog: []).compileLocal()
        #expect(await otherProcess.loadConfiguration().pendingRecovery == recovery)
        _ = try await otherProcess.mutateConfiguration { $0.pendingRecovery = nil }
        #expect(await store.loadConfiguration().pendingRecovery == nil)
        #expect(await store.loadConfiguration().customRulesText == "||mine.example^")
    }

    @Test("A file that is not JSON at all is kept as a copy and reported, also when a write finds it first")
    func unreadableFileIsReported() async throws {
        let store = makeTempStore()
        try store.container.ensureDirectoriesExist()
        try Data("{corrupt-json".utf8).write(to: store.container.configurationFileURL)

        let config = try await store.mutateConfiguration { config in
            config.allowlistedDomains = ["new.example"]
            return config
        }
        let recovery = try #require(config.pendingRecovery)
        #expect(recovery.lostItems == [.everything])
        let copy = store.container.baseURL.appendingPathComponent(recovery.quarantinedFileName)
        #expect(try String(contentsOf: copy, encoding: .utf8) == "{corrupt-json")
    }

    @Test("Someone with rules of their own starts in advanced mode, everyone else in standard mode")
    func modeAfterUpdatingFromAnOlderVersion() throws {
        func isAdvanced(_ json: String) throws -> Bool {
            try JSONDecoder().decode(AspisConfiguration.self, from: Data(json.utf8)).interfaceSettings.isAdvanced
        }
        #expect(try !isAdvanced("{}"))
        #expect(try isAdvanced(#"{"customRulesText": "||mine.example^"}"#))
        #expect(try !isAdvanced(#"{"customRulesText": "||mine.example^", "interfaceSettings": {"isAdvanced": false}}"#))
    }

    @Test("A theme from a newer version falls back to teal and keeps the other settings")
    func unknownTheme() throws {
        func settings(_ theme: String) throws -> InterfaceSettings {
            let json = #"{"isAdvanced": true, "theme": "\#(theme)"}"#
            return try JSONDecoder().decode(InterfaceSettings.self, from: Data(json.utf8))
        }
        #expect(try settings("crimson") == InterfaceSettings(isAdvanced: true, theme: .crimson))
        #expect(try settings("not-yet-invented") == InterfaceSettings(isAdvanced: true, theme: .teal))
    }

    @Test("A category switches its filter lists together and leaves the others alone")
    func protectionCategories() {
        var lists = AspisConfiguration.defaultEnabledListIDs
        #expect(ProtectionCategory.allCases.filter { $0.state(in: lists) == .on } == [.ads, .trackers, .dangerousSites, .cookieBanners])
        #expect(ProtectionCategory.popups.state(in: lists) == .off)

        lists.remove("easylist")
        #expect(ProtectionCategory.ads.state(in: lists) == .partlyOn)
        lists.insert("urlhaus-1")
        for category in ProtectionCategory.allCases { category.set(enabled: false, in: &lists) }
        #expect(lists == ["ublock-unbreak", "ublock-quick-fixes"])
        for category in ProtectionCategory.allCases { category.set(enabled: true, in: &lists) }
        #expect(lists == AspisConfiguration.defaultEnabledListIDs.union(ProtectionCategory.popups.recommendedListIDs))
    }

    @Test("A list that joined the defaults is switched on once, for someone who has all ad lists on")
    func newDefaultList() throws {
        func lists(_ json: String) throws -> Set<String> {
            try JSONDecoder().decode(AspisConfiguration.self, from: Data(json.utf8)).enabledListIDs
        }
        let old = #""ublock-filters", "easylist", "plowe-0", "ublock-unbreak""#
        #expect(try lists(#"{"schemaVersion": 4, "enabledListIDs": [\#(old)]}"#).isSuperset(of: ["adguard-mobile", "hagezi-light"]))
        #expect(try lists(#"{"schemaVersion": 5, "enabledListIDs": [\#(old), "adguard-mobile"]}"#).contains("hagezi-light"))
        #expect(try !lists(#"{"schemaVersion": 5, "enabledListIDs": [\#(old)]}"#).contains("hagezi-light")) // Without AdGuard's by choice.
        #expect(try lists(#"{"schemaVersion": 4, "enabledListIDs": ["easylist"]}"#) == ["easylist"])

        // The same for the other categories, each by itself.
        #expect(try lists(#"{"schemaVersion": 6, "enabledListIDs": ["ublock-annoyances-cookies"]}"#) == ["ublock-annoyances-cookies", "easylist-cookies"])
        #expect(try lists(#"{"schemaVersion": 6, "enabledListIDs": ["ublock-annoyances-others"]}"#) == ProtectionCategory.popups.recommendedListIDs)
        let popups7 = #""ublock-annoyances-others", "easylist-newsletters", "easylist-notifications", "easylist-chat", "easylist-annoyances""#
        #expect(try lists(#"{"schemaVersion": 7, "enabledListIDs": [\#(popups7)]}"#) == ProtectionCategory.popups.recommendedListIDs)
        #expect(try lists(#"{"schemaVersion": 7, "enabledListIDs": ["ublock-annoyances-cookies"]}"#) == ["ublock-annoyances-cookies"])

        // Switched off afterwards, it stays off.
        var config = try JSONDecoder().decode(AspisConfiguration.self, from: Data(#"{"schemaVersion": 4, "enabledListIDs": [\#(old)]}"#.utf8))
        config.enabledListIDs.subtract(["adguard-mobile", "hagezi-light"])
        let saved = try JSONDecoder().decode(AspisConfiguration.self, from: try JSONEncoder().encode(config))
        #expect(saved.schemaVersion == AspisConfiguration.currentSchemaVersion)
        #expect(saved.enabledListIDs.isDisjoint(with: ["adguard-mobile", "hagezi-light"]))
    }

    @Test("Every list belongs to one category or is a site fix that stays on")
    func categoriesCoverTheCatalog() {
        let inCategories = ProtectionCategory.allCases.flatMap(\.allListIDs)
        #expect(Set(inCategories).count == inCategories.count)
        #expect(Set(FilterListCatalog.all.map(\.id)) == Set(inCategories).union(["ublock-unbreak", "ublock-quick-fixes"]))
    }
}
