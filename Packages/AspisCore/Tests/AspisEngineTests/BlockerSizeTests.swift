// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisEngine
import Foundation
import Testing

@Suite("How large the file of a blocker gets, which an iPhone limits")
struct BlockerSizeTests {
    /// 300 blocks for ads, with an exception, hides, and blocks of the others.
    private static let lists = [
        FilterParser().parse(
            (1...300).map { "||ad-\($0).example.com^" }.joined(separator: "\n") + "\n@@||ad-300.example.com/ok^\n##.generic\nsite.test##.specific",
            listID: "a", slot: .ads
        ),
        FilterParser().parse("||spy.test^$script,domain=a.test|b.test\n*$script,denyallow=c.test,domain=d.test", listID: "p", slot: .privacy),
        FilterParser().parse("##.cookies\n@@||quiet.test^$generichide", listID: "n", slot: .annoyances),
    ]

    private static func compile(bytes: Int = 20_000, paused: [ContentBlockerSlot: [String]] = [:]) -> CompilationOutput {
        SafariRuleCompiler(maxBytesPerSlot: bytes).compile(parsedLists: lists, paused: paused)
    }

    private static func rules(_ slot: ContentBlockerSlot, in output: CompilationOutput) throws -> [SafariContentBlockerRule] {
        try JSONDecoder().decode([SafariContentBlockerRule].self, from: try #require(output.payloads[slot]).jsonData)
    }

    @Test("The size of a rule is counted exactly as it is written")
    func counting() throws {
        let odd = SafariContentBlockerRule(
            trigger: .init(
                urlFilter: #"^a\.b/"é"# + "\t\u{1}", urlFilterIsCaseSensitive: false, unlessDomain: ["*a.test", "*bücher.test"],
                resourceType: ["script"], loadType: [], loadContext: ["top-frame"]
            ),
            action: .init(type: .cssDisplayNone, selector: #"a[href="/x"] > 日本"#)
        )
        let all = [odd, .inertSentinel, .pausingMovedBlocks(of: .ads, on: ["a.test"])]
            + (try ContentBlockerSlot.allCases.flatMap { try Self.rules($0, in: Self.compile(bytes: 100_000)) })
        for rule in all { #expect(try CompiledSlotPayload.encoded([rule]).count == rule.byteCount + 1) }
    }

    @Test("No blocker gets larger than allowed, and what does not fit goes to the others without a loss")
    func spreading() throws {
        let whole = Self.compile(bytes: 100_000), spread = Self.compile()
        #expect(try #require(whole.payloads[.ads]).jsonData.count > 20_000)
        #expect(spread.payloads.values.allSatisfy { $0.jsonData.count <= 20_000 && $0.overflowCount == 0 })
        func blocked(_ output: CompilationOutput) throws -> [String] {
            try ContentBlockerSlot.allCases.flatMap { try Self.rules($0, in: output) }.filter { $0.action.type == .block && $0 != .inertSentinel }
                .map(\.trigger.urlFilter).sorted()
        }
        #expect(try blocked(spread) == blocked(whole))
        // Without room anywhere the last blocks are dropped and counted, never an exception.
        let full = Self.compile(bytes: 6_000)
        #expect(full.payloads.values.allSatisfy { $0.jsonData.count <= 6_000 })
        #expect(full.report.skippedRuleCounts[.slotRuleLimitExceeded] != nil)
        #expect(try Self.rules(.ads, in: full).contains { $0.action.type == .ignorePreviousRules })
    }

    @Test("Where ads are not blocked, neither are those that another blocker holds, and that blocker's own rules stay")
    func movedBlocksFollowTheirPart() throws {
        let output = Self.compile(paused: .everywhere(["paused.test"]).merging([.ads: ["paused.test", "shop.test"]]) { $1 })
        let holders = try [ContentBlockerSlot.privacy, .security, .custom].map { try Self.rules($0, in: output) }
            .filter { $0.contains { $0.trigger.urlFilter.contains("ad-") && $0.action.type == .block } }
        #expect(!holders.isEmpty)
        for rules in holders {
            let pause = try #require(rules.firstIndex { $0.trigger.ifDomain?.contains("*shop.test") == true })
            let last = try #require(rules.lastIndex { $0.trigger.urlFilter.contains("ad-") && $0.action.type == .block })
            #expect(last < pause)
            if let own = rules.firstIndex(where: { $0.trigger.urlFilter.contains("spy") }) { #expect(pause < own) }
        }
    }
}
