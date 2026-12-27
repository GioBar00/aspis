// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation
import Testing

/// Every text has an ID in a catalogue, and the same places for values in every language.
@Suite("Translations")
struct LocalizationTests {
    static let languages: Set = ["de", "en", "en-US", "es", "fr", "it", "ja", "pt-BR"]
    static let root = (0..<6).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }
    static let appCatalogue = "Aspis/Localizable.xcstrings"
    /// Of the pages that the App Store version for iPhone does not have.
    static let shieldCatalogue = "Aspis/Features/DNSShield/DNSShield.xcstrings"
    static let packageCatalogue = "Packages/AspisCore/Sources/AspisCore/Localizable.xcstrings"

    /// ID → language → its forms (one, or one for each plural).
    static func texts(_ path: String) throws -> [String: [String: [String: String]]] {
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: root.appending(path: path))) as? [String: Any]
        let strings = try #require(json?["strings"] as? [String: [String: Any]])
        return strings.mapValues { entry in
            (entry["localizations"] as? [String: [String: Any]] ?? [:]).mapValues { localization in
                func value(_ unit: Any?) -> String { ((unit as? [String: Any])?["stringUnit"] as? [String: String])?["value"] ?? "" }
                if let set = localization["stringSet"] as? [String: Any], let values = set["values"] as? [String] {
                    return Dictionary(uniqueKeysWithValues: values.enumerated().map { ("\($0.offset)", $0.element) })
                }
                guard let plural = (localization["variations"] as? [String: Any])?["plural"] as? [String: Any] else {
                    return ["": value(localization)]
                }
                return plural.mapValues(value)
            }
        }
    }

    static func sources(in folder: String) throws -> String {
        let files = FileManager.default.enumerator(at: root.appending(path: folder), includingPropertiesForKeys: nil)
        return try (files?.allObjects as? [URL] ?? [])
            .filter { $0.pathExtension == "swift" }
            .map { try String(contentsOf: $0, encoding: .utf8) }
            .joined(separator: "\n")
    }

    /// "%2$@ %1$@" and "%@ %@" both ask for two objects.
    static func values(in text: String) -> [String] {
        text.matches(of: /%(?:\d+\$)?(@|lld)|\$\{[a-zA-Z]+\}/).map { $0.1.map(String.init) ?? String($0.0) }
    }

    static let catalogues = [
        appCatalogue, shieldCatalogue, packageCatalogue, "Aspis/AppShortcuts.xcstrings",
        "Extensions/BlockerAds/InfoPlist.xcstrings", "Extensions/BlockerPrivacy/InfoPlist.xcstrings",
        "Extensions/BlockerSecurity/InfoPlist.xcstrings", "Extensions/BlockerAnnoyances/InfoPlist.xcstrings",
        "Extensions/BlockerCustom/InfoPlist.xcstrings", "Extensions/WebExtension/InfoPlist.xcstrings",
        "Extensions/DNSProxy/InfoPlist.xcstrings",
    ]

    /// British spellings, which "en" has, and their American ones, which "en-US" has. A new text may need another pair here.
    static let americanSpellings = [
        "Colour": "Color", "colour": "color", "Licence": "License", "Cancelled": "Canceled", "labelled": "labeled",
    ]

    @Test("The two kinds of English differ only in spelling", arguments: catalogues)
    func american(catalogue: String) throws {
        for (id, translations) in try Self.texts(catalogue) {
            let expected = translations["en"]?.mapValues { text in
                Self.americanSpellings.reduce(text) { $0.replacing($1.key, with: $1.value) }
            }
            #expect(translations["en-US"] == expected, "\(id)")
            for text in translations["en-US"]?.values ?? [:].values {
                #expect(!text.contains(/(?i)colour|favour|behaviour|centre|licence|grey|celled\b|labelled|(?:organ|recogn|synchron|custom)is/), "\(id)")
            }
        }
    }

    @Test("Every catalogue has every language, with the same values", arguments: catalogues)
    func everyLanguage(catalogue: String) throws {
        let texts = try Self.texts(catalogue)
        #expect(!texts.isEmpty)
        for (id, translations) in texts {
            #expect(Set(translations.keys) == Self.languages, "\(id)")
            let english = try #require(translations["en"])
            let expected = Self.values(in: english["other"] ?? english.values.first ?? "").sorted()
            for (language, forms) in translations {
                for (form, text) in forms {
                    #expect(!text.isEmpty, "\(id) in \(language)")
                    // "Every hour" needs no number, and neither does any other text for exactly one.
                    if form == "one", Self.values(in: text).isEmpty { continue }
                    #expect(Self.values(in: text).sorted() == expected, "\(id) in \(language)")
                }
                // A language with another word order must number its values, or they are swapped.
                if expected.count > 1, !catalogue.hasSuffix("InfoPlist.xcstrings") {
                    #expect(forms.values.allSatisfy { $0.contains("%1$") && $0.contains("%2$") }, "\(id) in \(language)")
                }
                let plurals: Set<String> = language == "ja" ? ["other"] : ["one", "other"]
                if english.keys.contains("other") { #expect(Set(forms.keys) == plurals, "\(id) in \(language)") }
            }
        }
    }

    @Test("The package's code and its catalogue have the same texts")
    func packageTexts() throws {
        let catalogue = try Self.texts(Self.packageCatalogue)
        let code = try Self.sources(in: "Packages/AspisCore/Sources")
        var used: Set<String> = []
        for match in code.matches(of: #/String\(localized: "([a-z0-9_.]+)", defaultValue: "((?:[^"\\]|\\\([^()]*(?:\([^()]*\))?[^()]*\))*)", bundle: \.module\)/#) {
            let id = String(match.1)
            used.insert(id)
            let english = try #require(catalogue[id]?["en"]?[""], "\(id) is not in the catalogue")
            let withoutValues = english.replacing(/%(?:\d+\$)?(?:@|lld)/, with: "%")
            #expect(String(match.2).replacing(#/\\\([^()]*(?:\([^()]*\))?[^()]*\)/#, with: "%") == withoutValues, "\(id)")
        }
        #expect(used == Set(catalogue.keys))
        #expect(code.matches(of: #/String\(localized:/#).count == code.matches(of: #/String\(localized: "[a-z0-9_.]+", defaultValue: /#).count)
    }

    @Test("The app uses every text of its catalogues, and no other", arguments: [appCatalogue, shieldCatalogue])
    func appTexts(catalogue: String) throws {
        let code = try Self.sources(in: "Aspis")
        for id in try Self.texts(catalogue).keys where !id.contains(" ") {
            let words = id.split { $0 == "." || $0 == "_" }
            let symbol = words[0] + words.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
            let isUsed = try code.contains("\"\(id)\"") || code.contains(Regex("\\.\(symbol)\\b"))
            #expect(isUsed, "\(id) is not used")
        }
        let raw = code.matches(of: /(?:Text|Button|Label|Toggle|Section|Picker|LabeledContent|navigationTitle)\("[A-Z][^"]*"/)
        #expect(raw.map { String($0.0) } == [], "Give these texts an ID")
    }

    @Test("Xcode builds every language, and the package finds its translations")
    func languagesAreBuilt() throws {
        let project = try String(contentsOf: Self.root.appending(path: "Aspis.xcodeproj/project.pbxproj"), encoding: .utf8)
        let regions = try #require(project.firstMatch(of: /knownRegions = \(([^)]*)\)/)).1
        for language in Self.languages { #expect(regions.contains("\(language),") || regions.contains("\"\(language)\",")) }
    }
}
