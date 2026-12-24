// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

struct FilterListsView: View {
    let services: AppServices
    @State private var model: FilterListsViewModel
    @State private var isAdding = false
    @State private var showsUpdate = false

    init(services: AppServices) {
        self.services = services
        _model = State(initialValue: FilterListsViewModel(services))
    }

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    CustomRulesView(services: services)
                } label: {
                    Label(.rulesTitle, systemImage: "square.and.pencil")
                }
                NavigationLink {
                    RuleHelperView(services: services)
                } label: {
                    Label(.helperTitle, systemImage: "wand.and.stars")
                }
            }
            .labelStyle(.themed)

            ForEach(model.groups) { group in
                Section {
                    ForEach(group.lists) { BuiltInListRow(list: $0, model: model) }
                } header: {
                    HStack {
                        Label(group.slot.title, systemImage: group.slot.systemImage)
                            .labelStyle(.themed)
                        Spacer()
                        Text(.commonSomeOf(model.enabledCount(in: group), group.lists.count))
                            .font(.subheadline)
                            .monospacedDigit()
                    }
                }
            }

            Section(.listsOwn) {
                if model.ownLists.isEmpty {
                    Text(.listsOwnEmpty)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.ownLists) { OwnListRow(list: $0, model: model) }
                }
            }
        }
        .navigationTitle(.tabFilters)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    isAdding = true
                } label: {
                    Label(.listsAdd, systemImage: "plus")
                }

                Button {
                    model.updateAll()
                } label: {
                    let label = Label(.listsUpdateAll, systemImage: "arrow.clockwise")
                    if showsUpdate {
                        label.labelStyle(.iconOnly).hidden().overlay { Spinner() } // As wide as the arrow, so the plus stays in its place.
                    } else {
                        label
                    }
                }
                .accessibilityLabel(showsUpdate ? .updateRunning : .listsUpdateAll)
            }
            #if os(macOS)
            SettingsToolbarButton()
            #endif
        }
        .shows($showsUpdate, while: model.isUpdating, delay: .zero)
        .sheet(isPresented: $isAdding) { AddListSheet(model: model) }
        .confirmationDialog(
            Text(.listsDeleteQuestion(model.listToDelete?.name ?? "")),
            isPresented: $model.isAskingToDelete,
            titleVisibility: .visible,
            presenting: model.listToDelete
        ) { list in
            Button(.listsDelete, role: .destructive) { model.delete(list) }
        }
    }
}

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
        HStack {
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
                    Text(list.urlString)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    ListStateText(state: model.state(of: list))
                }
            }
            #if os(macOS)
            // There is no swipe on the Mac, and nobody looks for a menu behind the right button.
            deleteButton
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .help(.listsDelete)
            #endif
        }
        .swipeActions(edge: .trailing) { deleteButton }
        .contextMenu { deleteButton }
    }

    private var deleteButton: some View {
        Button(.listsDelete, systemImage: "trash", role: .destructive) { model.listToDelete = list }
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
    @State private var name = ""
    @State private var address = ""
    @State private var slot: ContentBlockerSlot = .custom
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(.listsAddName, text: $name, prompt: Text(.listsAddNamePrompt))
                    TextField(.listsAddAddress, text: $address, prompt: Text(verbatim: "https://example.com/filters.txt"))
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                    Picker(.listsAddCategory, selection: $slot) {
                        ForEach(ContentBlockerSlot.allCases) { slot in
                            Text(slot.title).tag(slot)
                        }
                    }
                }

                if let problem {
                    Section {
                        Text(problem)
                            .foregroundStyle(.bad)
                            .font(.footnote)
                    }
                }
            }
            .navigationTitle(.listsAddTitle)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(.commonCancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(.commonAdd) {
                        Task {
                            problem = await model.add(name: name, address: address, slot: slot)
                            if problem == nil { dismiss() }
                        }
                    }
                    .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 280)
        #endif
    }
}
