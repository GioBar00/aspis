// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// AdGuard's lists against ads on websites in one language. The other lists hardly know those websites.
///
/// None is on by default. `AspisConfiguration.addLists(forLanguages:)` turns on those for the languages of the device.
public enum LanguageLists {
    /// In the order of the languages' codes. The numbers are AdGuard's.
    public static let all: [BuiltInFilterList] = [
        list("chinese", number: 224, name: "Chinese", languages: ["zh"]),
        list("dutch", number: 8, name: "Dutch", languages: ["nl"]),
        list("french", number: 16, name: "French", languages: ["fr"]),
        list("german", number: 6, name: "German", languages: ["de"]),
        list("italian", number: 26, name: "Italian", languages: ["it"]),
        list("japanese", number: 7, name: "Japanese", languages: ["ja"]),
        list("polish", number: 27, name: "Polish", languages: ["pl"]),
        list("russian", number: 1, name: "Russian", languages: ["ru"]),
        list("spanish-portuguese", number: 9, name: "Spanish and Portuguese", languages: ["es", "pt"]),
        list("turkish", number: 13, name: "Turkish", languages: ["tr"]),
        list("ukrainian", number: 23, name: "Ukrainian", languages: ["uk"]),
    ]

    static let languages = all.reduce(into: Set<String>()) { $0.formUnion($1.languages) }

    static func ids(for languages: Set<String>) -> Set<String> {
        Set(all.filter { !$0.languages.isDisjoint(with: languages) }.map(\.id))
    }

    private static func list(_ id: String, number: Int, name: String, languages: Set<String>) -> BuiltInFilterList {
        let localized = languages.sorted().map { Locale.current.localizedString(forLanguageCode: $0) ?? $0 }.formatted(.list(type: .and))
        return BuiltInFilterList(
            id: "adguard-\(id)",
            name: "AdGuard — \(name)",
            description: String(localized: "list.language", defaultValue: "Ads on websites in \(localized).", bundle: .module),
            slot: .ads,
            urls: [URL(string: "https://cdn.jsdelivr.net/gh/AdguardTeam/FiltersRegistry@master/platforms/extension/ublock/filters/\(number).txt")!],
            defaultRefreshIntervalHours: 120,
            defaultEnabled: false,
            languages: languages
        )
    }
}

public extension AspisConfiguration {
    /// Turns on the lists for the languages someone uses, each language once, so a list turned off stays off.
    /// - Parameter identifiers: As in `Locale.preferredLanguages`.
    mutating func addLists(forLanguages identifiers: [String]) {
        let new = newLanguages(in: identifiers)
        knownLanguages.formUnion(new)
        if ProtectionCategory.ads.state(in: enabledListIDs) == .on { enabledListIDs.formUnion(LanguageLists.ids(for: new)) }
    }

    /// The languages with a list that Aspis has not seen here before.
    func newLanguages(in identifiers: [String]) -> Set<String> {
        Set(identifiers.compactMap { Locale.Language(identifier: $0).languageCode?.identifier })
            .intersection(LanguageLists.languages)
            .subtracting(knownLanguages)
    }

    /// Switches all lists of a category, for ads also those of the known languages.
    mutating func set(_ category: ProtectionCategory, isOn: Bool) {
        category.set(enabled: isOn, in: &enabledListIDs)
        if isOn, category == .ads { enabledListIDs.formUnion(LanguageLists.ids(for: knownLanguages)) }
    }
}
