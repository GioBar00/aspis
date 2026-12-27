// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
import Testing

@Suite("Licence texts")
struct LicenceTextTests {
    private static func file(_ path: String) throws -> String {
        try String(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../\(path)"), encoding: .utf8)
    }

    private static func words(_ text: String) -> [Substring] {
        text.split(whereSeparator: \.isWhitespace).filter { !$0.allSatisfy { "=-".contains($0) } }
    }

    @Test("Not a word of a licence is changed or missing", arguments: ["Aspis/LICENSE.txt", "Aspis/Sparkle-LICENSE.txt"])
    func words(path: String) throws {
        let text = try Self.file(path)
        #expect(Self.words(LicenceText.licence(text).map(\.text).joined(separator: " ")) == Self.words(text))
    }

    @Test("The GPL keeps its titles, its points and the line breaks of its examples")
    func parts() throws {
        let paragraphs = LicenceText.licence(try Self.file("Aspis/LICENSE.txt"))
        #expect(paragraphs.first == .init(kind: .title, text: "GNU GENERAL PUBLIC LICENSE\nVersion 3, 29 June 2007"))
        let headings = paragraphs.filter { $0.kind == .heading }.map(\.text)
        #expect(headings.count == 4 + 18) // The sections go from 0 to 17.
        #expect(headings.contains("How to Apply These Terms to Your New Programs"))
        #expect(paragraphs.count { $0.kind == .item } == 15)
        let examples = paragraphs.filter { $0.kind == .example }
        #expect(examples.count == 5)
        #expect(examples.first?.text.hasSuffix("\nCopyright (C) <year>  <name of author>") == true)
    }

    @Test("Our notice comes with every additional term, and without the summary for readers of the repository")
    func notice() throws {
        let paragraphs = LicenceText.notice(try Self.file("COPYRIGHT.md"))
        #expect(paragraphs.contains { $0.text.hasSuffix("\nCopyright © 2026 Giovanni Barbiero") })
        for number in 1...4 { #expect(paragraphs.contains { $0.text.hasPrefix("\(number). **") }) }
        #expect(paragraphs.contains { $0.kind == .item && $0.text.hasPrefix("• your app is free of charge") })
        #expect(!paragraphs.contains { $0.text.contains("summary") })
    }
}
