// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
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

    @Test("Pages get their title, and the space at their end, from PageParts.swift")
    func pages() throws {
        // The Mac's settings and help are windows of their own, without a tab bar.
        let own = try Self.lines(in: "Aspis", ["swift"]) { $0.hasSuffix("/PageParts.swift") || $0.hasSuffix("/SettingsWindow.swift") }
            .filter { $0.contains(/navigationTitle\(|navigationBarTitleDisplayMode/) }
        #expect(own.isEmpty, "Use pageTitle or subpageTitle")
    }

    @Test("Corners in Safari come from variables")
    func webCorners() throws {
        let own = try Self.lines(in: "WebExtension", ["css", "js"]) { $0.contains("/snapshot/") }.filter { line in
            line.matches(of: /border-radius: *([^;]+)/).contains { !$0.1.contains(/^(var\(--radius-|0$|50%$)/) }
        }
        #expect(own.isEmpty, "Use --radius-…")
    }

    @Test("The themes have the same colours in the app and in Safari", arguments: AppTheme.allCases)
    func themes(theme: AppTheme) throws {
        struct ColorSet: Decodable {
            struct Entry: Decodable {
                struct Color: Decodable { let components: [String: String] }
                struct Appearance: Decodable { let value: String }
                let color: Color
                let appearances: [Appearance]?
            }
            let colors: [Entry]

            /// As in CSS. Without more contrast, which only the app has.
            func hex(isDark: Bool) -> String? {
                let entry = colors.first { ($0.appearances ?? []).map(\.value) == (isDark ? ["dark"] : []) }
                return entry.map { entry in "#" + ["red", "green", "blue"].map { entry.color.components[$0]?.dropFirst(2) ?? "" }.joined() }
            }
        }
        let root = LocalizationTests.root
        let file = root.appending(path: "Aspis/Assets.xcassets/Theme-\(theme.rawValue.capitalized).colorset/Contents.json")
        let set = try JSONDecoder().decode(ColorSet.self, from: Data(contentsOf: file))
        let color = try "light-dark(\(#require(set.hex(isDark: false))), \(#require(set.hex(isDark: true))))"

        let popup = try String(contentsOf: root.appending(path: "WebExtension/popup.css"), encoding: .utf8)
        let picker = try String(contentsOf: root.appending(path: "WebExtension/picker.js"), encoding: .utf8)
        #expect(popup.contains(theme == .teal ? "  --accent: \(color);" : "[data-theme=\"\(theme.rawValue)\"] { --accent: \(color); }"))
        #expect(picker.contains("\(theme.rawValue): \"\(color)\""))
        let badge = try String(contentsOf: root.appending(path: "WebExtension/background/sync.js"), encoding: .utf8)
        #expect(try badge.contains("\(theme.rawValue): \"\(#require(set.hex(isDark: false)))\""))
    }
}
