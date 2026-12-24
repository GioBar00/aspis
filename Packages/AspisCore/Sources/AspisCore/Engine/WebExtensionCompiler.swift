// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

// MARK: - Audited Scriptlet Registry

/// Canonical scriptlet identifiers supported by Aspis's audited Layer 2 Web Extension runtime.
///
/// Matches uBlock Origin's security boundary: remote filter lists only reference scriptlets by name
/// and string arguments; executable JS is compiled statically inside the signed extension bundle.
public enum AuditedScriptlet: String, CaseIterable, Codable, Sendable, Hashable {
    case abortOnPropertyRead = "abort-on-property-read"
    case abortOnPropertyWrite = "abort-on-property-write"
    case abortCurrentScript = "abort-current-script"
    case setConstant = "set-constant"
    case addEventListenerDefuser = "addEventListener-defuser"
    case noSetTimeoutIf = "no-setTimeout-if"
    case noSetIntervalIf = "no-setInterval-if"
    case noWindowOpenIf = "no-window-open-if"
    case nanoSetIntervalBooster = "nano-setInterval-booster"
    case nanoSetTimeoutBooster = "nano-setTimeout-booster"
    case noXHRIf = "no-xhr-if"
    case noFetchIf = "no-fetch-if"
    case noWebRTC = "no-webrtc"
    case noEvalIf = "noeval-if"
    case jsonPrune = "json-prune"
    case jsonPruneFetchResponse = "json-prune-fetch-response"
    case jsonPruneXHRResponse = "json-prune-xhr-response"
    case replaceXHRResponse = "trusted-replace-xhr-response"
    case replaceFetchResponse = "trusted-replace-fetch-response"
    case jsonEditFetchResponse = "json-edit-fetch-response"
    case trustedJSONEditFetchResponse = "trusted-json-edit-fetch-response"
    case jsonEditXHRResponse = "json-edit-xhr-response"
    case trustedJSONEditXHRResponse = "trusted-json-edit-xhr-response"
    case editInboundObject = "edit-inbound-object"
    case trustedEditInboundObject = "trusted-edit-inbound-object"
    case preventDOMBypass = "trusted-prevent-dom-bypass"
    case removeNodeText = "remove-node-text"
    case removeAttr = "remove-attr"
    case removeClass = "remove-class"
    case setCookie = "set-cookie"
    case setCookieReload = "set-cookie-reload"
    case trustedSetCookie = "trusted-set-cookie"
    case trustedSetCookieReload = "trusted-set-cookie-reload"
    case removeCookie = "remove-cookie"
    case setLocalStorageItem = "set-local-storage-item"
    case setSessionStorageItem = "set-session-storage-item"
    case hrefSanitizer = "href-sanitizer"
    case babDefuser = "bab-defuser"
    case fuckAdBlockDefuser = "fuckadblock-defuser"
    case preserveScrolling = "preserve-scrolling"

    /// Whether this scriptlet performs high-privilege response/cookie rewriting and therefore
    /// must ONLY be compiled from trusted first-party or curated uBO lists (never untrusted
    /// third-party or custom remote subscriptions).
    public var isTrustedOnly: Bool {
        switch self {
        case .replaceXHRResponse, .replaceFetchResponse, .trustedSetCookie, .trustedSetCookieReload,
             .trustedJSONEditFetchResponse, .trustedJSONEditXHRResponse, .trustedEditInboundObject, .preventDOMBypass:
            return true
        default:
            return false
        }
    }

    /// Resolves canonical names and official uBlock Origin short aliases (e.g. `aopr`, `acs`, `aeld`).
    public static func resolve(_ rawName: String) -> AuditedScriptlet? {
        var normalized = rawName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized.hasSuffix(".js") {
            normalized = String(normalized.dropLast(3))
        }
        return aliasMap[normalized]
    }

    private static let aliasMap = shortNames.merging(allCases.map { ($0.rawValue.lowercased(), $0) }) { $1 }

    /// uBlock Origin's short and older names.
    private static let shortNames: [String: AuditedScriptlet] = [
        "aopr": .abortOnPropertyRead,
        "aopw": .abortOnPropertyWrite,
        "acs": .abortCurrentScript,
        "abort-current-inline-script": .abortCurrentScript,
        "set": .setConstant,
        "aeld": .addEventListenerDefuser,
        "prevent-addeventlistener": .addEventListenerDefuser,
        "nostif": .noSetTimeoutIf,
        "settimeout-defuser": .noSetTimeoutIf,
        "nosiif": .noSetIntervalIf,
        "setinterval-defuser": .noSetIntervalIf,
        "nowoif": .noWindowOpenIf,
        "window.open-defuser": .noWindowOpenIf,
        "nano-sib": .nanoSetIntervalBooster,
        "nano-stb": .nanoSetTimeoutBooster,
        "prevent-xhr": .noXHRIf,
        "prevent-fetch": .noFetchIf,
        "nowebrtc": .noWebRTC,
        "noeval": .noEvalIf,
        "noeval-silent": .noEvalIf,
        "trusted-rpfr": .replaceFetchResponse,
        "trusted-replace-fetch": .replaceFetchResponse,
        "rmnt": .removeNodeText,
        "ra": .removeAttr,
        "rc": .removeClass,
        "cookie-remover": .removeCookie,
        "nobab": .babDefuser,
        "nofab": .fuckAdBlockDefuser
    ]

    // MARK: Argument checks

    /// Values `set-constant` can assign, as in uBlock Origin. Anything else needs `trusted-set-constant`,
    /// which Aspis does not run.
    public static let constantValues: Set<String> = [
        "undefined", "false", "true", "null", "", "''", "\"\"", "emptyStr", "emptyObj", "{}", "emptyArr", "[]",
        "noopFunc", "()=>{}", "trueFunc", "falseFunc", "throwFunc", "noopPromiseResolve", "noopPromiseReject",
        "yes", "no"
    ]

    /// Cookie values `set-cookie` may write. Free values need `trusted-set-cookie`. The list is uBlock Origin's:
    /// © 2019-present Raymond Hill and contributors, GPL-3.0-or-later (THIRD_PARTY_NOTICES.md).
    public static let safeCookieValues: Set<String> = [
        "accept", "reject", "accepted", "rejected", "notaccepted", "allow", "disallow", "deny", "allowed",
        "denied", "approved", "disapproved", "checked", "unchecked", "dismiss", "dismissed", "enable",
        "disable", "enabled", "disabled", "essential", "nonessential", "forbidden", "forever", "hide",
        "hidden", "necessary", "required", "ok", "on", "off", "true", "t", "false", "f", "yes", "y", "no",
        "n", "all", "none", "functional", "granted", "done", "decline", "declined", "closed", "next",
        "mandatory", "disagree", "agree"
    ]

    /// The leading arguments the bundled runtime reads, and the uBlock Origin `key, value` pairs it
    /// implements after them. Any other argument would be silently ignored, which can turn a narrow
    /// rule into a broad one (an `rmnt` without its `excludes`), so such invocations are unsupported.
    public var argumentShape: (positional: Int, extraKeys: Set<String>) {
        switch self {
        case .noWebRTC, .babDefuser, .fuckAdBlockDefuser, .preserveScrolling: return (0, [])
        case .abortOnPropertyRead, .abortOnPropertyWrite, .noWindowOpenIf, .noEvalIf, .removeCookie: return (1, [])
        case .setConstant: return (2, ["as"])
        case .addEventListenerDefuser: return (2, ["elements", "protect"])
        case .noSetTimeoutIf, .noSetIntervalIf, .noXHRIf, .jsonPrune, .removeAttr, .removeClass,
             .setLocalStorageItem, .setSessionStorageItem, .hrefSanitizer, .preventDOMBypass:
            return (2, [])
        case .jsonEditFetchResponse, .trustedJSONEditFetchResponse, .jsonEditXHRResponse, .trustedJSONEditXHRResponse:
            return (1, ["propsToMatch"])
        case .jsonPruneFetchResponse, .jsonPruneXHRResponse: return (2, ["propsToMatch"])
        case .removeNodeText: return (2, ["includes", "excludes", "condition", "stay", "quitAfter"])
        case .abortCurrentScript, .nanoSetTimeoutBooster, .nanoSetIntervalBooster, .noFetchIf,
             .replaceXHRResponse, .replaceFetchResponse, .editInboundObject, .trustedEditInboundObject:
            return (3, [])
        // uBlock Origin ignores `domain` for the untrusted cookie scriptlets; so does Aspis.
        case .setCookie, .setCookieReload: return (3, ["reload", "dontOverwrite", "domain"])
        case .trustedSetCookie, .trustedSetCookieReload: return (4, ["reload", "dontOverwrite", "domain"])
        }
    }

    /// The `key, value` pairs after the positional arguments, or nil when they are not pairs of
    /// implemented keys. Trailing empty arguments are ignored, as uBlock Origin ignores them.
    public func extraArguments(_ args: [String]) -> [String: String]? {
        let shape = argumentShape
        var rest = Array(args.dropFirst(shape.positional))
        while rest.last == "" { rest.removeLast() }
        guard rest.count % 2 == 0 else { return nil }
        var pairs: [String: String] = [:]
        for index in stride(from: 0, to: rest.count, by: 2) {
            guard shape.extraKeys.contains(rest[index]) else { return nil }
            pairs[rest[index]] = rest[index + 1]
        }
        return pairs
    }

    /// Whether the bundled implementation can do what these arguments ask. An invocation it cannot
    /// carry out is counted as unsupported instead of being shipped as an active rule that does nothing.
    public func acceptsArguments(_ args: [String]) -> Bool {
        guard let extras = extraArguments(args) else { return false }
        func arg(_ index: Int) -> String { index < args.count ? args[index] : "" }
        func isSmallInteger(_ raw: String) -> Bool {
            guard let value = Int(raw), raw.range(of: #"^-?\d+$"#, options: .regularExpression) != nil else {
                return false
            }
            return abs(value) <= 0x7FFF
        }
        /// A property such as `Node.prototype.appendChild`.
        func isPropertyPath(_ raw: String) -> Bool {
            raw.range(of: #"^[\w$]+(\.[\w$]+)*$"#, options: .regularExpression) != nil
        }
        let cookiePaths: Set<String> = ["", "/", "none"]

        switch self {
        case .setConstant:
            guard !arg(0).isEmpty else { return false }
            let value = arg(1)
            guard Self.constantValues.contains(value) || isSmallInteger(value) else { return false }
            return ["function", "callback", "resolved", "rejected"].contains(extras["as"] ?? "function")
        case .setCookie, .setCookieReload:
            guard !arg(0).isEmpty, cookiePaths.contains(arg(2)) else { return false }
            let value = arg(1).lowercased()
            let unquoted = value.count >= 2 && value.hasPrefix("\"") && value.hasSuffix("\"")
                ? String(value.dropFirst().dropLast()) : value
            return Self.safeCookieValues.contains(unquoted) || isSmallInteger(unquoted)
        case .trustedSetCookie, .trustedSetCookieReload:
            guard !arg(0).isEmpty, cookiePaths.contains(arg(3)) else { return false }
            if let domain = extras["domain"], domain.hasPrefix("/"),
               (try? NSRegularExpression(pattern: String(domain.dropFirst().dropLast()))) == nil {
                return false
            }
            let expiry = arg(2)
            return expiry.isEmpty || expiry == "1day" || expiry == "1year"
                || expiry.range(of: #"^\d+$"#, options: .regularExpression) != nil
        case .noFetchIf:
            guard !arg(0).trimmingCharacters(in: .whitespaces).isEmpty else { return false }
            guard ["", "emptyObj", "emptyArr", "emptyStr", "true"].contains(arg(1)) else { return false }
            return ["", "basic", "cors", "default", "error", "opaque"].contains(arg(2))
        case .noXHRIf:
            guard !arg(0).trimmingCharacters(in: .whitespaces).isEmpty else { return false }
            return ["", "true"].contains(arg(1))
        case .removeNodeText:
            if let quitAfter = extras["quitAfter"], quitAfter.range(of: #"^\d+$"#, options: .regularExpression) == nil {
                return false
            }
            return !arg(0).isEmpty
        case .jsonEditFetchResponse, .trustedJSONEditFetchResponse, .jsonEditXHRResponse, .trustedJSONEditXHRResponse:
            return JSONPathSyntax.accepts(arg(0), trusted: isTrustedOnly)
        case .editInboundObject, .trustedEditInboundObject:
            return isPropertyPath(arg(0)) && isSmallInteger(arg(1)) && JSONPathSyntax.accepts(arg(2), trusted: isTrustedOnly)
        case .preventDOMBypass:
            // Without a second argument uBlock Origin gives the frame the page's whole window; Aspis does not.
            return isPropertyPath(arg(0)) && isPropertyPath(arg(1))
        case .hrefSanitizer:
            let source = arg(1)
            return source.isEmpty || source == "text" || source.hasPrefix("?")
                || source.range(of: #"^\[[^\]]+\]$"#, options: .regularExpression) != nil
        default:
            return true
        }
    }
}

// MARK: - Layer 2 Compiled Wire Models (JSON shared with Safari Web Extension)

public struct CompiledScriptletInvocation: Codable, Equatable, Sendable, Hashable {
    public let name: String
    public let args: [String]
    public var excludedDomains: [String]?
}

public struct CompiledProceduralStep: Codable, Equatable, Sendable, Hashable {
    public let op: String
    public let arg: String
}

public struct CompiledProceduralRule: Codable, Equatable, Sendable, Hashable {
    public let raw: String
    public let baseSelector: String
    public let steps: [CompiledProceduralStep]
    public var excludedDomains: [String]?
}

/// Manifest V3 `declarativeNetRequest` rule JSON compatible with Safari Web Extensions.
public struct DNRRule: Codable, Equatable, Sendable, Hashable {
    public struct Action: Codable, Equatable, Sendable, Hashable {
        public struct Redirect: Codable, Equatable, Sendable, Hashable {
            public struct Transform: Codable, Equatable, Sendable, Hashable {
                public struct QueryTransform: Codable, Equatable, Sendable, Hashable {
                    public let removeParams: [String]
                }
                public let queryTransform: QueryTransform
            }
            public let transform: Transform
        }
        public let type: String
        public var redirect: Redirect?

        static func removingParams(_ params: [String]) -> Action {
            Action(type: "redirect", redirect: .init(transform: .init(queryTransform: .init(removeParams: params))))
        }
    }

    public struct Condition: Codable, Equatable, Sendable, Hashable {
        public var urlFilter: String?
        public var requestDomains: [String]?
        public var excludedRequestDomains: [String]?
        public var initiatorDomains: [String]?
        public var excludedInitiatorDomains: [String]?
        public var domainType: String?
        public var resourceTypes: [String] = ["main_frame", "sub_frame"]
    }

    public let id: Int
    public let priority: Int
    public let action: Action
    public var condition: Condition
}

/// Compares the site keys that rules are indexed by: domains, and entities such as `google.*`.
/// Remembers the answers, because every rule is compared with every exception.
private struct SiteKeyScopes {
    private var known: [String: (all: Set<String>, entities: Set<String>)] = [:]

    private mutating func scopes(of key: String) -> (all: Set<String>, entities: Set<String>) {
        if let found = known[key] { return found }
        let entities: Set<String>
        var all: Set<String>
        if key.hasSuffix(".*") {
            let labels = key.split(separator: ".")
            entities = Set(labels.indices.dropLast().map { labels[$0...].joined(separator: ".") })
            all = entities
        } else {
            entities = Set(EntityDomain.keys(ofHost: key))
            all = entities.union(WebExtensionRuleBundle.domainSuffixes(of: key))
        }
        all.insert(key)
        known[key] = (all, entities)
        return (all, entities)
    }

    /// Whether every host of `key` is one of `scope`'s.
    mutating func isKey(_ key: String, within scope: String) -> Bool {
        scopes(of: key).all.contains(scope)
    }

    /// Whether `key` takes in some, but not all, hosts of `scope`: `m.example.com` or `m.example.*` of `example.com`.
    mutating func key(_ key: String, narrows scope: String) -> Bool {
        guard !isKey(scope, within: key) else { return false }
        if isKey(key, within: scope) { return true }
        return key.hasSuffix(".*") && !scopes(of: key).entities.isDisjoint(with: scopes(of: scope).entities)
    }
}

/// Complete Layer 2 rule bundle persisted to App Group (`web-extension-rules.json`)
/// and consumed by the Aspis Safari Web Extension.
public struct WebExtensionRuleBundle: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int = Self.currentSchemaVersion
    public var generatedAt: Date = .now
    /// Of the rules alone, without the date and the counts.
    public private(set) var sha256: String = ""
    /// Domain or entity (`google.*`) -> scriptlets (matches apex and subdomains during extension lookup).
    public let scriptletsByDomain: [String: [CompiledScriptletInvocation]]
    /// Domain or entity -> procedural cosmetic rules.
    public private(set) var proceduralByDomain: [String: [CompiledProceduralRule]]
    /// Global procedural rules (applied to all domains except `excludedDomains`).
    public private(set) var globalProcedural: [CompiledProceduralRule]
    /// MV3 declarativeNetRequest `$removeparam` tracking cleanup rules.
    public private(set) var dnrRemoveParamRules: [DNRRule]
    /// Summary counts for fast UI / popup display.
    public let activeScriptletCount: Int
    public let unsupportedScriptletCount: Int
    public private(set) var activeProceduralCount: Int
    public let dnrRuleCount: Int

    /// The host and its parent domains, as the extension looks them up (`domainSuffixes` in `background/state.js`).
    static func domainSuffixes(of host: String) -> [String] {
        let parts = host.split(separator: ".")
        guard parts.count >= 2 else { return [host] }
        var result: [String] = []
        for i in 0..<(parts.count - 1) {
            result.append(parts[i...].joined(separator: "."))
        }
        return result
    }

    /// Incrementally updates DNR allowlist exclusions without re-parsing filter lists
    /// (used inside the memory-constrained Safari Web Extension `.appex`).
    public func patchingAllowlist(
        oldAllowlist: [String],
        newAllowlist: [String],
        now: Date = .now
    ) -> WebExtensionRuleBundle {
        let normalized = { DomainNormalizer.normalizeDomain($0, stripSchemeAndPath: true, allowIPv4: true) }
        let old = Set(oldAllowlist.compactMap(normalized))
        let new = Set(newAllowlist.compactMap(normalized))
        func patched(_ domains: [String]?) -> [String]? {
            let next = Set(domains ?? []).subtracting(old).union(new)
            return next.isEmpty ? nil : next.sorted()
        }

        var bundle = self
        for index in bundle.dnrRemoveParamRules.indices {
            let condition = dnrRemoveParamRules[index].condition
            bundle.dnrRemoveParamRules[index].condition.excludedRequestDomains = patched(condition.excludedRequestDomains)
            bundle.dnrRemoveParamRules[index].condition.excludedInitiatorDomains = patched(condition.excludedInitiatorDomains)
        }
        return bundle.stamped(now)
    }

    /// Incrementally merges newly compiled procedural cosmetic rules (e.g., from Element Picker
    /// or Smart AI Scan) into the cached bundle without re-parsing all filter lists.
    public func mergingProcedural(
        from delta: WebExtensionRuleBundle,
        now: Date = .now
    ) -> WebExtensionRuleBundle {
        var bundle = self
        func add(_ rules: [CompiledProceduralRule], to existing: inout [CompiledProceduralRule]) {
            var seen = Set(existing)
            let new = rules.filter { seen.insert($0).inserted }
            existing += new
            bundle.activeProceduralCount += new.count
        }
        for (domain, rules) in delta.proceduralByDomain {
            var merged = proceduralByDomain[domain] ?? []
            add(rules, to: &merged)
            bundle.proceduralByDomain[domain] = merged
        }
        var merged = globalProcedural
        add(delta.globalProcedural, to: &merged)
        bundle.globalProcedural = merged
        return bundle.stamped(now)
    }

    /// The bundle with this date and the hash of its rules.
    func stamped(_ date: Date) -> WebExtensionRuleBundle {
        struct Rules: Encodable {
            let scriptletsByDomain: [String: [CompiledScriptletInvocation]]
            let proceduralByDomain: [String: [CompiledProceduralRule]]
            let globalProcedural: [CompiledProceduralRule]
            let dnrRemoveParamRules: [DNRRule]
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let rules = Rules(
            scriptletsByDomain: scriptletsByDomain,
            proceduralByDomain: proceduralByDomain,
            globalProcedural: globalProcedural,
            dnrRemoveParamRules: dnrRemoveParamRules
        )
        var bundle = self
        bundle.generatedAt = date
        bundle.sha256 = ((try? encoder.encode(rules)) ?? Data()).sha256Hex
        return bundle
    }
}

// MARK: - Layer 2 Compiler

/// Compiles parsed uBO scriptlets, procedural cosmetic filters, and `$removeparam` modifiers into
/// a domain-indexed `WebExtensionRuleBundle` for the Aspis Safari Web Extension.
public struct WebExtensionCompiler: Sendable {
    public static let maxDNRRules = 4_000

    /// The built-in tracking-parameter rules have the IDs from 1, one per parameter, and the list rules the
    /// IDs from here. The extension installs the built-in ones alone if Safari rejects the list rules.
    public static let firstListDNRRuleID = 10_000

    /// Every `$removeparam` rule shares one priority. Safari then applies all the rules that match a URL;
    /// with different priorities it applied only the highest, so the list rules hid the built-in one.
    public static let removeParamDNRPriority = 1

    /// Lists permitted to invoke privileged `trusted-*` scriptlets, such as `trusted-replace-{fetch,xhr}-response`
    /// and `trusted-set-cookie`. Remote third-party or custom subscriptions are NEVER trusted by default.
    public static let defaultTrustedListIDs: Set<String> = [
        "starter-extra",
        "ublock-filters",
        "ublock-privacy",
        "ublock-badware",
        "ublock-annoyances-cookies",
        "ublock-annoyances-others",
        "ublock-unbreak",
        "ublock-quick-fixes",
        "user-custom-rules"
    ]

    /// Built-in high-confidence tracking query parameters stripped when tracking cleanup is enabled.
    public static let baselineTrackingParams: [String] = [
        "utm_source", "utm_medium", "utm_campaign", "utm_term", "utm_content", "utm_id",
        "fbclid", "gclid", "gbraid", "wbraid", "dclid", "msclkid", "yclid",
        "mc_cid", "mc_eid", "igshid", "_hsenc", "_hsmi", "mkt_tok", "ref_src"
    ]

    /// Precomputed `[Character]` operator table to avoid inner-loop allocations during parsing.
    private static let supportedProceduralOperators: [(name: String, chars: [Character])] = [
        "has-text", "style", "upward", "xpath", "remove",
        "remove-attr", "remove-class", "matches-css", "matches-attr",
        "matches-path", "min-text-length"
    ].map { ($0, Array($0)) }

    public init() {}

    public func compile(
        parsedLists: [ParsedFilterList],
        allowlistedDomains: [String] = [],
        enableBaselineTrackingCleanup: Bool = true,
        trustedListIDs: Set<String> = Self.defaultTrustedListIDs,
        now: Date = .now
    ) -> WebExtensionRuleBundle {
        // 0. Collect global `$badfilter` rules AND page-wide `@@||domain^$document` exceptions.
        // Sites the lists exempt with `@@||site^$document` lose their scriptlets and procedural rules here.
        // Sites the user paused do not: the extension checks the pause list on every page, so resuming a
        // site needs no recompile. Only the DNR rules, which run outside the extension's scripts, exclude them.
        let badFilters = BadFilters(parsedLists)
        var exemptSites: Set<String> = []
        for rule in parsedLists.lazy.flatMap(\.networkRules) where rule.isPageException && !rule.isBadFilter {
            if !rule.isRegex, rule.loadType == nil, rule.domains == DomainConstraints(),
               rule.advancedModifiers.isEmpty, !badFilters.cancels(rule),
               let pureDomain = WebKitRegexTranslator.extractPureDomain(from: rule.pattern)
            {
                exemptSites.insert(pureDomain)
            }
        }

        // Rules are indexed by site key: a domain, or an entity such as `google.*`.
        var scopes = SiteKeyScopes()

        // 1. Collect scriptlet exceptions (`domain#@#+js(name, ...)`, global `#@#+js(...)`)
        struct ScriptletException: Hashable {
            /// Empty for every site.
            let domain: String
            /// `nil` for every scriptlet (`#@#+js()`).
            let scriptlet: AuditedScriptlet?
            /// Empty for every use of the scriptlet.
            let args: [String]
        }
        var scriptletExceptions: Set<ScriptletException> = []
        for rule in parsedLists.lazy.flatMap(\.scriptletRules) where rule.isException {
            if rule.widensWithoutEntities(expandsExcludedEntities: true) { continue }
            // Negated-only exception (`~bad.com#@#+js(...)`) is NOT a global exception; handle conservatively
            if rule.includeKeys.isEmpty && !rule.excludeKeys.isEmpty { continue }
            let scriptlet = AuditedScriptlet.resolve(rule.name)
            guard rule.name.isEmpty || scriptlet != nil else { continue }
            for domain in rule.includeKeys.isEmpty ? [""] : rule.includeKeys {
                scriptletExceptions.insert(
                    ScriptletException(domain: domain, scriptlet: scriptlet, args: rule.name.isEmpty ? [] : rule.arguments)
                )
            }
        }

        // 2. Compile audited scriptlets indexed by domain
        var scriptletsByDomain: [String: [CompiledScriptletInvocation]] = [:]
        var seenScriptletsByDomain: [String: Set<CompiledScriptletInvocation>] = [:]
        var activeScriptletCount = 0
        var unsupportedScriptletCount = 0

        // `#@#+js()` switches every scriptlet off, and then none counts as unsupported.
        let allScriptletsAreOff = scriptletExceptions.contains(ScriptletException(domain: "", scriptlet: nil, args: []))
        for list in allScriptletsAreOff ? [] : parsedLists {
            let isTrustedList = trustedListIDs.contains(list.listID)
            for rule in list.scriptletRules where !rule.isException {
                // Security boundary: untrusted remote/custom lists CANNOT invoke `trusted-*` scriptlets.
                // Arguments the bundled implementation cannot honour would make an active rule that does nothing.
                let rawLower = rule.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard let resolved = AuditedScriptlet.resolve(rule.name),
                      isTrustedList || !(resolved.isTrustedOnly || rawLower.hasPrefix("trusted-")),
                      resolved.acceptsArguments(rule.arguments)
                else {
                    unsupportedScriptletCount += 1
                    continue
                }
                if rule.widensWithoutEntities(expandsExcludedEntities: true) { continue }

                // The sites without this rule: page-wide `@@||example.com^$document`, and matching `#@#+js()`.
                let exceptions = scriptletExceptions.filter {
                    ($0.scriptlet == nil || $0.scriptlet == resolved) && ($0.args.isEmpty || $0.args == rule.arguments)
                }
                if exceptions.contains(where: \.domain.isEmpty) { continue }
                let exceptedSites = exemptSites.union(exceptions.map(\.domain))

                // For safety and performance, scriptlets must be scoped to at least one site.
                for domain in rule.includeKeys {
                    // An exception for a site also holds below it
                    // (e.g., `example.com#@#+js()` suppresses `sub.example.com##+js(...)`)
                    if exceptedSites.contains(where: { scopes.isKey(domain, within: $0) }) { continue }
                    let excluded = Set(rule.excludeKeys).union(exceptedSites.filter { scopes.key($0, narrows: domain) })
                    let inv = CompiledScriptletInvocation(
                        name: resolved.rawValue,
                        args: rule.arguments,
                        excludedDomains: excluded.isEmpty ? nil : excluded.sorted()
                    )
                    if seenScriptletsByDomain[domain, default: []].insert(inv).inserted {
                        scriptletsByDomain[domain, default: []].append(inv)
                        activeScriptletCount += 1
                    }
                }
            }
        }

        // 3. Collect procedural exceptions (separating global, positive, and negated `~domain#@#`)
        var proceduralExceptionsBySelector: [String: Set<String>] = [:]
        var negatedProceduralExceptionsBySelector: [String: Set<String>] = [:]
        var globalProceduralExceptions: Set<String> = []
        for rule in parsedLists.lazy.flatMap(\.proceduralRules) where rule.isException {
            if rule.widensWithoutEntities(expandsExcludedEntities: true) { continue }
            if !rule.includeKeys.isEmpty {
                proceduralExceptionsBySelector[rule.selector, default: []].formUnion(rule.includeKeys)
            } else if rule.excludeKeys.isEmpty {
                globalProceduralExceptions.insert(rule.selector)
            } else {
                negatedProceduralExceptionsBySelector[rule.selector, default: []].formUnion(rule.excludeKeys)
            }
        }

        // `@@||host^$generichide` turns off the generic procedural rules on `host`, `$specifichide` the
        // site-specific ones, and `$elemhide` both. Other patterns cannot be told apart by host here.
        let hideExceptions = CosmeticFilteringExceptions(parsedLists, badFilters: badFilters)

        var proceduralByDomain: [String: [CompiledProceduralRule]] = [:]
        var seenProcByDomain: [String: Set<CompiledProceduralRule>] = [:]
        var globalProcedural: [CompiledProceduralRule] = []
        var seenGlobalProc: Set<CompiledProceduralRule> = []
        var activeProceduralCount = 0

        for rule in parsedLists.lazy.flatMap(\.proceduralRules) where !rule.isException {
            if rule.widensWithoutEntities(expandsExcludedEntities: true) { continue }
            if globalProceduralExceptions.contains(rule.selector) { continue }
            guard let (baseSelector, steps) = parseProceduralChain(rule.selector) else { continue }
            func compiled(excluding domains: Set<String>) -> CompiledProceduralRule {
                CompiledProceduralRule(
                    raw: rule.raw,
                    baseSelector: baseSelector,
                    steps: steps,
                    excludedDomains: domains.isEmpty ? nil : domains.sorted()
                )
            }

            var includes = rule.includeKeys
            if let keepOnly = negatedProceduralExceptionsBySelector[rule.selector] {
                if includes.isEmpty {
                    includes = keepOnly.sorted()
                } else {
                    includes = includes.filter { include in keepOnly.contains { scopes.isKey(include, within: $0) } }
                    if includes.isEmpty { continue }
                }
            }

            let excluded = Set(rule.excludeKeys)
                .union(proceduralExceptionsBySelector[rule.selector] ?? [])
                .union(exemptSites)

            if includes.isEmpty {
                // Only allow global procedural rules with a concrete, non-wildcard base selector
                guard !baseSelector.isEmpty, baseSelector != "*" else { continue }
                let compiled = compiled(excluding: excluded.union(hideExceptions.genericHosts))
                if seenGlobalProc.insert(compiled).inserted {
                    globalProcedural.append(compiled)
                    activeProceduralCount += 1
                }
                continue
            }
            let excludedSpecific = excluded.union(hideExceptions.specificHosts)
            for domain in includes {
                // Exact or parent-domain `#@#` exception suppresses this domain
                if excludedSpecific.contains(where: { scopes.isKey(domain, within: $0) }) { continue }
                // Retain only subdomain exclusions relevant to `domain`
                let compiled = compiled(excluding: excludedSpecific.filter { scopes.key($0, narrows: domain) })
                if seenProcByDomain[domain, default: []].insert(compiled).inserted {
                    proceduralByDomain[domain, default: []].append(compiled)
                    activeProceduralCount += 1
                }
            }
        }

        // 4. Compile `$removeparam` tracking cleanup rules to MV3 declarativeNetRequest
        let normalizedAllowlist = allowlistedDomains.compactMap {
            DomainNormalizer.normalizeDomain($0, stripSchemeAndPath: true, allowIPv4: true)
        }
        let dnrRules = compileRemoveParamDNRRules(
            parsedLists: parsedLists,
            badFilters: badFilters,
            exemptSites: exemptSites.union(normalizedAllowlist),
            enableBaselineTrackingCleanup: enableBaselineTrackingCleanup
        )

        return WebExtensionRuleBundle(
            scriptletsByDomain: scriptletsByDomain,
            proceduralByDomain: proceduralByDomain,
            globalProcedural: globalProcedural,
            dnrRemoveParamRules: dnrRules,
            activeScriptletCount: activeScriptletCount,
            unsupportedScriptletCount: unsupportedScriptletCount,
            activeProceduralCount: activeProceduralCount,
            dnrRuleCount: dnrRules.count
        ).stamped(now)
    }

    // MARK: - Procedural Chain Parser

    /// Splits a uBO procedural selector into a safe `baseSelector` and ordered execution steps.
    ///
    /// Hardened against:
    /// - Leading `:matches-path(/article) .paywall` (extracts `matches-path` precondition and keeps
    ///   `.paywall` as `baseSelector` instead of emitting `baseSelector: ""` which blanked `<html>`!)
    /// - Trailing combinators (`article:has-text(Sponsored) > .ad-badge` -> `select("> .ad-badge")`)
    /// - Procedural operators nested inside `:not(:has-text(...))` (rejected instead of corrupting `baseSelector`)
    /// - Top-level comma selector lists (`div.a, div.b:has-text(Ad)`) (rejected instead of misapplying to `div.a`)
    func parseProceduralChain(_ selector: String) -> (String, [CompiledProceduralStep])? {
        let trimmed = selector.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let chars = Array(trimmed)

        // Reject top-level comma selector lists (e.g. `div.a, div.b:has-text(Ad)`) and unbalanced parens/brackets
        if containsTopLevelComma(chars) {
            return nil
        }

        // Extract leading `:matches-path(...)` preconditions cleanly before scanning the base selector.
        // Example: `:matches-path(/article) .paywall:remove()`
        // -> leadingSteps: [matches-path("/article")], remaining: `.paywall:remove()`
        var leadingSteps: [CompiledProceduralStep] = []
        var cursor = 0
        while cursor < chars.count {
            while cursor < chars.count && chars[cursor].isWhitespace { cursor += 1 }
            guard cursor < chars.count, chars[cursor] == ":" else { break }
            if let match = matchProceduralOperator(in: chars, at: cursor), match.op == "matches-path" {
                leadingSteps.append(CompiledProceduralStep(op: match.op, arg: match.arg))
                cursor = match.nextIndex
            } else {
                break
            }
        }
        while cursor < chars.count && chars[cursor].isWhitespace { cursor += 1 }

        // If the entire selector was ONLY `:matches-path(...)` with no target selector, reject
        // so we NEVER fall back to hiding `<html>`!
        if !leadingSteps.isEmpty && cursor >= chars.count {
            return nil
        }

        var baseEnd: Int?
        var steps: [CompiledProceduralStep] = leadingSteps
        var i = cursor
        var inSingleQuote = false
        var inDoubleQuote = false
        var bracketDepth = 0
        var parenDepth = 0
        var lastTokenEnd = cursor

        while i < chars.count {
            let ch = chars[i]
            if ch == "\\" {
                guard i + 1 < chars.count else { return nil }
                i += 2
                continue
            }
            if inSingleQuote {
                if ch == "'" { inSingleQuote = false }
                i += 1
                continue
            }
            if inDoubleQuote {
                if ch == "\"" { inDoubleQuote = false }
                i += 1
                continue
            }
            if ch == "'" { inSingleQuote = true; i += 1; continue }
            if ch == "\"" { inDoubleQuote = true; i += 1; continue }
            if ch == "[" { bracketDepth += 1; i += 1; continue }
            if ch == "]" {
                bracketDepth -= 1
                if bracketDepth < 0 { return nil }
                i += 1
                continue
            }
            if ch == "(" { parenDepth += 1; i += 1; continue }
            if ch == ")" {
                parenDepth -= 1
                if parenDepth < 0 { return nil }
                i += 1
                continue
            }

            if ch == ":", bracketDepth == 0 {
                if let match = matchProceduralOperator(in: chars, at: i) {
                    // Reject procedural ops nested inside `:not(...)` / `:is(...)` / `:has(...)`
                    if parenDepth > 0 {
                        return nil
                    }
                    if baseEnd == nil {
                        baseEnd = i
                    } else if i > lastTokenEnd {
                        // Trailing selector/combinator segment between two procedural operators
                        // e.g. `article:has-text(Sponsored) > .ad-badge:remove()`
                        let between = String(chars[lastTokenEnd..<i]).trimmingCharacters(in: .whitespaces)
                        if !between.isEmpty {
                            guard isValidRelativeOrStandardSelector(between) else { return nil }
                            steps.append(CompiledProceduralStep(op: "select", arg: between))
                        }
                    }
                    steps.append(CompiledProceduralStep(op: match.op, arg: match.arg))
                    i = match.nextIndex
                    lastTokenEnd = i
                    continue
                }
            }
            i += 1
        }

        guard !inSingleQuote, !inDoubleQuote, bracketDepth == 0, parenDepth == 0 else {
            return nil
        }

        let base: String
        if let end = baseEnd {
            base = String(chars[cursor..<end]).trimmingCharacters(in: .whitespaces)
            // Handle any trailing selector after the last procedural operator:
            // e.g. `article:has-text(Sponsored) > .ad-badge`
            if lastTokenEnd < chars.count {
                let trailing = String(chars[lastTokenEnd..<chars.count]).trimmingCharacters(in: .whitespaces)
                if !trailing.isEmpty {
                    guard isValidRelativeOrStandardSelector(trailing) else { return nil }
                    steps.append(CompiledProceduralStep(op: "select", arg: trailing))
                }
            }
        } else if !leadingSteps.isEmpty {
            // Pure leading `:matches-path(...)` + standard CSS selector (e.g. `:matches-path(/article) .paywall`)
            base = String(chars[cursor..<chars.count]).trimmingCharacters(in: .whitespaces)
        } else {
            return nil
        }

        guard !steps.isEmpty else { return nil }

        // Empty `baseSelector` is ONLY valid when evaluating a root `:xpath(...)` query.
        // Never allow empty `baseSelector` for `:matches-path`, `:has-text`, `:remove`, etc.
        if base.isEmpty {
            guard steps.first?.op == "xpath" else { return nil }
            return ("", steps)
        }

        guard CSSSelectorValidator.isValidWebKitSelector(base) else {
            return nil
        }
        return (base, steps)
    }

    private func containsTopLevelComma(_ chars: [Character]) -> Bool {
        var inSQ = false
        var inDQ = false
        var bracketDepth = 0
        var parenDepth = 0
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\\" {
                i += 2
                continue
            }
            if inSQ {
                if ch == "'" { inSQ = false }
            } else if inDQ {
                if ch == "\"" { inDQ = false }
            } else {
                switch ch {
                case "'": inSQ = true
                case "\"": inDQ = true
                case "[": bracketDepth += 1
                case "]": bracketDepth = max(0, bracketDepth - 1)
                case "(": parenDepth += 1
                case ")": parenDepth = max(0, parenDepth - 1)
                case "," where bracketDepth == 0 && parenDepth == 0:
                    return true
                default: break
                }
            }
            i += 1
        }
        return false
    }

    /// Validates a trailing combinator/selector segment like `> .ad-badge`, `+ .promo`, or `.child`.
    private func isValidRelativeOrStandardSelector(_ segment: String) -> Bool {
        var trimmed = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if let first = trimmed.first, first == ">" || first == "+" || first == "~" {
            trimmed = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return false }
        }
        return CSSSelectorValidator.isValidWebKitSelector(trimmed)
    }

    private func matchProceduralOperator(
        in chars: [Character],
        at colonIndex: Int
    ) -> (op: String, arg: String, nextIndex: Int)? {
        let remainingCount = chars.count - (colonIndex + 1)
        for entry in Self.supportedProceduralOperators {
            let opChars = entry.chars
            guard remainingCount >= opChars.count + 2,
                  chars[(colonIndex + 1)...].starts(with: opChars)
            else { continue }
            let openParenIndex = colonIndex + 1 + opChars.count
            guard chars[openParenIndex] == "(" else { continue }

            var depth = 1
            var j = openParenIndex + 1
            var inSQ = false
            var inDQ = false
            while j < chars.count && depth > 0 {
                let c = chars[j]
                if c == "\\" {
                    j += 2
                    continue
                }
                if inSQ {
                    if c == "'" { inSQ = false }
                } else if inDQ {
                    if c == "\"" { inDQ = false }
                } else if c == "'" {
                    inSQ = true
                } else if c == "\"" {
                    inDQ = true
                } else if c == "(" {
                    depth += 1
                } else if c == ")" {
                    depth -= 1
                    if depth == 0 { break }
                }
                j += 1
            }

            guard depth == 0 else { return nil }
            let arg = String(chars[(openParenIndex + 1)..<j]).trimmingCharacters(in: .whitespaces)
            return (entry.name, arg, j + 1)
        }
        return nil
    }

    // MARK: - DNR `$removeparam` Compilation

    private func compileRemoveParamDNRRules(
        parsedLists: [ParsedFilterList],
        badFilters: BadFilters,
        exemptSites: Set<String>,
        enableBaselineTrackingCleanup: Bool
    ) -> [DNRRule] {
        // Collect `@@...$removeparam=<name>` exceptions so exempted params/domains are respected.
        // The key "*" stands for every parameter.
        var globalExemptParams: Set<String> = []
        var patternExemptParams: [String: Set<String>] = [:] // urlFilter -> exempted param names
        var domainExemptParams: [String: Set<String>] = [:]  // param -> exempted request/initiator domains

        func applies(_ rule: NetworkRule) -> Bool {
            !rule.advancedModifiers.isEmpty && !rule.isBadFilter && !rule.isRegex && !rule.hasUnsafeDomainWidening
                && !badFilters.cancels(rule)
        }
        func filter(of rule: NetworkRule) -> String { rule.pattern.isEmpty ? "*" : rule.pattern }

        for rule in parsedLists.lazy.flatMap(\.networkRules) where rule.isException && applies(rule) {
            for mod in rule.advancedModifiers {
                guard mod.lowercased() == "removeparam" || removedParam(in: mod) != nil else { continue }
                let param = removedParam(in: mod) ?? "*"
                let isForEveryParam = param == "*"
                if !rule.includeDomains.isEmpty && !isForEveryParam {
                    domainExemptParams[param, default: []].formUnion(rule.includeDomains)
                    continue
                }
                if rule.includeDomains.isEmpty {
                    if filter(of: rule) == "*" && !isForEveryParam { globalExemptParams.insert(param) }
                    patternExemptParams[filter(of: rule), default: []].insert(param)
                }
                if let domain = WebKitRegexTranslator.extractPureDomain(from: rule.pattern) {
                    domainExemptParams[param, default: []].insert(domain)
                }
            }
        }

        var rules: [DNRRule] = []
        if enableBaselineTrackingCleanup {
            let excluded = exemptSites.union(domainExemptParams["*"] ?? []).sorted()
            let excludedOpt = excluded.isEmpty ? nil : excluded
            let baselineParams = Self.baselineTrackingParams.filter { !globalExemptParams.contains($0) }
            rules = baselineParams.enumerated().map { index, param in
                DNRRule(
                    id: index + 1,
                    priority: Self.removeParamDNRPriority,
                    action: .removingParams([param]),
                    condition: .init(
                        urlFilter: "^\(param)=",
                        excludedRequestDomains: excludedOpt,
                        excludedInitiatorDomains: excludedOpt,
                        // Pages only, like list rules for every address below.
                        resourceTypes: ["main_frame"]
                    )
                )
            }
        }

        // Merge static `$removeparam=<name>` rules that have the same condition
        struct RemoveParamBucketKey: Hashable, Comparable {
            let urlFilter: String
            let initiatorDomains: [String]
            let excludedInitiatorDomains: [String]
            let excludedRequestDomains: [String]
            let domainType: String?
            let resourceTypes: [String]

            static func < (lhs: RemoveParamBucketKey, rhs: RemoveParamBucketKey) -> Bool {
                if lhs.urlFilter != rhs.urlFilter { return lhs.urlFilter < rhs.urlFilter }
                if lhs.initiatorDomains != rhs.initiatorDomains {
                    return lhs.initiatorDomains.lexicographicallyPrecedes(rhs.initiatorDomains)
                }
                if lhs.excludedInitiatorDomains != rhs.excludedInitiatorDomains {
                    return lhs.excludedInitiatorDomains.lexicographicallyPrecedes(rhs.excludedInitiatorDomains)
                }
                if lhs.excludedRequestDomains != rhs.excludedRequestDomains {
                    return lhs.excludedRequestDomains.lexicographicallyPrecedes(rhs.excludedRequestDomains)
                }
                let ldt = lhs.domainType ?? ""
                let rdt = rhs.domainType ?? ""
                if ldt != rdt { return ldt < rdt }
                return lhs.resourceTypes.lexicographicallyPrecedes(rhs.resourceTypes)
            }
        }
        var groupedParams: [RemoveParamBucketKey: Set<String>] = [:]

        for rule in parsedLists.lazy.flatMap(\.networkRules) where !rule.isException && applies(rule) {
            // Skip rules carrying other unsupported advanced modifiers besides `removeparam=`
            guard !rule.hasConflictingLoadType,
                  rule.advancedModifiers.allSatisfy({ $0.lowercased().hasPrefix("removeparam=") })
            else { continue }

            let filter = filter(of: rule)
            // WebKit does not block a frame that a redirect rule matched first, so with a rule for every
            // address an advert's frame would get through as soon as its address holds `gclid=`.
            let isForEveryAddress = filter == "*" && rule.includeDomains.isEmpty && !rule.hasUnsupportedIncludeDomains
            var dnrTypes = resolveDNRResourceTypes(for: rule)
            if isForEveryAddress { dnrTypes.removeAll { $0 == "sub_frame" } }
            guard !dnrTypes.isEmpty, isValidDNRURLFilter(filter) else { continue }

            let domainType: String? = switch rule.loadType {
            case .firstParty: "firstParty"
            case .thirdParty: "thirdParty"
            case nil: nil
            }

            for param in rule.advancedModifiers.compactMap(removedParam) {
                // Skip if cancelled globally or on the exact same urlFilter
                if globalExemptParams.contains(param) { continue }
                if let exempt = patternExemptParams[filter], exempt.contains("*") || exempt.contains(param) { continue }
                if isForEveryAddress && enableBaselineTrackingCleanup && Self.baselineTrackingParams.contains(param) { continue }

                let excludedRequests = exemptSites
                    .union(domainExemptParams[param] ?? [])
                    .union(domainExemptParams["*"] ?? [])
                for urlFilter in Self.urlFilters(matching: filter, withParam: param) {
                    let key = RemoveParamBucketKey(
                        urlFilter: urlFilter,
                        initiatorDomains: rule.includeDomains.sorted(),
                        excludedInitiatorDomains: excludedRequests.union(rule.excludeDomains).sorted(),
                        excludedRequestDomains: excludedRequests.sorted(),
                        domainType: domainType,
                        resourceTypes: dnrTypes
                    )
                    groupedParams[key, default: []].insert(param)
                }
            }
        }

        let groups = groupedParams.sorted { $0.key < $1.key }.prefix(max(0, Self.maxDNRRules - rules.count))
        rules += groups.enumerated().map { index, group in
            func orNil(_ domains: [String]) -> [String]? { domains.isEmpty ? nil : domains }
            return DNRRule(
                id: Self.firstListDNRRuleID + index,
                priority: Self.removeParamDNRPriority,
                action: .removingParams(group.value.sorted()),
                condition: .init(
                    urlFilter: group.key.urlFilter,
                    excludedRequestDomains: orNil(group.key.excludedRequestDomains),
                    initiatorDomains: orNil(group.key.initiatorDomains),
                    excludedInitiatorDomains: orNil(group.key.excludedInitiatorDomains),
                    domainType: group.key.domainType,
                    resourceTypes: group.key.resourceTypes
                )
            )
        }
        return rules
    }

    /// Narrows a `$removeparam` pattern to the URLs that carry the parameter.
    ///
    /// WebKit does not block a page or frame that a redirect rule matched first, even when the redirect
    /// changes nothing. A rule for every URL would therefore let frames through that the content blockers block.
    static func urlFilters(matching pattern: String, withParam param: String) -> [String] {
        // `^` matches the `?` or `&` before the name.
        let suffix = "^\(param)="
        if pattern.allSatisfy({ $0 == "*" }) { return [suffix] }
        // A pattern that is anchored at its end or already describes the query cannot take a suffix.
        if pattern.hasSuffix("|") || pattern.contains(where: { "?&=".contains($0) }) { return [pattern] }
        if pattern.hasSuffix("*") { return [pattern + suffix] }
        // In `||host/path^` the last `^` can be the `?` itself; after a bare host it is always the `/`.
        if pattern.hasSuffix("^"), WebKitRegexTranslator.extractPureDomain(from: pattern) == nil {
            return [pattern + String(suffix.dropFirst()), pattern + "*" + suffix]
        }
        return [pattern + "*" + suffix]
    }

    /// The name in `removeparam=name`, or `nil` for anything Aspis cannot remove, such as a regular expression.
    private func removedParam(in modifier: String) -> String? {
        guard modifier.lowercased().hasPrefix("removeparam=") else { return nil }
        let param = modifier.dropFirst("removeparam=".count).trimmingCharacters(in: .whitespaces)
        return isValidStaticQueryParam(param) ? param : nil
    }

    private func isValidStaticQueryParam(_ param: String) -> Bool {
        guard !param.isEmpty,
              !param.hasPrefix("/"),
              !param.hasPrefix("~"),
              param.utf8.count <= 128
        else {
            return false
        }
        return param.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == ".") }
    }

    private func isValidDNRURLFilter(_ filter: String) -> Bool {
        guard !filter.isEmpty, filter.utf8.count <= 2_048 else { return false }
        return WebKitRegexTranslator.isPrintableASCII(filter)
    }

    /// Maps uBO `NetworkRule` resource-type constraints to MV3 `declarativeNetRequest` resource types.
    private func resolveDNRResourceTypes(for rule: NetworkRule) -> [String] {
        let allDNRTypes: Set<String> = [
            "main_frame", "sub_frame", "script", "image", "stylesheet",
            "font", "xmlhttprequest", "media", "ping", "websocket", "other"
        ]

        func mapToDNR(_ type: ResourceType) -> [String] {
            switch type {
            case .document: ["main_frame", "sub_frame"]
            case .script: ["script"]
            case .image, .svgDocument: ["image"]
            case .styleSheet: ["stylesheet"]
            case .font: ["font"]
            case .fetch, .raw: ["xmlhttprequest"]
            case .media: ["media"]
            case .ping: ["ping"]
            case .websocket: ["websocket"]
            case .popup: ["main_frame"]
            case .other: ["other"]
            }
        }

        var included: Set<String> = []
        if rule.isDocumentRule { included.insert("main_frame") }
        if rule.isSubdocumentRule { included.insert("sub_frame") }
        for t in rule.resourceTypes {
            included.formUnion(mapToDNR(t))
        }

        var excluded: Set<String> = []
        if rule.isExcludedDocumentRule { excluded.insert("main_frame") }
        if rule.isExcludedSubdocumentRule { excluded.insert("sub_frame") }
        for t in rule.excludedResourceTypes {
            excluded.formUnion(mapToDNR(t))
        }

        if !included.isEmpty { return included.subtracting(excluded).sorted() }
        if !excluded.isEmpty { return allDNRTypes.subtracting(excluded).sorted() }
        // Default for `$removeparam` with no explicit resource type: navigation frames (`main_frame`, `sub_frame`)
        return ["main_frame", "sub_frame"]
    }
}
