// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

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
