// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

public import AspisRuleSlots
import Foundation

/// Turns filter lists, the person's own rules and the paused websites into the rules of Safari's five content blockers.
public struct SafariRuleCompiler: Sendable {
    public let maxRulesPerSlot: Int
    public let maxBytesPerSlot: Int
    public let maxCosmeticSelectorsPerChunk: Int
    public let maxCosmeticChunkBytes: Int

    public init(
        maxRulesPerSlot: Int = ContentBlockerSlot.maxRulesPerSlot,
        maxBytesPerSlot: Int = ContentBlockerSlot.maxBytesPerSlot,
        maxCosmeticSelectorsPerChunk: Int = 250,
        maxCosmeticChunkBytes: Int = 16_384
    ) {
        self.maxRulesPerSlot = maxRulesPerSlot
        self.maxBytesPerSlot = maxBytesPerSlot
        self.maxCosmeticSelectorsPerChunk = max(1, maxCosmeticSelectorsPerChunk)
        self.maxCosmeticChunkBytes = max(256, maxCosmeticChunkBytes)
    }

    /// The frames a site-specific hiding rule is for.
    private enum CosmeticFrame: Hashable {
        case host(String)
        case entity(EntityDomain)
        /// One of the expressions of a `DomainPattern`
        case pattern(urlFilter: String)

        var sortKey: String {
            switch self {
            case .host(let host): return host
            case .entity(let entity): return "\(entity.name).*"
            case .pattern(let urlFilter): return urlFilter
            }
        }

        var urlFilter: String {
            switch self {
            case .host(let host): return WebKitRegexTranslator.regexForDomain(host)
            case .entity(let entity): return entity.urlFilter
            case .pattern(let urlFilter): return urlFilter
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

    /// How much a blocker can still take.
    private struct Room {
        var rules: Int
        var bytes: Int

        /// False if the rule does not fit, and then nothing changes.
        mutating func take(_ rule: SafariContentBlockerRule) -> Bool {
            let size = rule.byteCount
            guard rules > 0, bytes >= size else { return false }
            rules -= 1
            bytes -= size
            return true
        }

        /// What has its place already.
        mutating func reserve(_ others: [SafariContentBlockerRule]) {
            rules -= others.count
            bytes -= others.reduce(0) { $0 + $1.byteCount }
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
        /// Blocks of full blockers, and after those of each one the rule that lifts them where that blocker does nothing.
        var movedBlocks: [SafariContentBlockerRule] = []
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

    /// The names for the DNS Shield, gathered while the rules are compiled.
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

    /// - Parameter paused: The websites each blocker does nothing on.
    public func compile(
        parsedLists: [ParsedFilterList],
        paused: [ContentBlockerSlot: [String]] = [:],
        now: Date = .now
    ) -> CompilationOutput {
        var skipCounts: [SkipReason: Int] = [:]
        func skip(_ reason: SkipReason, count: Int = 1) {
            if count > 0 { skipCounts[reason, default: 0] += count }
        }
        var badFilterCancellations = 0
        var dns = DNSDomains()
        var buckets = Dictionary(uniqueKeysWithValues: ContentBlockerSlot.allCases.map { ($0, SlotBuckets()) })

        // An exception in one blocker does not lift the blocks of another, so every blocker gets all of them.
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
        // The blockers also work while Aspis: Extra is off in Safari, and then the hide would leave an empty page nobody can get past.
        for rule in parsedLists.lazy.flatMap(\.scriptletRules) where rule.name == "trusted-click-element" && !rule.isException {
            specificHideHosts.formUnion(rule.expandedIncludeDomains.filter { $0.hasPrefix("consent.") })
        }

        let (cosmeticExceptions, unsupportedExceptions) = cosmeticExceptions(in: parsedLists)
        skip(.unsupportedDomainConstraint, count: unsupportedExceptions)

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
                buckets[host.slot]?.networkBlocks.append(
                    SafariContentBlockerRule(trigger: .init(urlFilter: WebKitRegexTranslator.regexForDomain(normalized)), action: .init(type: .block))
                )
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
            let cosmeticOutcomes = cosmeticRules.concurrentMap(chunk: 256) { [specificHideHosts] cos -> CosmeticOutcome in
                if cos.widensInSafari { return .skipped(.unsupportedDomainConstraint) }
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

        // 3. The websites each blocker does nothing on
        let pauses = Dictionary(uniqueKeysWithValues: ContentBlockerSlot.allCases.map { slot in
            (slot, [SafariContentBlockerRule.pausing(on: paused[slot] ?? [])].compactMap(\.self))
        })

        // 4. The order of the rules decides, so what every blocker has is counted before the rest is spread
        let genericHideRules = genericHideRules(for: hideExceptions.genericHosts)
        let groups = ContentBlockerSlot.allCases.map { ($0, buckets[$0]?.cosmeticGroups ?? [:]) }
        let cosmeticsBySlot = Dictionary(uniqueKeysWithValues: groups.concurrentMap { ($0.0, buildChunkedCosmeticRules(from: $0.1)) })
        let limit = Room(
            rules: max(1, maxRulesPerSlot - (pauses.values.map(\.count).max() ?? 0)),
            bytes: maxBytesPerSlot - "[]".utf8.count - (pauses.values.map { $0.reduce(0) { $0 + $1.byteCount } }.max() ?? 0)
        )
        var ownLimit = limit
        // Always the same for the paused websites, or pausing one would move other blocks, and Safari would load more blockers again.
        let pauseBytes = maxBytesPerSlot - limit.bytes
        ownLimit.bytes = min(maxBytesPerSlot - maxBytesPerSlot / 50, limit.bytes - pauseBytes)
        ownLimit.reserve(genericHideRules + globalNetworkExceptions.rules + globalDocumentExceptions.rules)
        spreadBlocks(in: &buckets, cosmetics: cosmeticsBySlot, limit: ownLimit, paused: paused)

        // 5. Serialize each slot deterministically & compute SHA-256. The slots do not depend on each other here.
        let finished = buckets
        let compiledSlots = ContentBlockerSlot.allCases.concurrentMap { [globalNetworkExceptions, globalDocumentExceptions] slot in
            let (rules, overflow) = orderedRules(
                of: finished[slot] ?? SlotBuckets(),
                cosmetics: cosmeticsBySlot[slot] ?? ([], []),
                genericHideRules: genericHideRules,
                globalNetworkExceptions: globalNetworkExceptions,
                globalDocumentExceptions: globalDocumentExceptions,
                limit: limit
            )
            return CompiledSlotPayload(slot: slot, rules: rules + (pauses[slot] ?? []), overflowCount: overflow)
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

    /// The `#@#` rules of all lists by selector, and how many of them name websites in a way Safari cannot.
    private func cosmeticExceptions(in lists: [ParsedFilterList]) -> (exceptions: [String: CosmeticExceptions], unsupported: Int) {
        var exceptions: [String: CosmeticExceptions] = [:]
        var unsupported = 0
        for cos in lists.lazy.flatMap(\.cosmeticRules) where cos.isException {
            let isOnlyForPatterns = !cos.domains.patterns.isEmpty && cos.includeDomains.isEmpty && cos.entities.include.isEmpty
            if cos.widensInSafari || !cos.entities.exclude.isEmpty || isOnlyForPatterns {
                unsupported += 1
            } else if !cos.includeDomains.isEmpty || !cos.entities.include.isEmpty {
                exceptions[cos.selector, default: .init()].hosts.formUnion(cos.includeDomains)
                exceptions[cos.selector, default: .init()].entities.formUnion(cos.entities.include)
            } else if cos.excludeDomains.isEmpty {
                exceptions[cos.selector, default: .init()].isEverywhere = true
            } else {
                exceptions[cos.selector, default: .init()].onlyKeptOn.formUnion(cos.excludeDomains)
            }
        }
        return (exceptions, unsupported)
    }

    /// A full blocker hands its last blocks to those with room, so the limit is the five blockers together. A block means the same in
    /// each of them, because they all carry every list's exceptions.
    /// - Parameter limit: How much a blocker can have besides what all of them carry.
    private func spreadBlocks(
        in buckets: inout [ContentBlockerSlot: SlotBuckets], cosmetics: [ContentBlockerSlot: CosmeticRules], limit: Room, paused: [ContentBlockerSlot: [String]]
    ) {
        var room: [ContentBlockerSlot: Room] = [:]
        var homeless: [(origin: ContentBlockerSlot, blocks: ArraySlice<SafariContentBlockerRule>)] = []
        for slot in ContentBlockerSlot.allCases {
            guard let bucket = buckets[slot], let hides = cosmetics[slot] else { continue }
            var free = limit
            for rules in [bucket.importantBlocks.rules, hides.generic, hides.specific, bucket.exceptedPageBlocks, bucket.exceptedBlocks] { free.reserve(rules) }
            let blocks = bucket.networkBlocks.rules
            let staying = blocks.prefix { free.take($0) }.count
            if staying < blocks.count {
                homeless.append((slot, blocks[staying...]))
                buckets[slot]?.networkBlocks.rules.removeLast(blocks.count - staying)
            }
            room[slot] = free
        }
        for index in homeless.indices {
            let origin = homeless[index].origin
            let pause = SafariContentBlockerRule.pausingMovedBlocks(of: origin, on: paused[origin] ?? [])
            let emptyPause = SafariContentBlockerRule.pausingMovedBlocks(of: origin, on: [])
            // First the blockers with few hides for every page, because the pause lifts those too. The one with the person's own rules comes
            // later: Safari has to load all of it again for each part they hide.
            for slot in [ContentBlockerSlot.privacy, .security, .custom, .annoyances, .ads] where slot != origin && !homeless[index].blocks.isEmpty {
                guard var free = room[slot], free.take(emptyPause) else { continue }
                let moving = homeless[index].blocks.prefix { free.take($0) }
                guard !moving.isEmpty else { continue }
                buckets[slot]?.movedBlocks += moving + [pause]
                homeless[index].blocks.removeFirst(moving.count)
                room[slot] = free
            }
            // What fits nowhere goes back to its own blocker, which drops and counts it below.
            buckets[origin]?.networkBlocks.rules += homeless[index].blocks
        }
    }

    /// One slot's rules in the order WebKit needs, without the user's allowlist, and how many did not fit.
    ///
    ///   1. Generic `css-display-none` rules, then the `$generichide` sites that turn them off
    ///      (before any block, so they lift none)
    ///   2. Network blocks, first those of full blockers
    ///   3. Standard network `@@` exceptions (overrides #2, but not the hides in #5)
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
        limit: Room
    ) -> (rules: [SafariContentBlockerRule], overflow: Int) {
        // Cross-slot exceptions are mirrored only into slots with rules they can lift. A slot always keeps
        // its own, even if it has no blocks (e.g. standalone unbreak list).
        let hasBlocks = !bucket.networkBlocks.rules.isEmpty || !bucket.movedBlocks.isEmpty || bucket.exceptedCount > 0 || !bucket.importantBlocks.rules.isEmpty
        let hasContent = hasBlocks || !cosmetics.generic.isEmpty || !cosmetics.specific.isEmpty

        // When a slot is full, rules are dropped from the end of the order they are taken in below.
        var remaining = limit
        var overflow = 0
        func take(_ rules: [SafariContentBlockerRule]) -> ArraySlice<SafariContentBlockerRule> {
            let kept = rules.prefix { remaining.take($0) }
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
        var afterwards = remaining
        afterwards.reserve(bucket.exceptedPageBlocks + bucket.exceptedBlocks)
        let fits = afterwards.rules >= 0 && afterwards.bytes >= 0
        if !fits { overflow += bucket.exceptedCount }
        let exceptedPages = take(fits ? bucket.exceptedPageBlocks : [])
        let excepted = take(fits ? bucket.exceptedBlocks : [])
        let moved = take(bucket.movedBlocks)
        let blocks = take(bucket.networkBlocks.rules)
        let ordered = [exceptedPages, generic, moved, excepted, blocks, networkExceptions, important, specific, documentExceptions]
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
        if !rule.advancedModifiers.isEmpty, let block = RedirectRule.frameBlock(for: rule) { return self.outcome(of: block, badFilters: badFilters) }

        let isPartlyAllowing = rule.isException && !rule.isDocumentRule && rule.advancedModifiers.isEmpty
        let host = isPartlyAllowing ? WebKitRegexTranslator.anchoredHost(of: rule.pattern) : nil
        func outcome(_ kind: NetworkOutcome.Kind) -> NetworkOutcome { NetworkOutcome(kind: kind, partlyAllowedHost: host) }

        if rule.cosmeticFilteringException != nil { return outcome(.hidingException) }

        // `$to=` and `$denyallow=`, and blocks for a site without some of its subdomains
        if let group = exceptedBlock(for: rule) { return outcome(.excepted(group)) }

        // Without a modifier that Aspis does not know, a rule would block more than its author meant, so it is left out.
        if !rule.advancedModifiers.isEmpty || rule.hasConflictingLoadType { return outcome(.skipped(.unsupportedModifier)) }

        // Never widen scope when a malformed domain constraint was dropped.
        if rule.widensInSafari { return outcome(.skipped(.unsupportedDomainConstraint)) }

        return outcome(.compiled(compileNetworkRule(rule), unconditionalDomain: rule.unconditionalDomain))
    }

    /// The pages a rule is about. WebKit takes only one of these conditions in each trigger.
    private struct PageCondition {
        var ifDomain: [String] = []
        var unlessDomain: [String] = []
        var ifTopURL: [String] = []
        var unlessTopURL: [String] = []

        var isEmpty: Bool { ifDomain.isEmpty && unlessDomain.isEmpty && ifTopURL.isEmpty && unlessTopURL.isEmpty }
    }

    /// The conditions for the rule's domain list, each for rules of its own, or why WebKit cannot express them. Included entities
    /// (`google.*`) become the entity under common suffixes. Excluded ones are written as an expression, since a block would hold
    /// under every suffix that such a list forgets.
    private func pageConditions(for rule: NetworkRule) -> Result<[PageCondition], PageConditionError> {
        let sites = SafariContentBlockerRule.domains(rule.expandedIncludeDomains)
        let patterns = Set(rule.domains.patterns.flatMap(\.urlFilters)).sorted()
        let otherSites = SafariContentBlockerRule.domains(rule.excludeDomains)
        let hasExclusions = !otherSites.isEmpty || !rule.entities.exclude.isEmpty
        if !sites.isEmpty || !rule.domains.patterns.isEmpty {
            if hasExclusions { return .failure(.init(reason: .mixedDomainConstraints)) }
            let conditions = (sites.isEmpty ? [] : [PageCondition(ifDomain: sites)]) + (patterns.isEmpty ? [] : [PageCondition(ifTopURL: patterns)])
            return conditions.isEmpty ? .failure(.init(reason: .unsupportedDomainConstraint)) : .success(conditions)
        }
        guard !rule.entities.exclude.isEmpty else { return .success([PageCondition(unlessDomain: otherSites)]) }
        let names = Set(rule.excludeDomains.compactMap(DomainNormalizer.ruleScope)).map(WebKitRegexTranslator.regexForDomain)
        return .success([PageCondition(unlessTopURL: (rule.entities.exclude.map(\.urlFilter) + names).sorted())])
    }

    private struct PageConditionError: Error { let reason: SkipReason }

    private func compileNetworkRule(_ rule: NetworkRule) -> CompiledNetworkResult {
        var output = CompiledNetworkResult()
        let conditions: [PageCondition]
        switch pageConditions(for: rule) {
        case .success(let found): conditions = found
        case .failure(let error):
            output.skipped = error.reason
            return output
        }

        var pageHost: String?
        if rule.isPageException, !rule.isRegex, rule.loadType == nil, conditions.allSatisfy(\.isEmpty) {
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
            for condition in conditions {
                for urlFilter in urlFilters {
                    let part = compile(rule, urlFilter: urlFilter, pageHost: pageHost, on: condition)
                    output.networkRules += part.networkRules
                    output.documentExceptionRules += part.documentExceptionRules
                }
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
              !rule.hasConflictingLoadType, !rule.widensInSafari, rule.entities.exclude.isEmpty, rule.domains.patterns.isEmpty
        else { return nil }
        let sites = SafariContentBlockerRule.domains(rule.expandedIncludeDomains)
        let otherSites = SafariContentBlockerRule.domains(rule.excludeDomains)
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
                compile(rule, urlFilter: $0, pageHost: nil, on: .init(ifDomain: sites, unlessDomain: unlessSites), lifts: lifts).networkRules
            }
        }
        var group = compiled(urlFilters, on: sites, lifts: false)
        guard !group.isEmpty else { return nil }
        if let hosts {
            group += compiled(hosts.exclude.map(WebKitRegexTranslator.regexForDomain), on: sites, lifts: true)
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
        on condition: PageCondition,
        lifts: Bool = false
    ) -> CompiledNetworkResult {
        var output = CompiledNetworkResult()

        func orNil(_ list: [String]) -> [String]? { list.isEmpty ? nil : list }
        /// The rule for these resource types (all if nil), in this frame context.
        func native(_ types: Set<ResourceType>?, _ context: LoadContext? = nil) -> SafariContentBlockerRule {
            SafariContentBlockerRule(
                trigger: .init(
                    urlFilter: urlFilter,
                    urlFilterIsCaseSensitive: rule.matchCase ? true : nil,
                    ifDomain: orNil(condition.ifDomain),
                    unlessDomain: orNil(condition.unlessDomain),
                    ifTopURL: orNil(condition.ifTopURL),
                    unlessTopURL: orNil(condition.unlessTopURL),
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
            if hosts.isEmpty && entities.isEmpty && cos.domains.patterns.isEmpty {
                hosts = keepOnly.sorted()
            } else {
                hosts = hosts.filter { host in keepOnly.contains { DomainNormalizer.domain(host, matchesScope: $0) } }
                entities = []
                if hosts.isEmpty { return [] }
            }
        }

        let patterns = keepOnly.isEmpty ? Set(cos.domains.patterns.flatMap(\.urlFilters)).sorted() : []

        if hosts.isEmpty && entities.isEmpty && cos.domains.patterns.isEmpty {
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
        return scopes + patterns.map { scope(frame: .pattern(urlFilter: $0), unless: excludedHosts) }
    }

    private func scope(frame: CosmeticFrame?, unless: Set<String>) -> CosmeticScopeKey {
        let wkUnless = SafariContentBlockerRule.domains(unless)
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
            let urlFilter = scope.frame?.urlFilter ?? ".*"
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
        let domains = SafariContentBlockerRule.domains(hosts)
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
}
