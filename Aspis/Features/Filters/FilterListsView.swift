// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// The pages of the filters on iPhone and iPad. The Mac has them all in one.
private enum FilterPage: Hashable {
    case rules, helper, lists(FilterListsViewModel.Group.ID), ownLists
}

/// All filter lists, and the ways to rules of one's own. Advanced mode.
struct FilterListsView: View {
    let services: AppServices
    let navigation: AppNavigation
    @State private var model: FilterListsViewModel
    /// What the sheet for a new list begins with: empty, or the list from a link.
    @State private var newList: OfferedList?
    #if os(iOS)
    @State private var page: FilterPage?
    #endif

    init(services: AppServices, navigation: AppNavigation) {
        self.services = services
        self.navigation = navigation
        _model = State(initialValue: FilterListsViewModel(services))
    }

    var body: some View {
        content
            .sheet(item: $newList) { AddListSheet(model: model, list: $0) }
            .onChange(of: navigation.offeredList, initial: true) { _, list in
                guard let list else { return }
                navigation.offeredList = nil
                newList = list
            }
    }

    #if os(iOS)
    private var content: some View {
        TwoColumns(title: .tabFilters, page: $page, firstPage: .lists(model.groups[0].id)) {
            List(selection: $page) { if model.isSearching { foundLists } else { pages } }
                .searchable(text: $model.search, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(.listsSearch))
        } detail: { page in
            switch page {
            case .rules: CustomRulesView(services: services)
            case .helper: RuleHelperView(services: services)
            case .lists(let id):
                let shown = model.groups.filter { $0.id == id }
                Form { ForEach(shown) { rows(of: $0) } }
                    .pageTitle(Text(verbatim: shown.first?.title ?? ""), isInline: true)
            case .ownLists:
                Form {
                    ownRulesSwitch
                    Section { ownRows }
                }
                .pageTitle(.listsOwn, isInline: true)
                .toolbar { addButton }
            }
        }
    }

    @ViewBuilder private var pages: some View {
        Section {
            NavigationLink(value: FilterPage.rules) { Label(.rulesTitle, systemImage: "square.and.pencil") }
            NavigationLink(value: FilterPage.helper) { Label(.helperTitle, systemImage: "wand.and.stars") }
        }
        Section {
            ForEach(model.groups) { group in
                NavigationLink(value: FilterPage.lists(group.id)) {
                    CountedLabel(title: Text(verbatim: group.title), systemImage: group.systemImage, count: count(in: group))
                }
                    .tag(FilterPage.lists(group.id)) // Without it, the open page is not marked.
            }
            NavigationLink(value: FilterPage.ownLists) {
                CountedLabel(title: Text(.listsOwn), systemImage: "person", count: model.ownLists.isEmpty ? nil : Text(model.ownLists.count, format: .number))
            }
        }
    }
    #else
    private var content: some View {
        NavigationStack {
            Form { if model.isSearching { foundLists } else { everything } }
                .searchable(text: $model.search, prompt: Text(.listsSearch))
                .pageTitle(.tabFilters)
                .toolbar {
                    addButton
                    SettingsToolbarButton()
                }
        }
    }

    @ViewBuilder private var everything: some View {
        Section {
            NavigationLink { CustomRulesView(services: services) } label: { Label(.rulesTitle, systemImage: "square.and.pencil") }
            NavigationLink { RuleHelperView(services: services) } label: { Label(.helperTitle, systemImage: "wand.and.stars") }
        }
        .labelStyle(.themed)
        ownRulesSwitch
        ForEach(model.groups) { group in
            if group.id == .languages {
                Section { NavigationLink { languages(group) } label: { header(of: group) } }
            } else {
                Section { rows(of: group) } header: { header(of: group) }
            }
        }
        Section(.listsOwn) { ownRows }
    }

    /// So many that they would push one's own lists far down.
    private func languages(_ group: FilterListsViewModel.Group) -> some View {
        Form { rows(of: group) }.pageTitle(Text(verbatim: group.title))
    }
    #endif

    @ViewBuilder private var foundLists: some View {
        let lists = model.found, ownLists = model.foundOwnLists
        if lists.isEmpty, ownLists.isEmpty { ContentUnavailableView.search(text: model.search).frame(maxWidth: .infinity) }
        ForEach(lists) { BuiltInListRow(list: $0, model: model) }
        ForEach(ownLists) { OwnListRow(list: $0, model: model) }
    }

    private var addButton: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button(.listsAdd, systemImage: "plus") { newList = OfferedList() }
        }
    }

    @ViewBuilder private var ownRulesSwitch: some View {
        if model.hasOwnRules {
            Section {
                Toggle(.rulesUseOwn, isOn: $model.usesOwnRules)
            } footer: {
                Text(.rulesUseOwnHelp)
            }
        }
    }

    private func rows(of group: FilterListsViewModel.Group) -> some View {
        ForEach(group.lists) { BuiltInListRow(list: $0, model: model) }
    }

    @ViewBuilder private var ownRows: some View {
        if model.ownLists.isEmpty {
            Text(.listsOwnEmpty)
                .font(.footnote)
                .foregroundStyle(.secondary)
        } else {
            ForEach(model.ownLists) { OwnListRow(list: $0, model: model) }
        }
    }

    private func header(of group: FilterListsViewModel.Group) -> some View {
        HStack {
            groupLabel(group).labelStyle(.themed)
            Spacer()
            count(in: group)
                .font(.subheadline)
                .monospacedDigit()
        }
    }

    private func groupLabel(_ group: FilterListsViewModel.Group) -> some View {
        Label(group.title, systemImage: group.systemImage)
    }

    private func count(in group: FilterListsViewModel.Group) -> Text {
        Text(.commonSomeOf(model.enabledCount(in: group), group.lists.count))
    }
}

#if os(iOS)
/// A label with a count at the end of its row. Very large text would leave the title only a few letters in a line, so there the count is below it.
private struct CountedLabel: View {
    let title: Text
    let systemImage: String
    let count: Text?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            Label {
                VStack(alignment: .leading) {
                    title
                    count?.foregroundStyle(.secondary)
                }
            } icon: { Image(systemName: systemImage) }
        } else {
            Label { title } icon: { Image(systemName: systemImage) }.badge(count)
        }
    }
}
#endif

private struct BuiltInListRow: View {
    let list: BuiltInFilterList
    @Bindable var model: FilterListsViewModel

    var body: some View {
        Toggle(isOn: $model[isOn: list]) {
            VStack(alignment: .leading, spacing: 3) {
                Text(list.name)
                    .font(.body.weight(.medium))
                Text(list.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ListStateText(state: model.state(of: list))
            }
        }
    }
}

private struct OwnListRow: View {
    let list: CustomSubscription
    @Bindable var model: FilterListsViewModel

    var body: some View {
        Toggle(isOn: $model[isOn: list]) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: Space.s) {
                    Text(list.name)
                        .font(.body.weight(.medium))
                    Text(list.slot.title)
                        .font(.caption2)
                        .padding(.horizontal, Space.s)
                        .padding(.vertical, 2)
                        .background(.secondary.opacity(0.15), in: .capsule)
                }
                (list.isFile ? Text(.listsFromFile) : Text(list.urlString).monospaced())
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                ListStateText(state: model.state(of: list))
            }
        }
        .deletable(.listsDelete) { model.listToDelete = list }
        // At the row it is about, where an iPad points to it.
        .confirmationDialog(
            .listsDeleteQuestion(list.name), isPresented: $model[isAskingToDelete: list], titleVisibility: .visible
        ) {
            Button(.listsDelete, role: .destructive) { model.delete(list) }
        }
    }
}

private struct ListStateText: View {
    let state: FilterListsViewModel.ListState

    var body: some View {
        Group {
            switch state {
            case .failed(let problem): Notice(.listsFailed(problem))
            case .updated(let date, let size):
                TimelineView(.everyMinute) { _ in Text(verbatim: "\(FilterListsViewModel.text(updated: date)) · \(size)") }
            case .builtIn: Text(.listsBuiltIn)
            case .notDownloaded: Text(.listsNotDownloaded)
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
}

/// The sheet for a list of one's own. It is a view of its own, so what was typed is gone with it.
private struct AddListSheet: View {
    let model: FilterListsViewModel
    let list: OfferedList
    @State private var name: String
    @State private var address: String
    @State private var slot: ContentBlockerSlot = .custom
    @State private var file: FileList?
    @State private var isChoosingFile = false
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(model: FilterListsViewModel, list: OfferedList) {
        self.model = model
        self.list = list
        _name = State(initialValue: list.name)
        _address = State(initialValue: list.address)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(.listsAddName, text: $name, prompt: Text(.listsAddNamePrompt))
                    if let file {
                        LabeledContent(.listsAddFileTitle, value: file.name)
                    } else {
                        TextField(.listsAddAddress, text: $address, prompt: Text(verbatim: "https://example.com/filters.txt"))
                            .forWebAddress()
                    }
                    Picker(.listsAddCategory, selection: $slot) {
                        ForEach(ContentBlockerSlot.allCases) { slot in
                            Text(slot.title).tag(slot)
                        }
                    }
                }

                Section {
                    Button(.listsAddFile, systemImage: "doc") { isChoosingFile = true }
                        .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: [.data]) { result in // Lists have many endings.
                            guard case .success(let url) = result else { return }
                            Task { await choose(url) }
                        }
                } footer: {
                    Text(.listsAddFileHelp)
                }

                if let problem {
                    Section {
                        Text(problem)
                            .foregroundStyle(.bad)
                            .font(.footnote)
                    }
                }
            }
            .pageTitle(.listsAddTitle)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(.commonCancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(.commonAdd) {
                        Task {
                            problem = if let file {
                                await model.add(name: name, file: file, slot: slot)
                            } else {
                                await model.add(name: name, address: address, slot: slot)
                            }
                            if problem == nil { dismiss() }
                        }
                    }
                    .disabled(file == nil && address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .formStyle(.grouped) // A sheet does not take it from its window.
        .interactiveDismissDisabled(name != list.name || address != list.address || file != nil) // Nothing that was typed goes with a swipe.
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 380)
        #endif
    }

    /// Not read in the main thread, as a list can have 25 MB.
    private func choose(_ url: URL) async {
        file = await Task.detached { FileList(contentsOf: url) }.value
        problem = file == nil ? String(localized: .listsAddFileInvalid) : nil
        if let file, name.isEmpty { name = file.name }
    }
}
