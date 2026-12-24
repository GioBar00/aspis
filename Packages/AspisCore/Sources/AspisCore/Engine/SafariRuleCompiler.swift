// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

// MARK: - Safari Content Blocker JSON Schema

/// Single Safari Content Blocker JSON rule (`trigger` + `action`).
public struct SafariContentBlockerRule: Codable, Equatable, Sendable, Hashable {
    public struct Trigger: Codable, Equatable, Sendable, Hashable {
        public let urlFilter: String
        public var urlFilterIsCaseSensitive: Bool?
        public var ifDomain: [String]?
        public var unlessDomain: [String]?
        public var resourceType: [String]?
        public var loadType: [String]?
        public var loadContext: [String]?

        enum CodingKeys: String, CodingKey {
            case urlFilter = "url-filter"
            case urlFilterIsCaseSensitive = "url-filter-is-case-sensitive"
            case ifDomain = "if-domain"
            case unlessDomain = "unless-domain"
            case resourceType = "resource-type"
            case loadType = "load-type"
            case loadContext = "load-context"
        }
    }

    public struct Action: Codable, Equatable, Sendable, Hashable {
        public enum ActionType: String, Codable, Equatable, Sendable, Hashable {
            case block = "block"
            case cssDisplayNone = "css-display-none"
            case ignorePreviousRules = "ignore-previous-rules"
        }

        public let type: ActionType
        public var selector: String?
    }

    public let trigger: Trigger
    public let action: Action

    /// Inert sentinel rule emitted when a slot has zero active rules, since WebKit rejects empty `[]`.
    public static let inertSentinel = SafariContentBlockerRule(
        trigger: Trigger(urlFilter: "^https?://aspis-noop\\.invalid/"),
        action: Action(type: .block)
    )

    /// `ignore-previous-rules` for everything on the pages of these sites, given as `*example.com`.
    static func exemptingPages(of domains: [String]) -> SafariContentBlockerRule {
        SafariContentBlockerRule(
            trigger: Trigger(urlFilter: ".*", ifDomain: domains),
            action: Action(type: .ignorePreviousRules)
        )
    }
}

// MARK: - Compilation Outputs & Diagnostics

public struct CompiledSlotPayload: Sendable, Equatable {
    public let slot: ContentBlockerSlot
    public let ruleCount: Int
    public let overflowCount: Int
    public let jsonData: Data
    public let sha256: String
    public let isSentinelOnly: Bool

    /// An empty list becomes the harmless sentinel rule: Safari rejects an empty array.
    public init(slot: ContentBlockerSlot, rules: [SafariContentBlockerRule], overflowCount: Int = 0) {
        self.slot = slot
        isSentinelOnly = rules.isEmpty || rules == [.inertSentinel]
        ruleCount = isSentinelOnly ? 0 : rules.count
        self.overflowCount = overflowCount
        // If encoding ever failed, the sentinel is still valid where `[]` is not.
        jsonData = (try? Self.encoded(rules.isEmpty ? [.inertSentinel] : rules))
            ?? Data(#"[{"action":{"type":"block"},"trigger":{"url-filter":"^https?://aspis-noop\\.invalid/"}}]"#.utf8)
        sha256 = jsonData.sha256Hex
    }

    /// Same as encoding all rules at once, but on all cores: a full blocker has 150,000 of them.
    private static func encoded(_ rules: [SafariContentBlockerRule]) throws -> Data {
        let size = 8_192
        let parts = stride(from: 0, to: rules.count, by: size).map { rules[$0..<min($0 + size, rules.count)] }
        let encodedParts = parts.concurrentMap { part in
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return Result { try encoder.encode(Array(part)) }
        }
        var data = Data("[".utf8)
        for (number, part) in encodedParts.enumerated() {
            if number > 0 { data.append(UInt8(ascii: ",")) }
            data.append(try part.get().dropFirst().dropLast())
        }
        data.append(UInt8(ascii: "]"))
        return data
    }
}

public struct SlotCompilationSummary: Codable, Sendable, Equatable {
    public let slot: ContentBlockerSlot
    public let ruleCount: Int
    public let overflowCount: Int
    public let sha256: String
    public let byteCount: Int
}

public struct CompilationReport: Codable, Sendable, Equatable {
    public let compiledAt: Date
    public let slots: [SlotCompilationSummary]
    public let totalNativeRules: Int
    public let scriptletRulesCaptured: Int
    public let proceduralCosmeticRulesCaptured: Int
    public let dnsDomainsExtracted: Int
    public let badFilterCancellations: Int
    public let skippedRuleCounts: [SkipReason: Int]
    // Layer 2 (v0.2 Web Extension) metrics
    public var activeScriptletRules: Int = 0
    public var activeProceduralRules: Int = 0
    public var dnrRemoveParamRules: Int = 0
    public var webExtensionBundleSHA256: String?

    private enum CodingKeys: String, CodingKey {
        case compiledAt, slots, totalNativeRules, scriptletRulesCaptured
        case proceduralCosmeticRulesCaptured, dnsDomainsExtracted
        case badFilterCancellations, skippedRuleCounts
        case activeScriptletRules, activeProceduralRules, dnrRemoveParamRules, webExtensionBundleSHA256
    }
}

public extension CompilationReport {
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        compiledAt = try c.decode(Date.self, forKey: .compiledAt)
        slots = try c.decode([SlotCompilationSummary].self, forKey: .slots)
        totalNativeRules = try c.decode(Int.self, forKey: .totalNativeRules)
        scriptletRulesCaptured = try c.decode(Int.self, forKey: .scriptletRulesCaptured)
        proceduralCosmeticRulesCaptured = try c.decode(Int.self, forKey: .proceduralCosmeticRulesCaptured)
        dnsDomainsExtracted = try c.decode(Int.self, forKey: .dnsDomainsExtracted)
        badFilterCancellations = try c.decode(Int.self, forKey: .badFilterCancellations)
        skippedRuleCounts = try c.decode([SkipReason: Int].self, forKey: .skippedRuleCounts)
        activeScriptletRules = try c.decodeIfPresent(Int.self, forKey: .activeScriptletRules) ?? 0
        activeProceduralRules = try c.decodeIfPresent(Int.self, forKey: .activeProceduralRules) ?? 0
        dnrRemoveParamRules = try c.decodeIfPresent(Int.self, forKey: .dnrRemoveParamRules) ?? 0
        webExtensionBundleSHA256 = try c.decodeIfPresent(String.self, forKey: .webExtensionBundleSHA256)
    }
}

public struct CompilationOutput: Sendable {
    public let payloads: [ContentBlockerSlot: CompiledSlotPayload]
    public let report: CompilationReport
    /// Extracted pure domains ready for Layer 3 (local NetworkExtension DNS filtering).
    public let dnsDomains: Set<String>
    /// Domains explicitly allowlisted via unqualified `@@||domain^` or `@@||domain^$document` rules.
    public var dnsAllowedDomains: Set<String> = []
}

// MARK: - Compiler

/// Compiles parsed uBO/ABP/Hosts filter lists, custom rules, and user allowlists into
/// WebKit-verified Safari Content Blocker JSON sharded across all five slots.
public struct SafariRuleCompiler: Sendable {
    public let maxRulesPerSlot: Int
    public let maxCosmeticSelectorsPerChunk: Int
    public let maxCosmeticChunkBytes: Int

    public init(
        maxRulesPerSlot: Int = ContentBlockerSlot.maxRulesPerSlot,
        maxCosmeticSelectorsPerChunk: Int = 250,
        maxCosmeticChunkBytes: Int = 16_384
    ) {
        self.maxRulesPerSlot = maxRulesPerSlot
        self.maxCosmeticSelectorsPerChunk = max(1, maxCosmeticSelectorsPerChunk)
        self.maxCosmeticChunkBytes = max(256, maxCosmeticChunkBytes)
    }

    /// The frames a site-specific hiding rule is for.
    private enum CosmeticFrame: Hashable {
        case host(String)
        case entity(EntityDomain)

        var sortKey: String {
            switch self {
            case .host(let host): return host
            case .entity(let entity): return "\(entity.name).*"
            }
        }

        var urlFilter: String? {
            switch self {
            case .host(let host): return WebKitRegexTranslator.regexForDomain(host)
            case .entity(let entity): return entity.urlFilter
            }
        }
    }

    private struct CosmeticScopeKey: Hashable, Comparable {
        /// `nil` for a generic rule, which applies on every page.
        let frame: CosmeticFrame?
        let unlessDomain: [String]?

        static func < (lhs: CosmeticScopeKey, rhs: CosmeticScopeKey) -> Bool {
            let lFrame = lhs.frame?.sortKey ?? ""
            let rFrame = rhs.frame?.sortKey ?? ""
            if lFrame != rFrame {
                return lFrame < rFrame
            }
            let lUnless = lhs.unlessDomain ?? []
            let rUnless = rhs.unlessDomain ?? []
            return lUnless.lexicographicallyPrecedes(rUnless)
        }
    }

    /// Rules in the order they were added, without repeats.
    private struct UniqueRules {
        var rules: [SafariContentBlockerRule] = []
        private var seen: Set<SafariContentBlockerRule> = []

        mutating func append(_ rule: SafariContentBlockerRule) {
            if seen.insert(rule).inserted { rules.append(rule) }
        }

        func merged(with others: UniqueRules) -> [SafariContentBlockerRule] {
            rules + others.rules.filter { !seen.contains($0) }
        }
    }

    private struct SlotBuckets {
        /// Blocks that leave out some hosts or sites, each followed by its `ignore-previous-rules` rules. They come
        /// before all other blocks, so the exceptions cannot lift those. The ones for pages and frames also come
        /// before the generic hides, or a left-out page would lose these.
        var exceptedPageBlocks: [SafariContentBlockerRule] = []
        var exceptedBlocks: [SafariContentBlockerRule] = []
        var exceptedCount: Int { exceptedPageBlocks.count + exceptedBlocks.count }
        private var seenExceptedBlocks: Set<[SafariContentBlockerRule]> = []

        var networkBlocks = UniqueRules()
        var networkExceptions = UniqueRules()
        var importantBlocks = UniqueRules()
        var documentExceptions = UniqueRules()
        var cosmeticGroups: [CosmeticScopeKey: Set<String>] = [:]

        mutating func appendExceptedBlock(_ group: [SafariContentBlockerRule]) {
            guard seenExceptedBlocks.insert(group).inserted else { return }
            func isForPages(_ rule: SafariContentBlockerRule) -> Bool { rule.trigger.resourceType?.contains(ResourceType.document.rawValue) ?? true }
            exceptedPageBlocks += group.filter(isForPages)
            exceptedBlocks += group.filter { !isForPages($0) }
        }
    }

    private typealias CosmeticRules = (generic: [SafariContentBlockerRule], specific: [SafariContentBlockerRule])

    /// What the `#@#` rules for one selector leave out.
    private struct CosmeticExceptions {
        /// `#@#.ad`
        var isEverywhere = false
        /// `example.com#@#.ad`
        var hosts: Set<String> = []
        var entities: Set<EntityDomain> = []
        /// `~example.com#@#.ad` turns the selector off everywhere except here. Never treated as global.
        var onlyKeptOn: Set<String> = []
    }

    /// The domains for Layer 3, gathered while the rules are compiled.
    private struct DNSDomains {
        var blocked: Set<String> = []
        /// Hosts that DNS blocks even where a list makes an exception for some sites: named by a hosts
        /// list, which is written for DNS, or by the user's own rules.
        var deliberate: Set<String> = []
        var partlyAllowed: Set<String> = []
        private var important: Set<String> = []
        private var allowed: Set<String> = []
        private var documentAllowed: Set<String> = []

        /// - Parameter domain: The rule's `unconditionalDomain`.
        mutating func add(_ rule: NetworkRule, domain: String?) {
            guard let domain else { return }
            if rule.isException {
                if rule.isDocumentRule { documentAllowed.insert(domain) } else { allowed.insert(domain) }
            } else if !rule.isDocumentRule {
                blocked.insert(domain)
                if rule.isImportant { important.insert(domain) }
                if rule.slot == .custom { deliberate.insert(domain) }
            }
        }

        /// Honors unqualified `@@||domain^`, except when overridden by `$important`, and `@@||domain^$document`.
        func resolved() -> (blocked: Set<String>, allowed: Set<String>) {
            let needed = hostsToKeepReachable()
            let allowed = allowed.subtracting(important).union(documentAllowed).union(needed.allowed)
            return (blocked.subtracting(needed.unblocked).subtracting(allowed), allowed)
        }

        /// DNS blocks a host for everyone or not at all. So where a list blocks a host but needs it on some
        /// sites, DNS has to leave it alone, and the blockers inside Safari apply the precise rule.
        ///
        /// - Returns: Hosts to take off the DNS blocklist, and hosts to allow below a domain that stays on it.
        private func hostsToKeepReachable() -> (unblocked: Set<String>, allowed: Set<String>) {
            var unblocked: Set<String> = []
            var allowed: Set<String> = []
            for host in partlyAllowed {
                let labels = host.split(separator: ".")
                let blockers = labels.indices.map { labels[$0...].joined(separator: ".") }.filter(blocked.contains)
                guard !blockers.isEmpty, !blockers.contains(where: { deliberate.contains($0) || important.contains($0) })
                else { continue }
                if blockers.contains(host) { unblocked.insert(host) }
                if blockers.contains(where: { $0 != host }) { allowed.insert(host) }
            }
            return (unblocked, allowed)
        }
    }

    public func compile(
        parsedLists: [ParsedFilterList],
        allowlistedDomains: [String] = [],
        now: Date = .now
    ) -> CompilationOutput {
        var skipCounts: [SkipReason: Int] = [:]
        func skip(_ reason: SkipReason, count: Int = 1) {
            if count > 0 { skipCounts[reason, default: 0] += count }
        }
        var badFilterCancellations = 0
        var dns = DNSDomains()
        var buckets = Dictionary(uniqueKeysWithValues: ContentBlockerSlot.allCases.map { ($0, SlotBuckets()) })

        // Cross-slot exceptions mirrored into every active slot so `ublock-unbreak`,
        // `ublock-quick-fixes`, `starter-unbreak`, and user `@@` rules can unblock ANY slot.
        var globalNetworkExceptions = UniqueRules()
        var globalDocumentExceptions = UniqueRules()

        // 1. Collect what applies across all lists: `$badfilter`, and the exceptions from hiding rules
        let badFilters = BadFilters(parsedLists)

        // `@@…$generichide` / `$elemhide` sites: an `ignore-previous-rules` rule for every load on the site,
        // placed right after the generic hides and before any block, so it turns off those hides and
        // nothing else. Mirrored into every slot, like `$document` exceptions. `$specifichide` / `$elemhide`
        // sites are taken out of the site-specific hides instead, since an ordering cannot turn those off
        // without lifting the blocks before them.
        let hideExceptions = CosmeticFilteringExceptions(parsedLists, badFilters: badFilters)
        skip(.unsupportedModifier, count: hideExceptions.unsupportedCount)
        var specificHideHosts = hideExceptions.specificHosts
        // The lists hide the whole of a page such as consent.google.com, because a scriptlet answers it with "Reject all".
        // Aspis does not have that scriptlet, so the hide would leave an empty page nobody can get past.
        if AuditedScriptlet.resolve("trusted-click-element") == nil {
            for rule in parsedLists.lazy.flatMap(\.scriptletRules) where rule.name == "trusted-click-element" && !rule.isException {
                specificHideHosts.formUnion(rule.expandedIncludeDomains.filter { $0.hasPrefix("consent.") })
            }
        }

        var cosmeticExceptions: [String: CosmeticExceptions] = [:]
        for cos in parsedLists.lazy.flatMap(\.cosmeticRules) where cos.isException {
            if cos.widensWithoutEntities(expandsExcludedEntities: false) {
                skip(.unsupportedDomainConstraint)
            } else if !cos.includeDomains.isEmpty || !cos.entities.include.isEmpty {
                cosmeticExceptions[cos.selector, default: .init()].hosts.formUnion(cos.includeDomains)
                cosmeticExceptions[cos.selector, default: .init()].entities.formUnion(cos.entities.include)
            } else if cos.excludeDomains.isEmpty {
                cosmeticExceptions[cos.selector, default: .init()].isEverywhere = true
            } else {
                cosmeticExceptions[cos.selector, default: .init()].onlyKeptOn.formUnion(cos.excludeDomains)
            }
        }

        // 2. Compile each list's rules into its target slot
        for list in parsedLists {
            for skipped in list.skippedRules { skip(skipped.reason) }

            // 2a. Host rules -> Safari domain block + DNS domain set (honoring pure-domain `$badfilter`)
            for host in list.hostRules {
                guard let normalized = DomainNormalizer.normalizeDomain(host.domain) else { continue }
                if badFilters.domains.contains(normalized) {
                    badFilterCancellations += 1
                    skip(.cancelledByBadFilter)
                    continue
                }
                dns.blocked.insert(normalized)
                dns.deliberate.insert(normalized)
                if let regex = WebKitRegexTranslator.regexForDomain(normalized) {
                    buckets[host.slot]?.networkBlocks.append(
                        SafariContentBlockerRule(trigger: .init(urlFilter: regex), action: .init(type: .block))
                    )
                }
            }

            // 2b. Network rules
            // Each rule is compiled by itself, on all cores. Only putting the results together needs the order.
            let networkRules = list.networkRules.filter { !$0.isBadFilter }
            let outcomes = networkRules.concurrentMap(chunk: 256) { outcome(of: $0, badFilters: badFilters) }
            for (rule, outcome) in zip(networkRules, outcomes) {
                if let host = outcome.partlyAllowedHost { dns.partlyAllowed.insert(host) }
                let compiled: CompiledNetworkResult
                switch outcome.kind {
                case .cancelled:
                    badFilterCancellations += 1
                    skip(.cancelledByBadFilter)
                    continue
                case .hidingException:
                    continue
                case .excepted(let group):
                    buckets[rule.slot]?.appendExceptedBlock(group)
                    continue
                case .skipped(let reason):
                    skip(reason)
                    continue
                case .compiled(let result, let domain):
                    dns.add(rule, domain: domain)
                    compiled = result
                }
                if let reason = compiled.skipped { skip(reason) }
                for netRule in compiled.networkRules {
                    if rule.isException {
                        buckets[rule.slot]?.networkExceptions.append(netRule)
                        globalNetworkExceptions.append(netRule)
                    } else if rule.isImportant {
                        buckets[rule.slot]?.importantBlocks.append(netRule)
                    } else {
                        buckets[rule.slot]?.networkBlocks.append(netRule)
                    }
                }
                for exception in compiled.documentExceptionRules {
                    buckets[rule.slot]?.documentExceptions.append(exception)
                    globalDocumentExceptions.append(exception)
                }
            }

            // 2c. Declarative cosmetic rules (strictly validated + scoped + grouped for chunking)
            let cosmeticRules = list.cosmeticRules.filter { !$0.isException }
            let cosmeticOutcomes = cosmeticRules.concurrentMap(chunk: 256) { [cosmeticExceptions, specificHideHosts] cos -> CosmeticOutcome in
                if cos.widensWithoutEntities(expandsExcludedEntities: true) { return .skipped(.unsupportedDomainConstraint) }
                let exceptions = cosmeticExceptions[cos.selector] ?? .init()
                if exceptions.isEverywhere { return .hides([]) }
                guard CSSSelectorValidator.isValidWebKitSelector(cos.selector) else { return .skipped(.invalidSelector) }
                return .hides(cosmeticScopes(for: cos, exceptions: exceptions, specificHideHosts: specificHideHosts))
            }
            for (cos, outcome) in zip(cosmeticRules, cosmeticOutcomes) {
                switch outcome {
                case .skipped(let reason): skip(reason)
                case .hides(let scopes):
                    for scope in scopes { buckets[cos.slot]?.cosmeticGroups[scope, default: []].insert(cos.selector) }
                }
            }
        }

        // 3. Apply user per-site allowlist exceptions to EVERY slot using strict domain validation
        // so malformed allowlist entries (`**example.com`, `example.com:8080`) can never brick a slot.
        let allowlist = normalizeDomainsForWebKit(allowlistedDomains)
        let allowlistRules = allowlist.isEmpty ? [] : [SafariContentBlockerRule.exemptingPages(of: allowlist)]

        // 4. A full blocker hands its last blocks to those with room, so the limit is the five blockers
        // together. A block means the same in each of them: they all carry every list's exceptions.
        let genericHideRules = genericHideRules(for: hideExceptions.genericHosts)
        let groups = ContentBlockerSlot.allCases.map { ($0, buckets[$0]?.cosmeticGroups ?? [:]) }
        let cosmeticsBySlot = Dictionary(uniqueKeysWithValues: groups.concurrentMap { ($0.0, buildChunkedCosmeticRules(from: $0.1)) })
        let effectiveLimit = max(1, maxRulesPerSlot - allowlistRules.count)
        let mirroredCount = genericHideRules.count + globalNetworkExceptions.rules.count + globalDocumentExceptions.rules.count
        var room: [ContentBlockerSlot: Int] = [:]
        var homeless: [(origin: ContentBlockerSlot, block: SafariContentBlockerRule)] = []
        for slot in ContentBlockerSlot.allCases {
            guard let bucket = buckets[slot], let cosmetics = cosmeticsBySlot[slot] else { continue }
            let blocks = bucket.networkBlocks.rules
            let free = effectiveLimit - mirroredCount - bucket.importantBlocks.rules.count
                - cosmetics.generic.count - cosmetics.specific.count
                - bucket.exceptedCount - blocks.count
            if free < 0 {
                let moving = min(-free, blocks.count)
                homeless += blocks.suffix(moving).map { (slot, $0) }
                buckets[slot]?.networkBlocks.rules.removeLast(moving)
            }
            room[slot] = max(0, free)
        }
        for slot in ContentBlockerSlot.allCases {
            let moving = homeless.prefix(room[slot] ?? 0)
            for item in moving { buckets[slot]?.networkBlocks.append(item.block) }
            homeless.removeFirst(moving.count)
        }
        // What fits nowhere goes back to its own blocker, which drops and counts it below.
        for item in homeless { buckets[item.origin]?.networkBlocks.rules.append(item.block) }

        // 5. Serialize each slot deterministically & compute SHA-256. The slots do not depend on each other here.
        let finished = buckets
        let compiledSlots = ContentBlockerSlot.allCases.concurrentMap { [globalNetworkExceptions, globalDocumentExceptions] slot in
            let (rules, overflow) = orderedRules(
                of: finished[slot] ?? SlotBuckets(),
                cosmetics: cosmeticsBySlot[slot] ?? ([], []),
                genericHideRules: genericHideRules,
                globalNetworkExceptions: globalNetworkExceptions,
                globalDocumentExceptions: globalDocumentExceptions,
                limit: effectiveLimit
            )
            return CompiledSlotPayload(slot: slot, rules: rules + allowlistRules, overflowCount: overflow)
        }
        var payloads: [ContentBlockerSlot: CompiledSlotPayload] = [:]
        var summaries: [SlotCompilationSummary] = []
        for payload in compiledSlots {
            skip(.slotRuleLimitExceeded, count: payload.overflowCount)
            payloads[payload.slot] = payload
            summaries.append(
                SlotCompilationSummary(
                    slot: payload.slot,
                    ruleCount: payload.ruleCount,
                    overflowCount: payload.overflowCount,
                    sha256: payload.sha256,
                    byteCount: payload.jsonData.count
                )
            )
        }

        let dnsDomains = dns.resolved()
        return CompilationOutput(
            payloads: payloads,
            report: CompilationReport(
                compiledAt: now,
                slots: summaries,
                totalNativeRules: summaries.reduce(0) { $0 + $1.ruleCount },
                scriptletRulesCaptured: parsedLists.reduce(0) { $0 + $1.scriptletRules.count },
                proceduralCosmeticRulesCaptured: parsedLists.reduce(0) { $0 + $1.proceduralRules.count },
                dnsDomainsExtracted: dnsDomains.blocked.count,
                badFilterCancellations: badFilterCancellations,
                skippedRuleCounts: skipCounts
            ),
            dnsDomains: dnsDomains.blocked,
            dnsAllowedDomains: dnsDomains.allowed
        )
    }

    /// One slot's rules in the order WebKit needs, without the user's allowlist, and how many did not fit.
    ///
    ///   1. Generic `css-display-none` rules, then the `$generichide` sites that turn them off
    ///      (before any block, so they lift none)
    ///   2. Network blocks
    ///   3. Standard network `@@` exceptions (overrides #2, does NOT wipe #5 cosmetics!)
    ///   4. `$important` blocks (overrides #3 standard network exceptions)
    ///   5. Site-specific `css-display-none` rules
    ///   6. `$document` page-wide exceptions (overrides #1–#5, both network & cosmetic)
    ///   7. User per-site allowlist (always last, always wins), which the caller adds
    ///
    /// Blocks with exceptions of their own (`$denyallow`) come before the other blocks, and the ones for pages
    /// and frames before #1, so that those exceptions lift nothing else.
    private func orderedRules(
        of bucket: SlotBuckets,
        cosmetics: CosmeticRules,
        genericHideRules: [SafariContentBlockerRule],
        globalNetworkExceptions: UniqueRules,
        globalDocumentExceptions: UniqueRules,
        limit: Int
    ) -> (rules: [SafariContentBlockerRule], overflow: Int) {
        // Cross-slot exceptions are mirrored only into slots with rules they can lift. A slot always keeps
        // its own, even if it has no blocks (e.g. standalone unbreak list).
        let hasBlocks = !bucket.networkBlocks.rules.isEmpty || bucket.exceptedCount > 0 || !bucket.importantBlocks.rules.isEmpty
        let hasContent = hasBlocks || !cosmetics.generic.isEmpty || !cosmetics.specific.isEmpty

        // When a slot is full, rules are dropped from the end of the order they are taken in below.
        var remaining = limit
        var overflow = 0
        func take(_ rules: [SafariContentBlockerRule]) -> ArraySlice<SafariContentBlockerRule> {
            let kept = rules.prefix(remaining)
            remaining -= kept.count
            overflow += rules.count - kept.count
            return kept
        }
        let documentExceptions = take(
            hasContent ? bucket.documentExceptions.merged(with: globalDocumentExceptions) : bucket.documentExceptions.rules
        )
        let important = take(bucket.importantBlocks.rules)
        let networkExceptions = take(
            hasBlocks ? bucket.networkExceptions.merged(with: globalNetworkExceptions) : bucket.networkExceptions.rules
        )
        let generic = take(cosmetics.generic.isEmpty ? [] : cosmetics.generic + genericHideRules)
        let specific = take(cosmetics.specific)
        // A block must never lose its exceptions, so these are taken all or not at all.
        let fits = bucket.exceptedCount <= remaining
        if !fits { overflow += bucket.exceptedCount }
        let exceptedPages = take(fits ? bucket.exceptedPageBlocks : [])
        let excepted = take(fits ? bucket.exceptedBlocks : [])
        let blocks = take(bucket.networkBlocks.rules)
        let ordered = [exceptedPages, generic, excepted, blocks, networkExceptions, important, specific, documentExceptions]
        return (Array(ordered.joined()), overflow)
    }

    // MARK: - Network Rule Compilation

    private struct CompiledNetworkResult {
        var networkRules: [SafariContentBlockerRule] = []
        var documentExceptionRules: [SafariContentBlockerRule] = []
        var skipped: SkipReason?
    }

    /// What becomes of one network rule.
    private struct NetworkOutcome {
        enum Kind {
            case cancelled
            /// `$generichide` / `$specifichide` / `$elemhide`, which are compiled before all others.
            case hidingException
            case excepted([SafariContentBlockerRule])
            case skipped(SkipReason)
            case compiled(CompiledNetworkResult, unconditionalDomain: String?)
        }

        let kind: Kind
        var partlyAllowedHost: String?
    }

    private enum CosmeticOutcome {
        case skipped(SkipReason)
        case hides([CosmeticScopeKey])
    }

    private func outcome(of rule: NetworkRule, badFilters: BadFilters) -> NetworkOutcome {
        if badFilters.cancels(rule) { return NetworkOutcome(kind: .cancelled) }

        let isPartlyAllowing = rule.isException && !rule.isDocumentRule && rule.advancedModifiers.isEmpty
        let host = isPartlyAllowing ? WebKitRegexTranslator.anchoredHost(of: rule.pattern) : nil
        func outcome(_ kind: NetworkOutcome.Kind) -> NetworkOutcome { NetworkOutcome(kind: kind, partlyAllowedHost: host) }

        if rule.cosmeticFilteringException != nil { return outcome(.hidingException) }

        // `$to=` and `$denyallow=`, and blocks for a site without some of its subdomains
        if let group = exceptedBlock(for: rule) { return outcome(.excepted(group)) }

        // Deny-by-default Layer 1 modifier policy: reject any rule carrying unhandled/advanced modifiers
        // or contradictory 1p+3p constraints rather than degrading to an unconditional block.
        if !rule.advancedModifiers.isEmpty || rule.hasConflictingLoadType { return outcome(.skipped(.unsupportedModifier)) }

        // Never widen scope when a regex/malformed domain constraint was dropped. Entity domains
        // (`google.*`) are expanded to common suffixes; for a block, an excluded entity is not,
        // since a suffix missing from the expansion would be blocked.
        if rule.widensWithoutEntities(expandsExcludedEntities: rule.isException) { return outcome(.skipped(.unsupportedDomainConstraint)) }

        return outcome(.compiled(compileNetworkRule(rule), unconditionalDomain: rule.unconditionalDomain))
    }

    private func compileNetworkRule(_ rule: NetworkRule) -> CompiledNetworkResult {
        var output = CompiledNetworkResult()

        // WebKit forbids both `if-domain` and `unless-domain` on the same trigger. Entity domains
        // (`google.*`) become the entity under common suffixes; the caller has already skipped a block
        // that excludes one.
        let ifDomains = normalizeDomainsForWebKit(rule.expandedIncludeDomains)
        let unlessDomains = normalizeDomainsForWebKit(rule.excludeDomains + rule.entities.exclude.flatMap(\.expandedDomains))
        if !ifDomains.isEmpty && !unlessDomains.isEmpty {
            output.skipped = .mixedDomainConstraints
            return output
        }

        var pageHost: String?
        if rule.isPageException, !rule.isRegex, rule.loadType == nil, ifDomains.isEmpty, unlessDomains.isEmpty {
            pageHost = WebKitRegexTranslator.extractPureDomain(from: rule.pattern)
                .flatMap(DomainNormalizer.normalizeWebKitDomain)
        }
        if let pageHost {
            // `@@||example.com^$document`: everything on pages of this site.
            output.documentExceptionRules.append(.exemptingPages(of: [pageHost]))
            if !rule.isSubdocumentRule && rule.resourceTypes.isEmpty { return output }
        }

        switch WebKitRegexTranslator.translate(pattern: rule.pattern, isRegex: rule.isRegex) {
        case .regexes(let urlFilters):
            for urlFilter in urlFilters {
                let part = compile(rule, urlFilter: urlFilter, pageHost: pageHost, ifDomains: ifDomains, unlessDomains: unlessDomains)
                output.networkRules += part.networkRules
                output.documentExceptionRules += part.documentExceptionRules
            }
        case .unsupported(let reason):
            if pageHost == nil { output.skipped = reason }
        }
        return output
    }

    /// A block and the `ignore-previous-rules` rules for what it leaves out: the hosts of `$denyallow=` and
    /// `$to=~host`, or the subdomains in `$domain=a.com|~b.a.com`. `nil` for a rule without any of these, or one
    /// that WebKit cannot express.
    private func exceptedBlock(for rule: NetworkRule) -> [SafariContentBlockerRule]? {
        // An exception cannot have exceptions: a rule behind it could not bring back only what it lifted.
        guard !rule.isException, !rule.advancedModifiers.isEmpty || !rule.excludeDomains.isEmpty,
              !rule.hasConflictingLoadType, !rule.widensWithoutEntities(expandsExcludedEntities: false)
        else { return nil }
        let sites = normalizeDomainsForWebKit(rule.expandedIncludeDomains)
        let otherSites = normalizeDomainsForWebKit(rule.excludeDomains)
        let hosts = RequestHosts(modifiers: rule.advancedModifiers)
        guard hosts != nil || (rule.advancedModifiers.isEmpty && !sites.isEmpty && !otherSites.isEmpty) else { return nil }

        let urlFilters: [String]
        if let hosts {
            guard let filters = hosts.urlFilters(pattern: rule.pattern, isRegex: rule.isRegex) else { return nil }
            urlFilters = filters
        } else {
            guard case .regexes(let filters) = WebKitRegexTranslator.translate(pattern: rule.pattern, isRegex: rule.isRegex) else { return nil }
            urlFilters = filters
        }
        let unlessSites = sites.isEmpty ? otherSites : []
        func compiled(_ filters: [String], on sites: [String], lifts: Bool) -> [SafariContentBlockerRule] {
            filters.flatMap {
                compile(rule, urlFilter: $0, pageHost: nil, ifDomains: sites, unlessDomains: unlessSites, lifts: lifts).networkRules
            }
        }
        var group = compiled(urlFilters, on: sites, lifts: false)
        guard !group.isEmpty else { return nil }
        if let hosts {
            group += compiled(hosts.exclude.map(WebKitRegexTranslator.regexForHostOrSuffix), on: sites, lifts: true)
        }
        if !sites.isEmpty && !otherSites.isEmpty {
            group += compiled(urlFilters, on: otherSites, lifts: true)
        }
        return group
    }

    /// The native rules for the addresses that match `urlFilter`; `lifts` gives a block's own exceptions.
    private func compile(
        _ rule: NetworkRule,
        urlFilter: String,
        pageHost: String?,
        ifDomains: [String],
        unlessDomains: [String],
        lifts: Bool = false
    ) -> CompiledNetworkResult {
        var output = CompiledNetworkResult()

        /// The rule for these resource types (all if nil), in this frame context.
        func native(_ types: Set<ResourceType>?, _ context: LoadContext? = nil) -> SafariContentBlockerRule {
            SafariContentBlockerRule(
                trigger: .init(
                    urlFilter: urlFilter,
                    urlFilterIsCaseSensitive: rule.matchCase ? true : nil,
                    ifDomain: ifDomains.isEmpty ? nil : ifDomains,
                    unlessDomain: unlessDomains.isEmpty ? nil : unlessDomains,
                    resourceType: types.map { $0.map(\.rawValue).sorted() },
                    loadType: rule.loadType.map { [$0.rawValue] },
                    loadContext: context.map { [$0.rawValue] }
                ),
                action: .init(type: rule.isException || lifts ? .ignorePreviousRules : .block)
            )
        }
        /// Top pages and frames are one resource type in WebKit, told apart by the load context.
        func pages(top: Bool, frames: Bool) -> [SafariContentBlockerRule] {
            (frames ? [native([.document], .childFrame)] : []) + (top ? [native([.document], .topFrame)] : [])
        }
        func others(_ types: Set<ResourceType>) -> [SafariContentBlockerRule] {
            types.isEmpty ? [] : [native(types)]
        }

        let named = rule.resourceTypes.subtracting(rule.excludedResourceTypes)
        var allowed = Set(ResourceType.allCases).subtracting(rule.excludedResourceTypes)
        // WebKit's `raw` takes in these four, so it would bring back the one the rule excludes.
        if !rule.excludedResourceTypes.isDisjoint(with: [.fetch, .websocket, .ping, .other]) { allowed.remove(.raw) }
        let top = rule.isDocumentRule && !rule.isExcludedDocumentRule
        let frames = rule.isSubdocumentRule && !rule.isExcludedSubdocumentRule

        if rule.isPageException {
            if pageHost != nil {
                output.networkRules = pages(top: false, frames: frames)
            } else {
                output.documentExceptionRules = [native([.document], rule.isSubdocumentRule ? nil : .topFrame)]
            }
            output.networkRules += others(named)
        } else if rule.isDocumentRule || rule.isSubdocumentRule {
            output.networkRules = top && frames
                ? [native(named.union([.document]))]
                : pages(top: top, frames: frames) + others(named.subtracting([.document]))
        } else if rule.isExcludedDocumentRule || rule.isExcludedSubdocumentRule {
            output.networkRules = rule.resourceTypes.isEmpty
                ? others(allowed.subtracting([.document])) + pages(
                    top: !rule.isExcludedDocumentRule, frames: !rule.isExcludedSubdocumentRule
                )
                : others(named.subtracting([.document]))
        } else if !rule.resourceTypes.isEmpty {
            output.networkRules = others(named)
        } else if rule.isException || rule.matchesAllTypes || Self.isWholeHostPattern(rule.pattern) {
            output.networkRules = rule.excludedResourceTypes.isEmpty ? [native(nil)] : others(allowed)
        } else {
            // uBlock Origin blocks a whole page or popup only with a rule for its host (`||ads.example^`,
            // `||1.2.3.4^`, `||name.*^`) or an explicit `$document` / `$popup` / `$all`. In WebKit any other
            // block (`/ad-manager/*`, `$~image`) would also stop a page whose own address contains the pattern.
            output.networkRules = others(allowed.subtracting([.document, .popup]))
                + pages(top: false, frames: allowed.contains(.document))
        }
        return output
    }

    // MARK: - Cosmetic Scoping & Selector Chunking

    /// Where a hiding rule applies, as chunking keys. A rule for named sites gets one key per site:
    /// WebKit's `if-domain` looks at the top page, while uBlock Origin applies a site's rules in the
    /// frames that show that site, which a `url-filter` on the frame's own address does. Exceptions
    /// that WebKit can express go into `unless-domain`, which looks at the top page.
    private func cosmeticScopes(
        for cos: CosmeticRule,
        exceptions: CosmeticExceptions,
        specificHideHosts: Set<String>
    ) -> [CosmeticScopeKey] {
        var hosts = cos.includeDomains
        var entities = cos.entities.include
        let excludedHosts = Set(cos.excludeDomains).union(exceptions.hosts)
        let excludedEntities = Set(cos.entities.exclude).union(exceptions.entities)

        let keepOnly = exceptions.onlyKeptOn
        if !keepOnly.isEmpty {
            if hosts.isEmpty && entities.isEmpty {
                hosts = keepOnly.sorted()
            } else {
                hosts = hosts.filter { host in keepOnly.contains { DomainNormalizer.domain(host, matchesScope: $0) } }
                entities = []
                if hosts.isEmpty { return [] }
            }
        }

        if hosts.isEmpty && entities.isEmpty {
            let unless = excludedHosts.union(excludedEntities.flatMap(\.expandedDomains))
            return [scope(frame: nil, unless: unless)]
        }

        var scopes: [CosmeticScopeKey] = []
        for host in Set(hosts).sorted() {
            if excludedHosts.contains(where: { DomainNormalizer.domain(host, matchesScope: $0) })
                || excludedEntities.contains(where: { $0.matches(host: host) })
                || specificHideHosts.contains(where: { DomainNormalizer.domain(host, matchesScope: $0) })
            {
                continue
            }
            let isBelow: (String) -> Bool = { $0 != host && DomainNormalizer.domain($0, matchesScope: host) }
            let unless = excludedHosts.filter(isBelow)
                .union(specificHideHosts.filter(isBelow))
                .union(excludedEntities.flatMap(\.expandedDomains).filter(isBelow))
            scopes.append(scope(frame: .host(host), unless: unless))
        }
        for entity in Set(entities).sorted() {
            if excludedEntities.contains(where: { entity.isCovered(by: $0) })
                || (!specificHideHosts.isEmpty && entity.expandedDomains.allSatisfy { host in
                    specificHideHosts.contains { DomainNormalizer.domain(host, matchesScope: $0) }
                })
            {
                continue
            }
            let unless = excludedHosts.filter { entity.matches(host: $0) }
                .union(specificHideHosts.filter { entity.matches(host: $0) })
                .union(excludedEntities.filter { $0.isCovered(by: entity) }.flatMap(\.expandedDomains))
            scopes.append(scope(frame: .entity(entity), unless: unless))
        }
        return scopes
    }

    private func scope(frame: CosmeticFrame?, unless: Set<String>) -> CosmeticScopeKey {
        let wkUnless = normalizeDomainsForWebKit(unless)
        return CosmeticScopeKey(frame: frame, unlessDomain: wkUnless.isEmpty ? nil : wkUnless)
    }

    /// Groups validated `css-display-none` selectors sharing a scope into deterministic chunks (up to
    /// `maxCosmeticSelectorsPerChunk` selectors / `maxCosmeticChunkBytes` bytes), freeing ~30–40k rules per
    /// major list without changing page rendering semantics.
    ///
    /// WebKit drops a whole `css-display-none` rule when one selector in it fails to parse, so a selector
    /// outside `CSSSelectorValidator.isChunkSafe` gets a rule of its own: if a WebKit release rejects it,
    /// only that selector is lost.
    private func buildChunkedCosmeticRules(
        from groups: [CosmeticScopeKey: Set<String>]
    ) -> CosmeticRules {
        var output: CosmeticRules = ([], [])
        for (scope, selectors) in groups.sorted(by: { $0.key < $1.key }) {
            let urlFilter: String
            if let frame = scope.frame {
                guard let frameFilter = frame.urlFilter else { continue }
                urlFilter = frameFilter
            } else {
                urlFilter = ".*"
            }
            var result: [SafariContentBlockerRule] = []
            // A site's hides match only the frame's own document load: WebKit adds a hiding rule's selectors
            // for every load it matches, so a widget's image on another site would otherwise bring the
            // widget's hides there. Generic hides keep no type: only a rule with no condition at all also
            // applies to frames a script writes (`about:blank`), which have no load of their own.
            let resourceType = scope.frame == nil ? nil : [ResourceType.document.rawValue]
            func emit(_ selectors: [String]) {
                result.append(
                    SafariContentBlockerRule(
                        trigger: .init(
                            urlFilter: urlFilter,
                            unlessDomain: scope.unlessDomain,
                            resourceType: resourceType
                        ),
                        action: .init(type: .cssDisplayNone, selector: selectors.joined(separator: ", "))
                    )
                )
            }

            var currentChunk: [String] = []
            var currentBytes = 0
            for selector in selectors.sorted() {
                guard CSSSelectorValidator.isChunkSafe(selector) else {
                    emit([selector])
                    continue
                }
                let selBytes = selector.utf8.count
                if !currentChunk.isEmpty
                    && (currentChunk.count >= maxCosmeticSelectorsPerChunk
                        || currentBytes + selBytes > maxCosmeticChunkBytes)
                {
                    emit(currentChunk)
                    currentChunk.removeAll(keepingCapacity: true)
                    currentBytes = 0
                }
                currentBytes += selBytes + 2 // ", "
                currentChunk.append(selector)
            }
            if !currentChunk.isEmpty { emit(currentChunk) }

            if scope.frame == nil {
                output.generic += result
            } else {
                output.specific += result
            }
        }
        return output
    }

    /// `ignore-previous-rules` for every load on the `$generichide` sites, in rules of up to 500 domains.
    private func genericHideRules(for hosts: Set<String>) -> [SafariContentBlockerRule] {
        let domains = normalizeDomainsForWebKit(hosts)
        return stride(from: 0, to: domains.count, by: 500).map { start in
            .exemptingPages(of: Array(domains[start...].prefix(500)))
        }
    }

    /// `||host^`, `||1.2.3.4^` or `||name.*^`: uBlock Origin blocks whole pages only with such a rule.
    static func isWholeHostPattern(_ pattern: String) -> Bool {
        guard pattern.hasPrefix("||") else { return false }
        var body = pattern.dropFirst(2)
        if body.hasSuffix("|") { body = body.dropLast() }
        if body.hasSuffix("^") { body = body.dropLast() }
        let isEntity = body.hasSuffix(".*")
        if isEntity { body = body.dropLast(2) }
        let labels = body.utf8.split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false)
        // A host has at least two labels (`ad-` or `localhost` are patterns, not hosts); an entity one or more.
        guard labels.count >= (isEntity ? 1 : 2) else { return false }
        return labels.allSatisfy { label in
            !label.isEmpty && label.first != UInt8(ascii: "-") && label.last != UInt8(ascii: "-")
                && label.allSatisfy { byte in
                    switch byte {
                    case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                         UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"): true
                    default: false
                    }
                }
        }
    }

    private func normalizeDomainsForWebKit(_ domains: some Collection<String>) -> [String] {
        Set(domains.compactMap(DomainNormalizer.normalizeWebKitDomain)).sorted()
    }
}
