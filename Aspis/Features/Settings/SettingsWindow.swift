// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
import AspisCore
import SwiftUI

/// The Mac's settings (⌘,), with a sidebar like System Settings. Not with panes in the toolbar: a page that opens from
/// another needs the system's back button there, and that moved the panes' buttons, so macOS 27 opened the wrong pane.
struct SettingsWindow: View {
    static let id = "settings"
    /// Wide enough for the longest title in every language, which is the Spanish one of iCloud and Backup.
    private static let sidebarWidth: CGFloat = 250
    static let width = sidebarWidth + 600
    let services: AppServices
    @State private var model: SettingsViewModel
    private let navigation = AppNavigation.shared
    @State private var path = NavigationPath()
    @FocusState private var isSidebarFocused: Bool

    init(services: AppServices) {
        self.services = services
        _model = State(initialValue: SettingsViewModel(services))
    }

    private var pane: SettingsPane {
        get { navigation.settingsPane }
        nonmutating set { navigation.settingsPane = newValue }
    }

    private var mainPanes: [SettingsPane] { SettingsPane.main(hasAddOns: model.hasAddOns) }

    var body: some View {
        NavigationSplitView {
            // Without the list's own selection: the Mac marks it in the app's standard colour, whatever the theme, and that mark
            // cannot be changed or hidden. It showed for a moment wherever Aspis drew over it.
            List {
                ForEach(mainPanes, content: row)
                Section(.helpSection) { ForEach(SettingsPane.helpPages, content: row) }
            }
            .focusable()
            .focusEffectDisabled() // The mark shows it already.
            .focused($isSidebarFocused)
            .onMoveCommand(perform: move)
            .overlay(alignment: .bottom) {
                VStack(spacing: Space.m) {
                    GitHubLink()
                    VersionText(model: model)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(Space.l)
            }
            .toolbar(removing: .sidebarToggle)
            .navigationSplitViewColumnWidth(Self.sidebarWidth) // Last: inside another modifier, macOS does not see it.
        } detail: {
            NavigationStack(path: $path) { page }
                .toolbar { placeholder }
                // Not in the safe area: its text would count for the smallest size of the window, where it wraps after every letter.
                // The page would become far taller than the window.
                .overlay(alignment: .bottom) { FeedbackBannerOverlay(services: services) }
        }
        .onChange(of: pane) { path = NavigationPath() }
        .onDisappear {
            pane = .general
            path = NavigationPath()
        }
        .frame(width: Self.width)
        .frame(minHeight: 520, idealHeight: 560, maxHeight: .infinity)
    }

    private func row(_ row: SettingsPane) -> some View {
        SidebarRow(pane: row, isChosen: row == pane) {
            pane = row
            isSidebarFocused = true
        }
    }

    /// The arrow keys, which a list without a selection leaves to us.
    private func move(_ direction: MoveCommandDirection) {
        let panes = mainPanes + SettingsPane.helpPages
        guard let index = panes.firstIndex(of: pane) else { return }
        switch direction {
        case .up: pane = panes[max(index - 1, 0)]
        case .down: pane = panes[min(index + 1, panes.count - 1)]
        default: break
        }
    }

    /// Without any button, the title bar is lower, and the page would jump when the back button comes.
    @ToolbarContentBuilder private var placeholder: some ToolbarContent {
        let nothing = ToolbarItem(placement: .primaryAction) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
        if #available(macOS 26, *) { nothing.sharedBackgroundVisibility(.hidden) } else { nothing }
    }

    private var page: some View {
        SettingsPage(pane: pane, model: model, services: services)
    }
}

private struct SidebarRow: View {
    let pane: SettingsPane
    let isChosen: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            pane.label
                .labelStyle(.themed)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Space.s)
                .padding(.vertical, Space.s)
                .background(isChosen ? AnyShapeStyle(.themedSurface) : AnyShapeStyle(.clear), in: .rowMark)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .listRowInsets(EdgeInsets())
    }
}

extension OpenWindowAction {
    /// Without a page, a closed window opens with the first one, and an open window stays where it is.
    @MainActor func settings(at pane: SettingsPane? = nil) {
        if let pane { AppNavigation.shared.settingsPane = pane }
        MacAppDelegate.comeForward()
        self(id: SettingsWindow.id)
    }
}
#endif
