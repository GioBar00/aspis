// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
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

    private static func compile(bytes: Int = 20_000, _ exemptions: WebsiteExemptions = .init()) -> CompilationOutput {
        SafariRuleCompiler(maxBytesPerSlot: bytes).compile(parsedLists: lists, exemptions: exemptions)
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
        let output = Self.compile(.init(paused: ["paused.test"], exceptions: [WebsiteException(website: "shop.test", parts: [.ads])]))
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

    @Test("Exchanging the paused websites in the files gives the same bytes as compiling them anew", arguments: [20_000, 100_000])
    func exchangingPauses(bytes: Int) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "sizes-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let steps: [WebsiteExemptions] = [
            .init(), .init(paused: ["one.test"]), .init(paused: ["one.test", "two.test"], exceptions: [WebsiteException(website: "shop.test", parts: [.ads])]),
            .init(exceptions: [WebsiteException(website: "shop.test", parts: [.trackers, .ownRules])]), .init(),
        ]
        for slot in ContentBlockerSlot.allCases {
            let url = folder.appending(path: slot.compiledFileName)
            try #require(Self.compile(bytes: bytes).payloads[slot]).jsonData.write(to: url)
            for (old, new) in zip(steps, steps.dropFirst()) {
                let before = try Data(contentsOf: url)
                let hash = try CompiledSlotFile(url: url, slot: slot).exchangePauses(from: old, to: new)
                let compiled = try #require(Self.compile(bytes: bytes, new).payloads[slot])
                #expect(try Data(contentsOf: url) == compiled.jsonData, "\(slot)")
                #expect(hash == (before == compiled.jsonData ? nil : compiled.sha256))
            }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == ContentBlockerSlot.allCases.count)
    }

    @Test("A file that is missing, cut off or from other settings is not touched")
    func unexpectedFiles() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "slot-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let file = CompiledSlotFile(url: url, slot: .ads)
        let old = WebsiteExemptions(paused: ["one.test"]), new = WebsiteExemptions(paused: ["two.test"])
        #expect(throws: CompiledSlotFile.Unexpected.self) { try file.exchangePauses(from: old, to: new) }
        for text in ["", "[{\"action\"", #"[{"action":{"type":"block"},"trigger":{"url-filter":"x"}}]"#] {
            try Data(text.utf8).write(to: url)
            #expect(throws: CompiledSlotFile.Unexpected.self) { try file.exchangePauses(from: old, to: new) }
            #expect(try String(contentsOf: url, encoding: .utf8) == text)
        }
    }
}
