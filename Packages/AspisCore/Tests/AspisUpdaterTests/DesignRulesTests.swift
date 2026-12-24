// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
import Testing

/// The measures of the design, as far as a test can see them in the source: a number that has a name in `Design.swift`, or in
/// the web extension's variables, must not stand anywhere else.
@Suite("Design rules")
struct DesignRulesTests {
    /// Each line as "file:line: text", without comments.
    static func lines(in folder: String, _ extensions: Set<String>, except: (String) -> Bool = { _ in false }) throws -> [String] {
        let root = LocalizationTests.root.appending(path: folder)
        let files = (FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
            .filter { extensions.contains($0.pathExtension) && !except($0.path) }
        try #require(!files.isEmpty)
        return try files.flatMap { file in
            try String(contentsOf: file, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false).enumerated().map {
                "\(file.lastPathComponent):\($0.offset + 1): \($0.element.prefix(upTo: $0.element.firstRange(of: "//")?.lowerBound ?? $0.element.endIndex))"
            }
        }
    }

    /// The app's views. The moving shield is a drawing, with measures of its own.
    static func views() throws -> [String] {
        try lines(in: "Aspis", ["swift"]) { $0.hasSuffix("/Design.swift") || $0.contains("/Home/Shield/") }
    }

    @Test("Corners come from Design.swift")
    func corners() throws {
        let own = try Self.views().filter { $0.contains(/cornerRadius|cornerRadii|RoundedRectangle\(|UnevenRoundedRectangle|ConcentricRectangle/) }
        #expect(own.isEmpty, "Use .card, .floating, .rowMark or .ring(around:distance:)")
    }

    @Test("Distances come from Design.swift")
    func distances() throws {
        let own = try Self.views().filter { line in
            line.matches(of: /(?:spacing|minLength): -?(\d+)|padding\([^)]*?\b(\d+)/).contains { (Int($0.1 ?? $0.2 ?? "") ?? 0) >= 4 }
        }
        #expect(own.isEmpty, "Use Space")
    }

    @Test("Colours with a meaning and the main button come from Design.swift")
    func colours() throws {
        let own = try Self.views().filter {
            $0.contains(/[ (:]\.(?:red|orange|yellow|green|blue|purple|pink|mint|cyan|brown)\b|Color\.(?:red|orange|yellow|green|blue|accentColor)/)
                || $0.contains(/borderedProminent|glassProminent/)
        }
        #expect(own.isEmpty, "Use .good, .warning, .bad, .tint or .primaryButton()")
    }

    @Test("Corners in Safari come from variables")
    func webCorners() throws {
        let own = try Self.lines(in: "WebExtension", ["css", "js"]) { $0.contains("/snapshot/") }.filter { line in
            line.matches(of: /border-radius: *([^;]+)/).contains { !$0.1.contains(/^(var\(--radius-|0$|50%$)/) }
        }
        #expect(own.isEmpty, "Use --radius-…")
    }
}
