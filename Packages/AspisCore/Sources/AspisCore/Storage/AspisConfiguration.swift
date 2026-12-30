// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisEngine
@_exported import AspisModel
import Foundation

/// A user-added filter list subscription (HTTPS URLs only).
public struct CustomSubscription: Codable, Equatable, Sendable, Identifiable, Hashable {
    public let id: String
    public var name: String
    public var urlString: String
    public var slot: ContentBlockerSlot
    public var isEnabled: Bool
    public let addedAt: Date

    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        urlString: String,
        slot: ContentBlockerSlot = .custom,
        isEnabled: Bool = true,
        addedAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.urlString = urlString
        self.slot = slot
        self.isEnabled = isEnabled
        self.addedAt = addedAt
    }

    public var url: URL? {
        URL(string: urlString)
    }
}

/// Conditional HTTP caching & freshness metadata stored per filter list.
public struct ListSyncState: Codable, Equatable, Sendable {
    public let listID: String
    public var etag: String?
    public var lastModified: String?
    /// Exact URL that produced `etag` / `lastModified`, preventing conditional headers from leaking to mirrors.
    public var etagOriginURLString: String?
    public var expiresAt: Date?
    /// Last parsed `! Expires:` duration from the list header (preserved across HTTP 304 replies).
    public var parsedExpiresSeconds: TimeInterval?
    public var lastCheckedAt: Date?
    public var lastUpdatedAt: Date?
    public var contentSHA256: String?
    public var byteCount: Int = 0
    public var title: String?
    public var version: String?
    public var lastError: String?
    public var consecutiveFailures: Int = 0
    public var nextRetryAfter: Date?
    public var sourceURLString: String?
    public var diffPath: String?
    public var diffExpiresAt: Date?
    public var lastUpdateWasDifferential: Bool = false
    /// Times in a row that the server sent a list much shorter than the stored one.
    public var shortAnswerCount: Int = 0
}

public extension ListSyncState {
    init(listID: String) { self.listID = listID }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        listID = try c.decode(String.self, forKey: .listID)
        etag = try c.decodeIfPresent(String.self, forKey: .etag)
        lastModified = try c.decodeIfPresent(String.self, forKey: .lastModified)
        etagOriginURLString = try c.decodeIfPresent(String.self, forKey: .etagOriginURLString)
        expiresAt = try c.decodeIfPresent(Date.self, forKey: .expiresAt)
        parsedExpiresSeconds = try c.decodeIfPresent(TimeInterval.self, forKey: .parsedExpiresSeconds)
        lastCheckedAt = try c.decodeIfPresent(Date.self, forKey: .lastCheckedAt)
        lastUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .lastUpdatedAt)
        contentSHA256 = try c.decodeIfPresent(String.self, forKey: .contentSHA256)
        byteCount = try c.decodeIfPresent(Int.self, forKey: .byteCount) ?? 0
        title = try c.decodeIfPresent(String.self, forKey: .title)
        version = try c.decodeIfPresent(String.self, forKey: .version)
        lastError = try c.decodeIfPresent(String.self, forKey: .lastError)
        consecutiveFailures = max(0, try c.decodeIfPresent(Int.self, forKey: .consecutiveFailures) ?? 0)
        nextRetryAfter = try c.decodeIfPresent(Date.self, forKey: .nextRetryAfter)
        sourceURLString = try c.decodeIfPresent(String.self, forKey: .sourceURLString)
        diffPath = try c.decodeIfPresent(String.self, forKey: .diffPath)
        diffExpiresAt = try c.decodeIfPresent(Date.self, forKey: .diffExpiresAt)
        lastUpdateWasDifferential = try c.decodeIfPresent(Bool.self, forKey: .lastUpdateWasDifferential) ?? false
        shortAnswerCount = try c.decodeIfPresent(Int.self, forKey: .shortAnswerCount) ?? 0
    }

    func isFresh(at now: Date) -> Bool {
        isFullListFresh(at: now) && now < diffExpiresAt ?? .distantFuture
    }

    func isFullListFresh(at now: Date) -> Bool {
        now < expiresAt ?? .distantPast
    }

    func isInFailureBackoff(at now: Date) -> Bool {
        now < nextRetryAfter ?? .distantPast
    }

    /// Computes capped exponential backoff (15m -> 30m -> 1h -> 2h -> 4h -> 6h max).
    static func failureBackoffInterval(forFailureCount count: Int) -> TimeInterval {
        let clampedExponent = min(max(0, count - 1), 5)
        let seconds = 900.0 * Double(1 << clampedExponent)
        return min(seconds, 6.0 * 3_600.0)
    }
}

/// Background update scheduling policy.
public struct UpdatePolicy: Codable, Equatable, Sendable {
    public var backgroundRefreshEnabled: Bool = true
    public var minimumRefreshIntervalHours: Int = 12
    public var preferUnmeteredNetwork: Bool = true
    /// Whether Aspis may ask if there is a newer version of itself.
    public var checksForNewVersions: Bool = true
    public var lastSyncAttemptAt: Date?
    public var lastSuccessfulSyncAt: Date?

    /// Whether automatic updates may use cellular data and hotspots.
    public var usesCellularData: Bool {
        get { !preferUnmeteredNetwork }
        set { preferUnmeteredNetwork = !newValue }
    }

    /// What automatic updates may use. Low Data Mode is the user's word for the whole device, so it always counts.
    var networks: AllowedNetworks { usesCellularData ? .allButLowData : .unmetered }

    func hasSameSchedule(as other: UpdatePolicy) -> Bool {
        backgroundRefreshEnabled == other.backgroundRefreshEnabled && intervalSeconds == other.intervalSeconds
    }

    public static let minRefreshHours = 1
    public static let maxRefreshHours = 720 // 30 days

    public var intervalSeconds: TimeInterval {
        let clampedHours = min(max(Self.minRefreshHours, minimumRefreshIntervalHours), Self.maxRefreshHours)
        return TimeInterval(clampedHours) * 3_600.0
    }
}

// Every group of settings reads itself like this: what the file does not have yet, because an older version wrote it, keeps
// its default. In an extension, so that the types also keep their own initializers.
extension UpdatePolicy {
    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        backgroundRefreshEnabled = try c.decodeIfPresent(Bool.self, forKey: .backgroundRefreshEnabled) ?? backgroundRefreshEnabled
        minimumRefreshIntervalHours = try c.decodeIfPresent(Int.self, forKey: .minimumRefreshIntervalHours) ?? minimumRefreshIntervalHours
        preferUnmeteredNetwork = try c.decodeIfPresent(Bool.self, forKey: .preferUnmeteredNetwork) ?? preferUnmeteredNetwork
        checksForNewVersions = try c.decodeIfPresent(Bool.self, forKey: .checksForNewVersions) ?? checksForNewVersions
        lastSyncAttemptAt = try c.decodeIfPresent(Date.self, forKey: .lastSyncAttemptAt)
        lastSuccessfulSyncAt = try c.decodeIfPresent(Date.self, forKey: .lastSuccessfulSyncAt)
    }
}

/// Settings of Aspis: Extra.
public struct WebExtensionSettings: Codable, Equatable, Sendable {
    public var enableScriptlets: Bool = true
    /// Something harmless in place of a blocked file (`RedirectRule`).
    public var enableStandIns: Bool = true
    public var enableHTMLFilters: Bool = true
    /// What a page may not do (`ContentPolicyRule`).
    public var enablePagePolicies: Bool = true
    public var enableProceduralCosmetics: Bool = true
    public var enableBannerClicks: Bool = true
    public var enableTrackingParamStripping: Bool = true
    public var skipsTrackingPages: Bool = true
    public var showBadgeCounts: Bool = true
}

extension WebExtensionSettings {
    public init(from decoder: any Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enableScriptlets = try c.decodeIfPresent(Bool.self, forKey: .enableScriptlets) ?? enableScriptlets
        enableProceduralCosmetics = try c.decodeIfPresent(Bool.self, forKey: .enableProceduralCosmetics) ?? enableProceduralCosmetics
        // These are newer than the switch for scriptlets: who has turned those off does not want them either.
        enableStandIns = try c.decodeIfPresent(Bool.self, forKey: .enableStandIns) ?? enableScriptlets
        enableHTMLFilters = try c.decodeIfPresent(Bool.self, forKey: .enableHTMLFilters) ?? enableScriptlets
        enablePagePolicies = try c.decodeIfPresent(Bool.self, forKey: .enablePagePolicies) ?? enableScriptlets
        enableBannerClicks = try c.decodeIfPresent(Bool.self, forKey: .enableBannerClicks) ?? enableScriptlets
        enableTrackingParamStripping = try c.decodeIfPresent(Bool.self, forKey: .enableTrackingParamStripping) ?? enableTrackingParamStripping
        // Newer than the switch for parameters: who has turned that off wants links as they are.
        skipsTrackingPages = try c.decodeIfPresent(Bool.self, forKey: .skipsTrackingPages) ?? enableTrackingParamStripping
        showBadgeCounts = try c.decodeIfPresent(Bool.self, forKey: .showBadgeCounts) ?? showBadgeCounts
    }
}

/// The app's colours, one for each colour of the app icon.
public enum AppTheme: String, Codable, CaseIterable, Identifiable, Sendable {
    case teal, bronze, indigo, crimson

    public var id: Self { self }
}

/// How the app presents itself.
public struct InterfaceSettings: Codable, Equatable, Sendable {
    /// Whether the app also shows filter lists, custom rules, the DNS Shield's settings and technical details.
    public var isAdvanced: Bool
    public var theme: AppTheme

    public init(isAdvanced: Bool = false, theme: AppTheme = .teal) {
        self.isAdvanced = isAdvanced
        self.theme = theme
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isAdvanced = try c.decodeIfPresent(Bool.self, forKey: .isAdvanced) ?? false
        // A backup from a newer version may name a theme this one does not have.
        theme = try c.decodeIfPresent(String.self, forKey: .theme).flatMap(AppTheme.init) ?? .teal
    }
}

/// What the person chose, as it is in `config.json`.
///
/// `config.json` holds only the user's own settings. The rebuildable part is stored separately
/// as `DerivedState`; `AspisStore` joins the two on load and splits them on save.
public struct AspisConfiguration: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 8

    public var schemaVersion: Int = Self.currentSchemaVersion
    /// The switch for all blocking. The add-ons work without it. Not part of a backup, as it is about now and not a preference.
    public var isBlockingOn = true
    /// Off to see whether an own rule or list breaks a website. Like the switch above, it is about now, so neither
    /// a backup nor another device brings it. Adding a rule turns it on again.
    public var usesOwnRules = true
    public var enabledListIDs: Set<String>
    /// The languages whose lists `addLists(forLanguages:)` has dealt with on this device.
    public var knownLanguages: Set<String> = []
    public var customSubscriptions: [CustomSubscription] = []
    public var customRulesText: String = "" {
        didSet { forgetNotesWithoutRule() }
    }
    /// What each hidden part was, by its rule. Changed with `hide(_:as:)`.
    public internal(set) var hiddenPartNotes: [String: HiddenPartNote] = [:]
    /// Where someone paused Aspis without an end. See `pausedWebsites` for all.
    public var allowlistedDomains: [String] = []
    /// Until when Aspis is paused on other websites. Changed with `setPauseEnd(_:on:)`.
    public internal(set) var pauseEnds: [String: Date] = [:]
    /// Where a part of Aspis is left out. Changed with `setPartsOff(_:on:)`.
    public internal(set) var websiteExceptions: [WebsiteException] = []
    /// Added with `add(_:)`.
    public var redirects: [OwnRedirect] = []
    public var updatePolicy: UpdatePolicy = UpdatePolicy()
    public var webExtensionSettings: WebExtensionSettings = WebExtensionSettings()
    public var dnsShieldSettings: DNSShieldSettings = DNSShieldSettings()
    public var aiSettings: AISettings = AISettings()
    public var interfaceSettings: InterfaceSettings = InterfaceSettings()
    public var addOns: AddOnSettings = AddOnSettings()
    /// Set when a damaged `config.json` was repaired, until the user dismisses the notice.
    public var pendingRecovery: ConfigurationRecovery?

    // Rebuildable state, stored as `DerivedState` and not in `config.json`.
    public var listStates: [String: ListSyncState] = [:]
    public var compiledSlotHashes: [ContentBlockerSlot: String] = [:]
    /// Hashes that `SFContentBlockerManager.reloadContentBlocker` confirmed loaded in Safari.
    /// Kept separate from `compiledSlotHashes` so failed/expired reloads are automatically retried.
    public var reloadedSlotHashes: [ContentBlockerSlot: String] = [:]
    public var webExtensionBundleHash: String?
    public var dnsBlocklistHash: String?
    public var lastCompilationReport: CompilationReport?
    public var compilerRevision: Int?
    /// `ruleChoicesFingerprint` at the last full compile.
    public var compiledChoices: String?
    /// Aspis: Extra reported that it may run on every website. Stays true, so that setup is not shown again when
    /// another Safari profile allows less, until Safari says that Aspis: Extra is off.
    public var extraRunsOnEveryWebsite = false
    /// Switches Safari once said were on. One of them that is off now went off without Aspis, for example after an update.
    public var safariSwitchesSeenOn: Set<SafariSwitch> = []

    public init(enabledListIDs: Set<String> = Self.defaultEnabledListIDs) {
        self.enabledListIDs = enabledListIDs
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case schemaVersion, isBlockingOn, usesOwnRules, enabledListIDs, customSubscriptions, customRulesText, hiddenPartNotes
        case allowlistedDomains, pauseEnds, websiteExceptions, redirects, updatePolicy, webExtensionSettings, dnsShieldSettings
        case aiSettings, interfaceSettings, addOns, pendingRecovery, knownLanguages
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let savedVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        schemaVersion = max(savedVersion, Self.currentSchemaVersion)
        enabledListIDs = Self.addingNewLists(
            to: try c.decodeIfPresent(Set<String>.self, forKey: .enabledListIDs) ?? Self.defaultEnabledListIDs,
            savedInVersion: savedVersion
        )
        knownLanguages = try c.decodeIfPresent(Set<String>.self, forKey: .knownLanguages) ?? []
        isBlockingOn = try c.decodeIfPresent(Bool.self, forKey: .isBlockingOn) ?? true
        usesOwnRules = try c.decodeIfPresent(Bool.self, forKey: .usesOwnRules) ?? true
        customSubscriptions = try c.decodeIfPresent([CustomSubscription].self, forKey: .customSubscriptions) ?? []
        customRulesText = try c.decodeIfPresent(String.self, forKey: .customRulesText) ?? ""
        hiddenPartNotes = try c.decodeIfPresent([String: HiddenPartNote].self, forKey: .hiddenPartNotes) ?? [:]
        allowlistedDomains = try c.decodeIfPresent([String].self, forKey: .allowlistedDomains) ?? []
        pauseEnds = try c.decodeIfPresent([String: Date].self, forKey: .pauseEnds) ?? [:]
        websiteExceptions = try c.decodeIfPresent([WebsiteException].self, forKey: .websiteExceptions) ?? []
        redirects = try c.decodeIfPresent([OwnRedirect].self, forKey: .redirects) ?? []
        updatePolicy = try c.decodeIfPresent(UpdatePolicy.self, forKey: .updatePolicy) ?? UpdatePolicy()
        webExtensionSettings = try c.decodeIfPresent(WebExtensionSettings.self, forKey: .webExtensionSettings) ?? WebExtensionSettings()
        dnsShieldSettings = try c.decodeIfPresent(DNSShieldSettings.self, forKey: .dnsShieldSettings) ?? DNSShieldSettings()
        aiSettings = try c.decodeIfPresent(AISettings.self, forKey: .aiSettings) ?? AISettings()
        // Someone who already has rules or lists of their own would miss them in standard mode.
        interfaceSettings = try c.decodeIfPresent(InterfaceSettings.self, forKey: .interfaceSettings)
            ?? InterfaceSettings(isAdvanced: !customRulesText.isEmpty || !customSubscriptions.isEmpty)
        addOns = try c.decodeIfPresent(AddOnSettings.self, forKey: .addOns) ?? AddOnSettings()
        pendingRecovery = try? c.decodeIfPresent(ConfigurationRecovery.self, forKey: .pendingRecovery)
    }

    /// Identifies the user's choices that the compiled rules depend on. It differs from `compiledChoices` when a
    /// change was saved but not compiled, for example because iOS closed the app in between.
    public var ruleChoicesFingerprint: String {
        struct Choices: Encodable {
            let lists: [String]
            let subscriptions: [CustomSubscription]
            let rules: String
            let allowlist: [String]
            let stripsTrackingParameters: Bool
            let dnsBlocked: [String]
            let dnsAllowed: [String]
            // Absent while nothing is changed, so that nothing is compiled again just because these choices exist.
            let ownRulesAreOff: Bool?
            let exceptions: [WebsiteException]?
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try? encoder.encode(Choices(
            lists: enabledListIDs.sorted(),
            subscriptions: customSubscriptions,
            rules: customRulesText,
            allowlist: pausedWebsites,
            stripsTrackingParameters: webExtensionSettings.enableTrackingParamStripping,
            dnsBlocked: dnsShieldSettings.customBlockedDomains,
            dnsAllowed: dnsShieldSettings.customAllowedDomains,
            ownRulesAreOff: usesOwnRules ? nil : true,
            exceptions: websiteExceptions.isEmpty ? nil : websiteExceptions
        ))
        return (data ?? Data()).sha256Hex
    }

    /// The own lists that apply now.
    var activeSubscriptions: [CustomSubscription] { usesOwnRules ? customSubscriptions.filter(\.isEnabled) : [] }

    /// The own rules that apply now.
    var activeRulesText: String { usesOwnRules ? customRulesText.trimmingCharacters(in: .whitespacesAndNewlines) : "" }

    /// The slots that just changed and those an earlier reload failed for. While blocking is off, new rules change nothing.
    public func slotsToReload(changed: [ContentBlockerSlot]) -> [ContentBlockerSlot] {
        Array(Set(isBlockingOn ? changed : []).union(slotsPendingSafariReload))
    }

    /// Names what the content blocker hands to Safari now: the hash of the compiled rules, if there are any.
    func servedHash(of slot: ContentBlockerSlot) -> String? {
        isBlockingOn ? compiledSlotHashes[slot] : "blocking-off"
    }

    /// The slots for which Safari has not confirmed that it took what the content blocker hands over now.
    public var slotsPendingSafariReload: [ContentBlockerSlot] {
        ContentBlockerSlot.allCases.filter { slot in
            guard let served = servedHash(of: slot) else { return false }
            return reloadedSlotHashes[slot] != served
        }
    }

    /// The lists that joined what a category turns on, and the version of the settings since when.
    private static let joinedLists: [(version: Int, category: ProtectionCategory, listIDs: Set<String>)] = [
        (5, .ads, ["adguard-mobile"]),
        (6, .ads, ["hagezi-light"]),
        (7, .cookieBanners, ["easylist-cookies"]),
        (7, .popups, ["easylist-newsletters", "easylist-notifications", "easylist-chat", "easylist-annoyances"]),
        (8, .popups, ["adguard-popups", "adguard-app-banners"]),
    ]

    /// Switches on the lists that joined a category after these choices were saved, for someone who has the whole
    /// category on. It happens once: the choices are saved with the current version afterwards.
    static func addingNewLists(to listIDs: Set<String>, savedInVersion version: Int) -> Set<String> {
        var result = listIDs
        for category in ProtectionCategory.allCases {
            let new = joinedLists.filter { $0.version > version && $0.category == category }.reduce(into: Set<String>()) { $0.formUnion($1.listIDs) }
            if listIDs.isSuperset(of: category.recommendedListIDs.subtracting(new)) { result.formUnion(new) }
        }
        return result
    }

    /// The choices for Aspis: Extra as they apply now: none of its blocking while blocking is off.
    public var effectiveWebExtensionSettings: WebExtensionSettings {
        var settings = webExtensionSettings
        if !isBlockingOn {
            settings.enableScriptlets = false
            settings.enableStandIns = false
            settings.enableHTMLFilters = false
            settings.enablePagePolicies = false
            settings.enableProceduralCosmetics = false
            settings.enableBannerClicks = false
            settings.enableTrackingParamStripping = false
            settings.skipsTrackingPages = false
        }
        return settings
    }

    /// Default curated uBlock Origin–inspired baseline enabled on first launch.
    public static let defaultEnabledListIDs = Set(FilterListCatalog.all.filter(\.defaultEnabled).map(\.id))
}

/// Portable local JSON backup of user settings, subscriptions, allowlist, and custom rules.
public struct AspisBackup: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let exportedAt: Date
    public let enabledListIDs: [String]
    public let customSubscriptions: [CustomSubscription]
    public let customRulesText: String
    public let allowlistedDomains: [String]
    public let websiteExceptions: [WebsiteException]?
    public let redirects: [OwnRedirect]?
    public let updatePolicy: UpdatePolicy
    public let webExtensionSettings: WebExtensionSettings?
    public let dnsShieldSettings: DNSShieldSettings?
    public let aiSettings: AISettings?
    public let interfaceSettings: InterfaceSettings?
    public let addOns: AddOnSettings?

    public init(from configuration: AspisConfiguration, exportedAt: Date = .now) {
        self.schemaVersion = AspisConfiguration.currentSchemaVersion
        self.exportedAt = exportedAt
        self.enabledListIDs = configuration.enabledListIDs.sorted()
        self.customSubscriptions = configuration.customSubscriptions.filter { !$0.isFile }
        self.customRulesText = configuration.customRulesText
        self.allowlistedDomains = configuration.allowlistedDomains.sorted()
        self.websiteExceptions = configuration.websiteExceptions
        self.redirects = configuration.redirects
        self.updatePolicy = configuration.updatePolicy
        self.webExtensionSettings = configuration.webExtensionSettings
        self.dnsShieldSettings = configuration.dnsShieldSettings
        self.aiSettings = configuration.aiSettings
        self.interfaceSettings = configuration.interfaceSettings
        self.addOns = configuration.addOns
    }
}
