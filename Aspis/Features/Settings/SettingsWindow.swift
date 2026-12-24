// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
import AspisCore
import SwiftUI

/// The pages in the sidebar of the settings window. The window opens with the one used last.
enum SettingsPane: String, Identifiable {
    case general, addOns, backup, advanced

    static let key = "aspis.settingsPane"

    static var current: SettingsPane {
        get { UserDefaults.standard.string(forKey: key).flatMap(SettingsPane.init) ?? .general }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .general: .settingsGeneral
        case .addOns: .addOnsTitle
        case .backup: BuildFeature.included.contains(.iCloudSync) ? .backupPage : .backupTitle
        case .advanced: .advancedTitle
        }
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .addOns: "puzzlepiece"
        case .backup: BuildFeature.included.contains(.iCloudSync) ? "icloud" : "externaldrive"
        case .advanced: AdvancedModeSection.symbol
        }
    }
}

/// The Mac's settings (⌘,), with a sidebar like System Settings. Not with panes in the toolbar: a page that opens from
/// another needs the system's back button there, and that moved the panes' buttons, so macOS 27 opened the wrong pane.
struct SettingsWindow: View {
    static let id = "settings"
    /// Wide enough for the longest title in every language, which is the Spanish one of iCloud and Backup.
    private static let sidebarWidth: CGFloat = 250
    static let width = sidebarWidth + 600
    let services: AppServices
    @State private var model: SettingsViewModel
    @AppStorage(SettingsPane.key) private var pane = SettingsPane.general
    @State private var path: [AddOn] = []
    @FocusState private var isSidebarFocused: Bool

    init(services: AppServices) {
        self.services = services
        _model = State(initialValue: SettingsViewModel(services))
    }

    private var panes: [SettingsPane] {
        !model.hasAddOns ? [.general, .backup, .advanced] : [.general, .addOns, .backup, .advanced]
    }

    var body: some View {
        NavigationSplitView {
            // Without the list's own selection: the Mac marks it in the app's standard colour, whatever the theme, and that mark
            // cannot be changed or hidden. It showed for a moment wherever Aspis drew over it.
            List(panes) { row in
                SidebarRow(pane: row, isChosen: row == pane) {
                    pane = row
                    isSidebarFocused = true
                }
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
        .onChange(of: pane) { path = [] }
        .frame(width: Self.width)
        .frame(minHeight: 440, idealHeight: 540, maxHeight: .infinity)
    }

    /// The arrow keys, which a list without a selection leaves to us.
    private func move(_ direction: MoveCommandDirection) {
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

    @ViewBuilder private var page: some View {
        if pane == .addOns, model.hasAddOns {
            AddOnsView(services: services)
        } else {
            Form {
                switch pane {
                case .general, .addOns:
                    ThemeSection(model: model)
                    UpdatesSection(services: services)
                    Section { Toggle(.noticeToggle, isOn: $model.tellsWhenProtectionStops) }
                    Section { LanguageRow(language: model.language) } footer: { Text(.settingsLanguageWhereMac) }
                case .backup:
                    if model.hasSync { SyncSections(services: services) }
                    BackupSection(services: services)
                case .advanced:
                    AdvancedModeSection(model: model, isPointedAt: Bindable(AppNavigation.shared).pointsAtAdvancedMode)
                    if model.isAdvanced {
                        WebExtensionSection(services: services)
                        RuleHelperSettingsSections(services: services)
                        DiagnosticsSections(services: services)
                    }
                }
            }
            .navigationTitle(pane.title)
        }
    }
}

private struct SidebarRow: View {
    let pane: SettingsPane
    let isChosen: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            Label(pane.title, systemImage: pane.systemImage)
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
    @MainActor func settings() {
        MacAppDelegate.comeForward()
        self(id: SettingsWindow.id)
    }
}

/// What the Help menu opens.
struct HelpWindow: View {
    let features: Set<BuildFeature>

    var body: some View {
        NavigationStack {
            Form { HelpSection(features: features) }
                .navigationTitle(.helpWindow)
        }
    }
}
#endif
