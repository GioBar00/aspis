// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import AspisEngine
import Foundation
import Testing

@Suite("Safari's rules as text")
struct SafariRuleTextTests {
    @Test("Safari's version is whole, one text for each rule, and its pieces are the text again")
    func json() throws {
        let rules = (1...60).map { "||ads\($0).example^" }.joined(separator: "\n") + "\nexample.com##a[href=\"x\\\"y: 1\"]"
        let compiled = SafariRuleCompiler().compile(parsedLists: [FilterParser().parse(rules, listID: "test", slot: .custom)])
        let payload = try #require(compiled.payloads[.custom])
        let texts = SafariRuleText.rules(in: payload.jsonData)
        #expect(texts.count == payload.ruleCount && texts.count > 1)
        for text in texts { #expect(SafariRuleText.pieces(of: text).map(\.text).joined() == text) }
        let pieces = SafariRuleText.pieces(of: "{\n  \"type\" : \"block\",\n  \"n\" : 3\n}")
        #expect(pieces.filter { $0.kind == .key }.map(\.text) == ["\"type\"", "\"n\""])
        #expect(pieces.filter { $0.kind == .value }.map(\.text) == ["\"block\"", "3"])
        #expect(SafariRuleText.rules(in: Data()).isEmpty)
    }
}
