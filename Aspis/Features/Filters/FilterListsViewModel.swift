// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation
import Observation

/// Every filter list with its switch, and the lists someone added.
@Observable
@MainActor
final class FilterListsViewModel {
    @ObservationIgnored private let services: AppServices
    private var configuration: AspisConfiguration { services.settings.configuration }

    init(_ services: AppServices) { self.services = services }

    struct Group: Identifiable {
        enum ID: Hashable { case slot(ContentBlockerSlot), languages }

        let id: ID
        let title: String
        let systemImage: String
        let lists: [BuiltInFilterList]
    }

    /// The lists for languages are apart, because they are many and most people need one or two.
    let groups: [Group] = ContentBlockerSlot.allCases.map { slot in
        Group(
            id: .slot(slot), title: slot.title, systemImage: slot.systemImage,
            lists: FilterListCatalog.all.filter { $0.slot == slot && $0.languages.isEmpty }
        )
    }.filter { !$0.lists.isEmpty } + [
        Group(id: .languages, title: String(localized: .listsLanguages), systemImage: "character.bubble", lists: LanguageLists.all.sorted {
            $0.description.localizedStandardCompare($1.description) == .orderedAscending // By language: the authors' names say little.
        }),
    ]

    var ownLists: [CustomSubscription] { configuration.customSubscriptions }

    // MARK: - Search

    var search = ""
    var isSearching: Bool { !words.isEmpty }
    private var words: [Substring] { search.split(whereSeparator: \.isWhitespace) }

    /// The lists with every word that was typed, in their name, what they are for, or a language as its speakers call it.
    var found: [BuiltInFilterList] {
        groups.flatMap(\.lists).filter { list in
            let ownNames = list.languages.compactMap { Locale(identifier: $0).localizedString(forLanguageCode: $0) }
            return contains([list.name, list.description] + ownNames)
        }
    }

    var foundOwnLists: [CustomSubscription] { ownLists.filter { contains([$0.name, $0.urlString]) } }

    private func contains(_ texts: [String]) -> Bool {
        words.allSatisfy { word in texts.contains { $0.localizedStandardContains(word) } }
    }

    func enabledCount(in group: Group) -> Int { group.lists.count { configuration.enabledListIDs.contains($0.id) } }

    subscript(isOn list: BuiltInFilterList) -> Bool {
        get { configuration.enabledListIDs.contains(list.id) }
        set {
            services.rules.setLists(isOn: newValue) {
                if newValue { $0.enabledListIDs.insert(list.id) } else { $0.enabledListIDs.remove(list.id) }
            }
        }
    }

    subscript(isOn list: CustomSubscription) -> Bool {
        get { ownLists.first { $0.id == list.id }?.isEnabled ?? false }
        set {
            services.rules.setLists(isOn: newValue) { settings in
                guard let index = settings.customSubscriptions.firstIndex(where: { $0.id == list.id }) else { return }
                settings.customSubscriptions[index].isEnabled = newValue
                if newValue { settings.usesOwnRules = true }
            }
        }
    }

    // MARK: - The state of a list

    /// Without any, the switch for them would do nothing.
    var hasOwnRules: Bool {
        let configuration = services.settings.configuration
        return !configuration.usesOwnRules || !configuration.customRulesText.isEmpty || !configuration.customSubscriptions.isEmpty
    }

    var usesOwnRules: Bool {
        get { services.settings.configuration.usesOwnRules }
        set { services.rules.setLists(isOn: newValue) { $0.usesOwnRules = newValue } }
    }

    enum ListState { case failed(String), updated(Date, size: String), builtIn, notDownloaded }

    func state(of list: BuiltInFilterList) -> ListState { state(of: list.id) ?? (list.bundledFallbackName == nil ? .notDownloaded : .builtIn) }
    func state(of list: CustomSubscription) -> ListState { state(of: list.listID) ?? .notDownloaded }

    private func state(of id: String) -> ListState? {
        guard let state = configuration.listStates[id] else { return nil }
        if let problem = state.lastError { return .failed(problem) }
        guard let updated = state.lastUpdatedAt else { return nil }
        return .updated(updated, size: Int64(state.byteCount).formatted(.byteCount(style: .file)))
    }

    /// Without seconds, which would be wrong a moment later.
    static func text(updated date: Date) -> String {
        date.timeIntervalSinceNow > -60
            ? String(localized: .updateJustNow)
            : String(localized: .listsUpdated(date.formatted(.relative(presentation: .named))))
    }

    // MARK: - Lists of one's own

    /// The list someone is asked about before it is deleted.
    var listToDelete: CustomSubscription?

    subscript(isAskingToDelete list: CustomSubscription) -> Bool {
        get { listToDelete?.id == list.id }
        set { if !newValue { listToDelete = nil } }
    }

    func delete(_ list: CustomSubscription) {
        Task {
            await services.rules.change { settings in
                settings.customSubscriptions.removeAll { $0.id == list.id }
                settings.listStates.removeValue(forKey: list.listID)
            }
            await services.removeLeftovers()
        }
    }

    /// Returns what is wrong with the list, or nothing.
    func add(name: String, address: String, slot: ContentBlockerSlot) async -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let host = EphemeralHTTPSClient.publicURL(from: address)?.host else { return String(localized: .listsAddAddressInvalid) }
        guard !ownLists.contains(where: { $0.urlString == address }) else { return String(localized: .listsAddTwice) }

        let list = CustomSubscription(name: name.isEmpty ? host : name, urlString: address, slot: slot, isEnabled: true)
        guard await services.settings.save({
            $0.customSubscriptions.append(list)
            $0.usesOwnRules = true
        }) else { return services.settings.messages[.error] }
        Task { await services.rules.update(.missing) } // The list is in the settings already and says there how its download goes.
        return nil
    }

    /// Returns what is wrong with the list, or nothing.
    func add(name: String, file: FileList, slot: ContentBlockerSlot) async -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard await services.addList(from: file, as: name.isEmpty ? file.name : name, slot: slot) else { return services.settings.messages[.error] }
        Task { await services.rules.build() }
        return nil
    }
}
