// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import Foundation
import Testing

@Suite("Lists for languages")
struct LanguageListTests {
    private func added(_ languages: [String], to configuration: AspisConfiguration = AspisConfiguration()) -> Set<String> {
        var configuration = configuration
        configuration.addLists(forLanguages: languages)
        return configuration.enabledListIDs.intersection(LanguageLists.all.map(\.id))
    }

    @Test("Each language of the device turns on its list, whatever the region or script", arguments: [
        (["it-IT", "en-US"], ["adguard-italian"]),
        (["pt-BR"], ["adguard-spanish-portuguese"]),
        (["es-419", "pt-PT", "de-CH"], ["adguard-spanish-portuguese", "adguard-german"]),
        (["zh-Hant-TW"], ["adguard-chinese"]),
        (["nb-NO", "nn-NO"], ["dandelion-nordic"]),
        (["is-IS"], ["dandelion-nordic", "icelandic"]),
        (["sr-Latn-RS", "id-ID"], ["dandelion-serbo-croatian", "abpindo", "adblockid"]),
        (["en-GB", "eo"], []),
    ])
    func byLanguage(languages: [String], lists: [String]) {
        #expect(added(languages) == Set(lists))
    }

    @Test("The public notices name every list of a single author, with its licence")
    func notices() throws {
        let notices = try String(contentsOf: LocalizationTests.root.appending(path: "THIRD_PARTY_NOTICES.md"), encoding: .utf8)
        for list in FilterListCatalog.all {
            guard let credit = list.credit else { continue }
            #expect(notices.contains("[\(list.name)](\(credit.homepage)) | \(credit.licence == nil ? "None named" : "[")"))
            #expect(notices.contains(credit.licence ?? credit.homepage))
        }
    }

    @Test("A list turned off stays off, and a new language still gets its own")
    func onlyOnce() throws {
        var settings = AspisConfiguration()
        settings.addLists(forLanguages: ["it-IT"])
        settings.enabledListIDs.remove("adguard-italian")
        settings = try JSONDecoder().decode(AspisConfiguration.self, from: JSONEncoder().encode(settings))
        #expect(settings.newLanguages(in: ["it-IT"]).isEmpty)
        #expect(added(["it-IT", "fr-FR"], to: settings) == ["adguard-french"])
    }

    @Test("Without all lists against ads, none is turned on, and turning ads on brings those of the known languages")
    func followsAds() {
        var settings = AspisConfiguration()
        settings.set(.ads, isOn: false)
        settings.addLists(forLanguages: ["it-IT"])
        #expect(!settings.enabledListIDs.contains("adguard-italian"))
        settings.set(.ads, isOn: true)
        #expect(settings.enabledListIDs.contains("adguard-italian"))
        settings.set(.ads, isOn: false)
        #expect(ProtectionCategory.ads.state(in: settings.enabledListIDs) == .off)
    }

    @Test("They count as a default for these languages, so they are no change that a reset would undo")
    func reset() {
        var settings = AspisConfiguration()
        settings.addLists(forLanguages: ["de-DE"])
        #expect(!settings.hasAdvancedChanges)
        #expect(settings.resetting(.advanced).enabledListIDs == settings.enabledListIDs)
        #expect(settings.resetting(.everything).enabledListIDs == settings.enabledListIDs)
        settings.enabledListIDs.insert("adguard-turkish")
        #expect(settings.hasAdvancedChanges)
        #expect(!settings.resetting(.advanced).enabledListIDs.contains("adguard-turkish"))
    }
}
