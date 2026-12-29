// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Lists against ads on websites in one language, or a few close ones. The other lists hardly know those websites.
///
/// None is on by default. `AspisConfiguration.addLists(forLanguages:)` turns on those for the languages of the device.
public enum LanguageLists {
    public static let all: [BuiltInFilterList] = [
        list("adguard-chinese", "AdGuard — Chinese", at: .adGuardRegistry(224), languages: ["zh"]),
        list("adguard-dutch", "AdGuard — Dutch", at: .adGuardRegistry(8), languages: ["nl"]),
        list("adguard-french", "AdGuard — French", at: .adGuardRegistry(16), languages: ["fr"]),
        list("adguard-german", "AdGuard — German", at: .adGuardRegistry(6), languages: ["de"]),
        list("adguard-italian", "AdGuard — Italian", at: .adGuardRegistry(26), languages: ["it"]),
        list("adguard-japanese", "AdGuard — Japanese", at: .adGuardRegistry(7), languages: ["ja"]),
        list("adguard-polish", "AdGuard — Polish", at: .adGuardRegistry(27), languages: ["pl"]),
        list("adguard-russian", "AdGuard — Russian", at: .adGuardRegistry(1), languages: ["ru"]),
        list("adguard-spanish-portuguese", "AdGuard — Spanish and Portuguese", at: .adGuardRegistry(9), languages: ["es", "pt"]),
        list("adguard-turkish", "AdGuard — Turkish", at: .adGuardRegistry(13), languages: ["tr"]),
        list("adguard-ukrainian", "AdGuard — Ukrainian", at: .adGuardRegistry(23), languages: ["uk"]),

        list("abpindo", "ABPindo", at: .adGuardRegistry(102), languages: ["id", "ms"],
             credit: .init(homepage: "https://github.com/ABPindo/indonesianadblockrules", licence: "https://github.com/ABPindo/indonesianadblockrules/blob/master/LICENSE")),
        list("abpvn", "ABPVN List", at: .adGuardRegistry(214), languages: ["vi"],
             credit: .init(homepage: "https://abpvn.com/", licence: "https://github.com/abpvn/abpvn/blob/master/LICENSE")),
        list("adblockid", "AdBlockID", at: .adGuardRegistry(120), languages: ["id", "ms"],
             credit: .init(homepage: "https://github.com/realodix/AdBlockID", licence: "https://github.com/realodix/AdBlockID/blob/main/LICENSE")),
        list("albanian", "Adblock List for Albania and Kosovo", at: .jsDelivr("gh/AnXh3L0/blocklist@master/albanian-easylist-addition/Albania.txt"), languages: ["sq"],
             credit: .init(homepage: "https://github.com/AnXh3L0/blocklist", licence: "https://unlicense.org/")),
        list("bulgarian", "Bulgarian List", at: .adGuardRegistry(103), languages: ["bg"],
             credit: .init(homepage: "https://stanev.org/abp")),
        list("dandelion-nordic", "Dandelion Sprout's Nordic Filters", at: .adGuardRegistry(249), languages: ["no", "da", "fo", "is"],
             credit: .init(homepage: "https://github.com/DandelionSprout/adfilt", licence: "https://github.com/DandelionSprout/adfilt/blob/master/LICENSE.md")),
        list("dandelion-serbo-croatian", "Dandelion Sprout's Serbo-Croatian Filters", at: .adGuardRegistry(252), languages: ["sr", "hr", "bs", "cnr"],
             credit: .init(homepage: "https://github.com/DandelionSprout/adfilt", licence: "https://github.com/DandelionSprout/adfilt/blob/master/LICENSE.md")),
        list("easylist-czech-slovak", "EasyList Czech and Slovak", at: .adGuardRegistry(105), languages: ["cs", "sk"],
             credit: .init(homepage: "https://github.com/tomasko126/easylistczechandslovak", licence: "https://creativecommons.org/licenses/by-sa/4.0/")),
        list("easylist-hebrew", "EasyList Hebrew", at: .adGuardRegistry(108), languages: ["he"],
             credit: .init(homepage: "https://github.com/easylist/EasyListHebrew", licence: "https://easylist.to/pages/licence.html")),
        list("easylist-lithuania", "EasyList Lithuania", at: .adGuardRegistry(110), languages: ["lt"],
             credit: .init(homepage: "https://github.com/EasyList-Lithuania/easylist_lithuania", licence: "https://www.gnu.org/licenses/gpl-3.0.html")),
        list("easylist-thailand", "EasyList Thailand", at: .adGuardRegistry(202), languages: ["th"],
             credit: .init(homepage: "https://github.com/easylist-thailand/easylist-thailand", licence: "https://github.com/easylist-thailand/easylist-thailand/blob/master/LICENSE")),
        list("estonian", "Estonian List", at: .adGuardRegistry(218), languages: ["et"],
             credit: .init(homepage: "https://github.com/sander85/uBO-et", licence: "https://creativecommons.org/publicdomain/zero/1.0/")),
        list("finnish", "Adblock List for Finland", at: .adGuardRegistry(233), languages: ["fi"],
             credit: .init(homepage: "https://github.com/finnish-easylist-addition/finnish-easylist-addition", licence: "https://unlicense.org/")),
        list("frellwit-swedish", "Frellwit's Swedish Filter", at: .adGuardRegistry(243), languages: ["sv"],
             credit: .init(homepage: "https://github.com/lassekongo83/Frellwits-filter-lists", licence: "https://github.com/lassekongo83/Frellwits-filter-lists/blob/master/LICENSE")),
        list("greek", "Greek AdBlock Filter", at: .adGuardRegistry(121), languages: ["el"],
             credit: .init(homepage: "https://github.com/kargig/greek-adblockplus-filter", licence: "https://creativecommons.org/licenses/by-sa/4.0/")),
        list("hungarian", "Hufilter", at: .adGuardRegistry(203), languages: ["hu"],
             credit: .init(homepage: "https://hufilter.hu", licence: "https://creativecommons.org/licenses/by/4.0/")),
        list("icelandic", "Icelandic ABP List", at: .adGuardRegistry(119), languages: ["is"],
             credit: .init(homepage: "https://adblock.gardar.net")),
        list("indian", "IndianList", at: .adGuardRegistry(253), languages: ["as", "bn", "gu", "hi", "kn", "mai", "ml", "mr", "ne", "or", "pa", "si", "ta", "te"],
             credit: .init(homepage: "https://github.com/mediumkreation/IndianList", licence: "https://easylist.to/pages/licence.html")),
        list("korean", "List-KR and Others", at: .jsDelivr("npm/@filteringdev/filterslists-ko@latest/dist/filterslist-uBlockOrigin-classic.txt"), languages: ["ko"],
             credit: .init(homepage: "https://github.com/FilteringDev/filterslists-KO", licence: "https://github.com/FilteringDev/filterslists-KO/blob/master/LICENSE")),
        list("latvian", "Latvian List", at: .adGuardRegistry(111), languages: ["lv"],
             credit: .init(homepage: "https://github.com/Latvian-List/adblock-latvian", licence: "https://creativecommons.org/licenses/by-sa/4.0/")),
        list("liste-ar", "Liste AR", at: .adGuardRegistry(112), languages: ["ar"],
             credit: .init(homepage: "https://github.com/easylist/listear", licence: "https://creativecommons.org/licenses/by-sa/3.0/")),
        list("macedonian", "Macedonian adBlock Filters", at: .adGuardRegistry(254), languages: ["mk"],
             credit: .init(homepage: "https://github.com/DeepSpaceHarbor/Macedonian-adBlock-Filters", licence: "https://github.com/DeepSpaceHarbor/Macedonian-adBlock-Filters/blob/master/LICENSE")),
        list("persian", "Persian Blocker", at: .adGuardRegistry(235), languages: ["fa", "ps", "tg"],
             credit: .init(homepage: "https://github.com/MasterKia/PersianBlocker", licence: "https://github.com/MasterKia/PersianBlocker/blob/main/LICENSE")),
        list("raajje", "Raajje AdList", at: .jsDelivr("gh/lonum1rus/Raajje-AdList@master/filter.txt"), languages: ["dv"],
             credit: .init(homepage: "https://github.com/lonum1rus/Raajje-AdList", licence: "https://creativecommons.org/licenses/by-nc/4.0/")),
        list("road-block", "ROad-Block Light", at: .adGuardRegistry(236), languages: ["ro"],
             credit: .init(homepage: "https://github.com/tcptomato/ROad-Block", licence: "https://github.com/tcptomato/ROad-Block/blob/master/LICENSE")),
        list("slovenian", "Slovenian List", at: .jsDelivr("gh/betterwebleon/slovenian-list@master/filters.txt"), languages: ["sl"],
             credit: .init(homepage: "https://github.com/betterwebleon/slovenian-list", licence: "https://unlicense.org/")),
    ]

    static let languages = all.reduce(into: Set<String>()) { $0.formUnion($1.languages) }

    static func ids(for languages: Set<String>) -> Set<String> {
        Set(all.filter { !$0.languages.isDisjoint(with: languages) }.map(\.id))
    }

    /// The code the lists use for the language of `identifier`. Norwegian has one for each way to write it.
    static func code(of identifier: String) -> String? {
        let code = Locale.Language(identifier: identifier).languageCode?.identifier
        return code == "nb" || code == "nn" ? "no" : code
    }

    private static func list(_ id: String, _ name: String, at url: URL, languages: Set<String>, credit: BuiltInFilterList.Credit? = nil) -> BuiltInFilterList {
        let localized = languages.map { Locale.current.localizedString(forLanguageCode: $0) ?? $0 }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .formatted(.list(type: .and))
        return BuiltInFilterList(
            id: id,
            name: name,
            description: String(localized: "list.language", defaultValue: "Ads on websites in \(localized).", bundle: .module),
            slot: .ads,
            urls: [url],
            defaultRefreshIntervalHours: 120,
            defaultEnabled: false,
            languages: languages,
            credit: credit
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
        Set(identifiers.compactMap(LanguageLists.code))
            .intersection(LanguageLists.languages)
            .subtracting(knownLanguages)
    }

    /// Switches all lists of a category, for ads also those of the known languages.
    mutating func set(_ category: ProtectionCategory, isOn: Bool) {
        category.set(enabled: isOn, in: &enabledListIDs)
        if isOn, category == .ads { enabledListIDs.formUnion(LanguageLists.ids(for: knownLanguages)) }
    }
}
