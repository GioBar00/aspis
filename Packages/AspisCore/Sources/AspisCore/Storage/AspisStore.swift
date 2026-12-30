// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisEngine
import AspisModel
import Foundation

public enum AspisStoreError: Error, LocalizedError, Equatable, Sendable {
    case readFailed(String)
    case backupTooLarge(Int)
    case unsupportedBackupSchema(Int)
    case invalidBackupData(String)

    public var errorDescription: String? {
        switch self {
        case .readFailed(let detail):
            String(localized: "settings.unreadable", defaultValue: "Aspis could not read its settings: \(detail)", bundle: .module)
        case .backupTooLarge:
            String(localized: "backup.too_large", defaultValue: "The backup is larger than 2 MB.", bundle: .module)
        case .unsupportedBackupSchema:
            String(localized: "backup.newer_version", defaultValue: "This backup comes from another version of Aspis.", bundle: .module)
        case .invalidBackupData(let detail):
            String(localized: "backup.invalid", defaultValue: "This file is not a valid backup: \(detail)", bundle: .module)
        }
    }
}

public protocol AspisStoring: Sendable {
    func loadConfiguration() async -> AspisConfiguration
    func loadConfigurationStrictly() async throws -> AspisConfiguration
    func configurationForFirstScreen() -> AspisConfiguration?
    func saveConfiguration(_ configuration: AspisConfiguration) async throws
    func mutateConfiguration<T: Sendable>(
        _ transform: @Sendable (inout AspisConfiguration) throws -> T
    ) async throws -> T
    func saveRawFilterList(_ text: String, listID: String) async throws
    func loadRawFilterList(listID: String) async -> String?
    func deleteRawFilterList(listID: String) async
    func saveCompiledSlot(_ payload: CompiledSlotPayload) async throws -> URL
    func compiledSlotURL(for slot: ContentBlockerSlot) async -> URL
    func saveWebExtensionBundle(_ bundle: WebExtensionRuleBundle) async throws -> URL
    func loadWebExtensionBundle() async -> WebExtensionRuleBundle?
    func loadWebExtensionBundleData() async -> Data?
    func saveDNSBlocklist(_ domains: Set<String>) async throws -> URL
    func saveDNSBlocklistBinary(_ binaryData: Data) async throws -> URL
    func loadDNSBlocklist() async -> Set<String>
    func loadDNSBlocklistBinaryData() async -> Data?
    /// Whether every file a compile produces is on disk.
    func hasAllCompiledFiles() async -> Bool
    /// - Parameter served: The settings from before the reload, which say what Safari was given.
    func recordReloadedSlots(_ slots: [ContentBlockerSlot], served: AspisConfiguration) async throws
    func exportBackup() async throws -> Data
    func importBackup(_ data: Data) async throws -> AspisConfiguration
    func reset(_ reset: SettingsReset) async throws -> AspisConfiguration
}

/// Atomic, local-only file store backed by the shared App Group container,
/// coordinated across processes (`Aspis` app + `AspisWebExtension.appex` + background tasks)
/// via POSIX advisory `flock`.
public actor AspisStore: AspisStoring {
    public static let maxBackupBytes = 2 * 1_024 * 1_024     // 2 MB
    public static let maxCustomRulesBytes = 512 * 1_024      // 512 KB
    public static let maxCustomSubscriptions = 50
    public static let maxDomainOverrideCount = 10_000

    public nonisolated let container: AppGroupContainer
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(container: AppGroupContainer = .shared()) {
        self.container = container
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }

    /// Like `loadConfigurationStrictly()`, but returns defaults when the file cannot be read at all.
    /// For display only: a path that later saves must use the strict variant or `mutateConfiguration`.
    public func loadConfiguration() async -> AspisConfiguration {
        do {
            return try await loadConfigurationStrictly()
        } catch {
            #if canImport(OSLog)
            AspisLog.storage.error("loadConfiguration failed: \(error.localizedDescription, privacy: .public)")
            #endif
            return AspisConfiguration()
        }
    }

    /// Loads the configuration, repairing a damaged `config.json` on the way (see `repairUnlocked`).
    /// Throws when the file cannot be read, so callers never replace valid user data with defaults.
    public func loadConfigurationStrictly() async throws -> AspisConfiguration {
        if let intact = try withAdvisoryLock(exclusive: false, { try loadIntactUnlocked() }) {
            return intact
        }
        // Repairing writes, so it needs the exclusive lock.
        return try withAdvisoryLock(exclusive: true) { try loadOrRepairUnlocked() }
    }

    /// The stored configuration at once, so the first screen does not show defaults. `nil` when it is missing or does
    /// not read. For display only: it does not wait for the lock, which another process may hold, and repairs nothing.
    public nonisolated func configurationForFirstScreen() -> AspisConfiguration? {
        guard FileManager.default.fileExists(atPath: container.configurationFileURL.path) else { return nil }
        return try? loadIntactUnlocked()
    }

    public func saveConfiguration(_ configuration: AspisConfiguration) async throws {
        try withAdvisoryLock(exclusive: true) {
            try saveConfigurationUnlocked(configuration)
        }
    }

    /// Performs an atomic cross-process read-modify-write on `config.json` under an exclusive `flock`,
    /// preventing lost updates between the main app, Safari Web Extension, and background tasks.
    /// Throws on transient I/O read errors rather than clobbering user data with defaults.
    public func mutateConfiguration<T: Sendable>(
        _ transform: @Sendable (inout AspisConfiguration) throws -> T
    ) async throws -> T {
        try withAdvisoryLock(exclusive: true) {
            var config = try loadOrRepairUnlocked()
            let result = try transform(&config)
            try saveConfigurationUnlocked(config)
            return result
        }
    }

    public func recordReloadedSlots(_ slots: [ContentBlockerSlot], served: AspisConfiguration) async throws {
        guard !slots.isEmpty else { return }
        _ = try await mutateConfiguration { config in
            for slot in slots {
                if let hash = served.servedHash(of: slot) {
                    config.reloadedSlotHashes[slot] = hash
                }
            }
        }
    }

    public func saveRawFilterList(_ text: String, listID: String) async throws {
        try container.ensureDirectoriesExist()
        let url = container.rawFilterListURL(for: listID)
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    public func loadRawFilterList(listID: String) async -> String? {
        let url = container.rawFilterListURL(for: listID)
        return try? String(contentsOf: url, encoding: .utf8)
    }

    public func deleteRawFilterList(listID: String) async {
        let url = container.rawFilterListURL(for: listID)
        try? FileManager.default.removeItem(at: url)
    }

    /// Deletes what earlier versions or removed lists left behind: downloaded lists that no setting names any more, compiled
    /// files this version does not write, and all but the newest copies of damaged settings.
    ///
    /// The user's choices are never touched, and nothing is deleted if they cannot be read.
    /// - Returns: The names of the deleted files.
    @discardableResult
    public func removeLeftovers(catalog: [BuiltInFilterList] = FilterListCatalog.all) async throws -> [String] {
        try withAdvisoryLock(exclusive: true) {
            let config = try loadOrRepairUnlocked()
            let lists = Set((catalog.map(\.id) + config.customSubscriptions.map(\.listID))
                .map { container.rawFilterListURL(for: $0).lastPathComponent })
            let compiled = Set((ContentBlockerSlot.allCases.map(container.compiledSlotURL(for:))
                + [container.webExtensionBundleFileURL, container.dnsBlocklistFileURL, container.dnsBlocklistBinaryURL, container.derivedStateFileURL])
                .map(\.lastPathComponent))
            let copies = files(in: container.baseURL).filter { $0.lastPathComponent.hasPrefix("config.corrupt-") }
                .sorted { $0.lastPathComponent > $1.lastPathComponent } // Their names begin with the time.
            let leftovers = files(in: container.filterListsDirectory).filter { !lists.contains($0.lastPathComponent) }
                + files(in: container.compiledRulesDirectory).filter { !compiled.contains($0.lastPathComponent) }
                + copies.dropFirst(3).filter { $0.lastPathComponent != config.pendingRecovery?.quarantinedFileName }
            return leftovers.compactMap { url in
                (try? FileManager.default.removeItem(at: url)).map { url.lastPathComponent }
            }
        }
    }

    /// Without folders and hidden files, such as one that is just being written.
    private func files(in directory: URL) -> [URL] {
        let contents = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey], options: .skipsHiddenFiles
        )
        return (contents ?? []).filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
    }

    @discardableResult
    public func saveCompiledSlot(_ payload: CompiledSlotPayload) async throws -> URL {
        try container.ensureDirectoriesExist()
        let url = container.compiledSlotURL(for: payload.slot)
        try payload.jsonData.write(to: url, options: .atomic)
        return url
    }

    public func compiledSlotURL(for slot: ContentBlockerSlot) async -> URL {
        container.compiledSlotURL(for: slot)
    }

    @discardableResult
    public func saveWebExtensionBundle(_ bundle: WebExtensionRuleBundle) async throws -> URL {
        try container.ensureDirectoriesExist()
        let compactEncoder = JSONEncoder()
        compactEncoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        compactEncoder.dateEncodingStrategy = .iso8601
        let data = try compactEncoder.encode(bundle)
        let url = container.webExtensionBundleFileURL
        try data.write(to: url, options: .atomic)
        return url
    }

    public func loadWebExtensionBundle() async -> WebExtensionRuleBundle? {
        guard let data = await loadWebExtensionBundleData() else { return nil }
        return try? decoder.decode(WebExtensionRuleBundle.self, from: data)
    }

    public func loadWebExtensionBundleData() async -> Data? {
        let url = container.webExtensionBundleFileURL
        return try? Data(contentsOf: url)
    }

    @discardableResult
    public func saveDNSBlocklist(_ domains: Set<String>) async throws -> URL {
        try container.ensureDirectoriesExist()
        let data = DNSDomainListCodec.serialize(domains)
        let url = container.dnsBlocklistFileURL
        try data.write(to: url, options: .atomic)
        return url
    }

    @discardableResult
    public func saveDNSBlocklistBinary(_ binaryData: Data) async throws -> URL {
        try container.ensureDirectoriesExist()
        let url = container.dnsBlocklistBinaryURL
        try binaryData.write(to: url, options: .atomic)
        return url
    }

    public func loadDNSBlocklist() async -> Set<String> {
        let url = container.dnsBlocklistFileURL
        guard let data = try? Data(contentsOf: url) else { return [] }
        return DNSDomainListCodec.parse(data)
    }

    public func loadDNSBlocklistBinaryData() async -> Data? {
        try? Data(contentsOf: container.dnsBlocklistBinaryURL)
    }

    public func hasAllCompiledFiles() async -> Bool {
        let files = ContentBlockerSlot.allCases.map(container.compiledSlotURL(for:))
            + [container.webExtensionBundleFileURL, container.dnsBlocklistBinaryURL]
        return files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }
    }

    public func exportBackup() async throws -> Data {
        let config = try await loadConfigurationStrictly()
        let backup = AspisBackup(from: config)
        return try encoder.encode(backup)
    }

    public func importBackup(_ data: Data) async throws -> AspisConfiguration {
        guard data.count <= Self.maxBackupBytes else {
            throw AspisStoreError.backupTooLarge(data.count)
        }
        let backup: AspisBackup
        do {
            backup = try decoder.decode(AspisBackup.self, from: data)
        } catch {
            throw AspisStoreError.invalidBackupData(error.localizedDescription)
        }
        let change = try Self.changes(of: backup)
        return try await replaceSettings { change(&$0) }
    }

    public func reset(_ reset: SettingsReset) async throws -> AspisConfiguration {
        try await replaceSettings { $0 = $0.resetting(reset) }
    }

    /// Keeps a copy of the settings from before.
    private func replaceSettings(_ change: @Sendable (inout AspisConfiguration) -> Void) async throws -> AspisConfiguration {
        try await mutateConfiguration { [container] current in
            try EarlierSettings.keep(current, in: container)
            change(&current)
            current.reloadedSlotHashes.removeAll() // So that Safari surely loads the rules again.
            return current
        }
    }

    /// Checks and cleans what a backup or another device brings, and returns what it changes in the settings.
    static func changes(of backup: AspisBackup) throws -> @Sendable (inout AspisConfiguration) -> Void {
        guard (1...AspisConfiguration.currentSchemaVersion).contains(backup.schemaVersion) else {
            throw AspisStoreError.unsupportedBackupSchema(backup.schemaVersion)
        }
        guard backup.customRulesText.utf8.count <= Self.maxCustomRulesBytes else {
            throw AspisStoreError.invalidBackupData(String(localized: "backup.too_many_rules", defaultValue: "It has too many rules.", bundle: .module))
        }

        // Validate & normalize domains
        let sanitizedAllowlist = Self.sanitizeDomains(backup.allowlistedDomains) { DomainNormalizer.normalizeDomain($0, stripSchemeAndPath: true, allowIPv4: true) }
        let exceptions = backup.websiteExceptions.map { all in
            AspisConfiguration.cleaned(all.prefix(Self.maxDomainOverrideCount).compactMap { exception in
                DomainNormalizer.website(from: exception.website).map { WebsiteException(website: $0, parts: exception.parts) }
            })
        }
        guard sanitizedAllowlist.count <= Self.maxDomainOverrideCount else {
            throw AspisStoreError.invalidBackupData(String(localized: "backup.too_many_websites", defaultValue: "It has too many paused websites.", bundle: .module))
        }

        var updatePolicy = backup.updatePolicy
        updatePolicy.minimumRefreshIntervalHours = min(
            max(UpdatePolicy.minRefreshHours, updatePolicy.minimumRefreshIntervalHours),
            UpdatePolicy.maxRefreshHours
        )
        let subscriptions = Self.sanitizeSubscriptions(backup.customSubscriptions)
        let dnsSettings = backup.dnsShieldSettings.map(Self.sanitizeDNSSettings)
        let enabledIDs = AspisConfiguration.addingNewLists(
            to: Set(
                backup.enabledListIDs
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            ),
            savedInVersion: backup.schemaVersion
        )

        return { [updatePolicy] current in
            current.enabledListIDs = enabledIDs
            current.customSubscriptions = subscriptions + current.customSubscriptions.filter(\.isFile)
            current.customRulesText = backup.customRulesText
            current.allowlistedDomains = sanitizedAllowlist
            sanitizedAllowlist.forEach { current.pauseEnds[$0] = nil }
            current.websiteExceptions = exceptions ?? current.websiteExceptions
            current.redirects = backup.redirects.map(AspisConfiguration.cleaned) ?? current.redirects
            // Sync dates describe the device that made the backup, not this one.
            let ownPolicy = current.updatePolicy
            current.updatePolicy = updatePolicy
            current.updatePolicy.lastSyncAttemptAt = ownPolicy.lastSyncAttemptAt
            current.updatePolicy.lastSuccessfulSyncAt = ownPolicy.lastSuccessfulSyncAt
            current.webExtensionSettings = backup.webExtensionSettings ?? current.webExtensionSettings
            current.dnsShieldSettings = dnsSettings ?? current.dnsShieldSettings
            current.aiSettings = backup.aiSettings ?? current.aiSettings
            current.addOns = backup.addOns ?? current.addOns
            current.interfaceSettings = backup.interfaceSettings ?? current.interfaceSettings
        }
    }

    // MARK: - Internal Unlocked Helpers & Cross-Process Advisory Lock

    private func loadOrRepairUnlocked() throws -> AspisConfiguration {
        if let intact = try loadIntactUnlocked() {
            return intact
        }
        return try repairUnlocked()
    }

    /// Returns `nil` when `config.json` exists but does not decode.
    private nonisolated func loadIntactUnlocked() throws -> AspisConfiguration? {
        guard let data = try readConfigurationDataUnlocked() else {
            return try withDerivedState(AspisConfiguration())
        }
        guard let config = try? decoder.decode(AspisConfiguration.self, from: data) else {
            return nil
        }
        return try withDerivedState(config, readFrom: data)
    }

    /// Returns `nil` when there is no `config.json` yet.
    private nonisolated func readConfigurationDataUnlocked() throws -> Data? {
        let url = container.configurationFileURL
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        } catch {
            throw AspisStoreError.readFailed(error.localizedDescription)
        }
    }

    /// Keeps a copy of the damaged file, saves every setting that is still readable, and records
    /// what was lost in `pendingRecovery` so the app can tell the user.
    private func repairUnlocked() throws -> AspisConfiguration {
        guard let data = try readConfigurationDataUnlocked() else {
            return try withDerivedState(AspisConfiguration())
        }
        // Whole seconds, as the JSON stores them, so the notice compares equal after a reload.
        let timestamp = Int(Date().timeIntervalSince1970)
        let suffix = UUID().uuidString.prefix(8).lowercased()
        let copyName = "config.corrupt-\(timestamp)-\(suffix).json"
        do {
            try data.write(to: container.baseURL.appendingPathComponent(copyName, isDirectory: false), options: .atomic)
        } catch {
            throw AspisStoreError.readFailed(error.localizedDescription)
        }

        let salvaged = SalvagedConfiguration(from: data, decoder: decoder, encoder: encoder)
        var config = try withDerivedState(salvaged.configuration, readFrom: data)
        // The compiled rules may reflect settings that were lost, so have them rebuilt.
        config.lastCompilationReport = nil
        config.pendingRecovery = ConfigurationRecovery(
            quarantinedFileName: copyName,
            recoveredAt: Date(timeIntervalSince1970: TimeInterval(timestamp)),
            lostItems: salvaged.lostItems
        )
        try saveConfigurationUnlocked(config)
        #if canImport(OSLog)
        AspisLog.storage.error("Repaired damaged config.json; original kept as \(copyName, privacy: .public)")
        #endif
        return config
    }

    /// - Parameter data: The content of `config.json`, if there is one.
    private nonisolated func withDerivedState(
        _ config: AspisConfiguration,
        readFrom data: Data? = nil
    ) throws -> AspisConfiguration {
        var config = config
        config.derivedState = DerivedState()

        // Versions up to 1.0.0 kept this state in `config.json`. If they wrote that file last, they
        // also replaced the lists and compiled files, so `derived-state.json` no longer fits them.
        if let data, (try? decoder.decode(EmbeddedStateProbe.self, from: data))?.isPresent == true {
            return config
        }

        let url = container.derivedStateFileURL
        guard FileManager.default.fileExists(atPath: url.path) else { return config }
        do {
            let stored = try Data(contentsOf: url)
            config.derivedState = (try? decoder.decode(DerivedState.self, from: stored)) ?? DerivedState()
            return config
        } catch {
            // Not the same as damaged: treating it as empty would overwrite good state.
            throw AspisStoreError.readFailed(error.localizedDescription)
        }
    }

    private struct EmbeddedStateProbe: Decodable {
        let isPresent: Bool
        private enum CodingKeys: CodingKey { case listStates }
        init(from decoder: any Decoder) throws {
            isPresent = try decoder.container(keyedBy: CodingKeys.self).contains(.listStates)
        }
    }

    private func saveConfigurationUnlocked(_ configuration: AspisConfiguration) throws {
        try container.ensureDirectoriesExist()
        // Derived state first. If the process dies in between, `config.json` is still the old one, and
        // a pending repair or upgrade is simply done again.
        try encoder.encode(configuration.derivedState).write(to: container.derivedStateFileURL, options: .atomic)
        var userSettings = configuration
        userSettings.updatePolicy.lastSyncAttemptAt = nil
        userSettings.updatePolicy.lastSuccessfulSyncAt = nil
        try encoder.encode(userSettings).write(to: container.configurationFileURL, options: .atomic)
        if container.isBlockingOff == configuration.isBlockingOn {
            if configuration.isBlockingOn {
                try FileManager.default.removeItem(at: container.blockingOffMarkerURL)
            } else {
                try Data().write(to: container.blockingOffMarkerURL)
            }
        }
    }

    private func withAdvisoryLock<T>(exclusive: Bool, _ body: () throws -> T) rethrows -> T {
        try? container.ensureDirectoriesExist()
        let lockURL = container.baseURL.appendingPathComponent(".aspis-config.lock")
        let fd = open(lockURL.path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else {
            return try body()
        }
        defer {
            _ = flock(fd, LOCK_UN)
            close(fd)
        }
        _ = flock(fd, exclusive ? LOCK_EX : LOCK_SH)
        return try body()
    }

    /// Only HTTPS addresses outside the local network, each ID once.
    private static func sanitizeSubscriptions(_ raw: [CustomSubscription]) -> [CustomSubscription] {
        var seenIDs: Set<String> = []
        return raw.prefix(maxCustomSubscriptions).compactMap { sub in
            let name = sub.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let address = sub.urlString.trimmingCharacters(in: .whitespacesAndNewlines)
            let id = sub.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty,
                  EphemeralHTTPSClient.publicURL(from: address) != nil,
                  !id.isEmpty, seenIDs.insert(id).inserted
            else { return nil }
            return CustomSubscription(
                id: id,
                name: String(name.prefix(120)),
                urlString: address,
                slot: sub.slot,
                isEnabled: sub.isEnabled,
                addedAt: sub.addedAt
            )
        }
    }

    private static func sanitizeDNSSettings(_ raw: DNSShieldSettings) -> DNSShieldSettings {
        var dns = raw
        dns.customBlockedDomains = sanitizeDomains(dns.customBlockedDomains, DomainNormalizer.serverName)
        dns.customAllowedDomains = sanitizeDomains(dns.customAllowedDomains, DomainNormalizer.serverName)
        dns.networkDNSDomains = sanitizeDomains(dns.networkDNSDomains, DomainNormalizer.serverName)
        let address = dns.customDoHURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        if !address.isEmpty {
            let url = URL(string: address)
            let isUsable = url?.scheme?.lowercased() == "https" && url?.host?.isEmpty == false
            dns.customDoHURLString = isUsable ? address : ""
        }
        return dns
    }

    private static func sanitizeDomains(_ raw: [String], _ clean: (String) -> String?) -> [String] {
        var unique: Set<String> = []
        unique.reserveCapacity(min(raw.count, maxDomainOverrideCount))
        for item in raw.prefix(maxDomainOverrideCount) {
            if let name = clean(item) { unique.insert(name) }
        }
        return unique.sorted()
    }
}
