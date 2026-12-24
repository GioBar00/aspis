// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import AspisModel
import Foundation
import Testing

/// The Rule Helper and Fix a Website offer example texts in the app's language, and people write in it.
@Suite("Rule Helper in every language")
struct HelperLanguageTests {
    static let catalogue: [String: [String: String]] = {
        let root = (0..<5).reduce(URL(filePath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        guard let data = try? Data(contentsOf: root.appending(path: "Aspis/Localizable.xcstrings")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let strings = json["strings"] as? [String: [String: Any]] else { return [:] }
        return strings.mapValues { entry in
            (entry["localizations"] as? [String: [String: Any]] ?? [:]).compactMapValues {
                ($0["stringUnit"] as? [String: String])?["value"]
            }
        }
    }()

    static let languages = ["de", "en", "en-US", "es", "fr", "it", "ja", "pt-BR"]

    @Test("Every example request gives rules of the right kind", arguments: languages)
    func requests(language: String) throws {
        func rules(_ id: String) throws -> [String] {
            let prompt = try #require(Self.catalogue[id]?[language])
            return HeuristicLocalAIEngine().authorRules(for: .init(prompt: prompt, defaultDomain: "news.example.com"))
                .suggestions.map(\.rule)
        }
        #expect(try rules("helper.example.cookies").contains { $0.contains("cookie") })
        #expect(try rules("helper.example.sponsored").contains { $0.contains("has-text") })
        #expect(try rules("helper.example.newsletter").contains { $0.contains("newsletter") })
        #expect(try rules("helper.example.scroll").contains("news.example.com##+js(preserve-scrolling)"))
        // Nothing that is offered as an example may allow ads.
        for id in ["cookies", "sponsored", "newsletter", "scroll"] {
            #expect(try !rules("helper.example.\(id)").contains { $0.hasPrefix("@@") }, "\(id)")
        }
    }

    @Test("Every example problem is recognised as in English", arguments: languages)
    func problems(language: String) throws {
        for example in ["payment", "login", "scroll", "video"] {
            func exceptions(_ language: String) throws -> [String] {
                let symptom = try #require(Self.catalogue["breakage.example.\(example)"]?[language])
                return HeuristicLocalAIEngine().diagnoseBreakage(.init(domain: "shop.example.com", symptom: symptom))
                    .suggestedExceptions.map(\.rule)
            }
            #expect(try exceptions(language) == exceptions("en"), "\(example)")
        }
    }

    @Test("Blocking and allowing are told apart in every language", arguments: [
        ("Blockiere ads.example.org", false), ("Erlaube ads.example.org", true), ("ads.example.org nicht mehr blockieren", true),
        ("Bloque ads.example.org", false), ("Autorise ads.example.org", true), ("Ne bloque pas ads.example.org", true),
        ("Bloquea ads.example.org", false), ("Permite ads.example.org", true), ("No bloquees ads.example.org", true),
        ("Bloqueie ads.example.org", false), ("Permita ads.example.org", true), ("Não bloqueie ads.example.org", true),
        ("Blocca ads.example.org", false), ("Consenti ads.example.org", true), ("Non bloccare ads.example.org", true),
        ("ads.example.org をブロック", false), ("ads.example.org を許可", true), ("ads.example.org をブロックしない", true),
        ("Block ads.example.org", false), ("Allow ads.example.org", true), ("Don't block ads.example.org", true),
    ])
    func blockOrAllow(prompt: String, allows: Bool) {
        let rules = HeuristicLocalAIEngine().authorRules(for: .init(prompt: prompt)).suggestions.map(\.rule)
        #expect(!rules.isEmpty)
        #expect(rules.allSatisfy { $0.hasPrefix("@@") == allows })
    }
}
