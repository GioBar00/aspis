// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import AspisEngine
import Foundation
import Testing

@Suite("Changing the paused websites in the files of the blockers")
struct CompiledSlotFileTests {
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
        SafariRuleCompiler(maxBytesPerSlot: bytes).compile(parsedLists: lists, paused: exemptions.bySlot)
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
