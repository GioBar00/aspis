// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Observation
import SwiftUI

/// Where the app is. Kept outside the views, so that a link, a menu or the menu bar panel can lead to a page.
@Observable
@MainActor
final class AppNavigation {
    static let shared = AppNavigation()

    #if DEBUG
    var section = Scenario.page ?? .home
    #else
    var section: AspisSection = .home
    #endif
    /// Counted up each time a link leads to the settings. Each time, they start from their first page.
    private(set) var settingsRequests = 0
    #if os(macOS)
    /// The page the settings window shows. Only as long as the window is open: the next time, it starts from the first page again.
    var settingsPane = SettingsPane.general
    #endif
    /// Counted up to open the main window on the Mac.
    private(set) var mainWindowRequests = 0
    /// The settings should show where Advanced Mode is. Its row takes this back once it has lit up.
    var pointsAtAdvancedMode = false
    /// A list from a link. The page Filters asks about it and takes it back.
    var offeredList: OfferedList?

    /// Someone clicked a notification.
    func showHome() {
        section = .home
        mainWindowRequests += 1
    }

    /// Opens a link: `aspis://settings/advanced`, from the button in Safari, or one with a filter list. Any website can hold such a link,
    /// so it may only ever show a page and never change anything.
    func open(_ url: URL) {
        if let list = AspisLink.offeredList(in: url) {
            offeredList = list
            mainWindowRequests += 1
        }
        if url == AspisLink.advancedMode { showAdvancedMode() }
    }

    /// Leads to the page Filters, or to the switch that brings it. The list waits meanwhile.
    func showOfferedList(in sections: [AspisSection]) {
        guard offeredList != nil else { return }
        if sections.contains(.filters) { section = .filters } else { showAdvancedMode() }
    }

    private func showAdvancedMode() {
        pointsAtAdvancedMode = true
        #if os(macOS)
        settingsPane = .advanced
        #else
        section = .settings
        #endif
        settingsRequests += 1
    }
}

/// The app's pages, one tab each.
enum AspisSection: String, Identifiable {
    case home
    case websites
    case filters
    case dnsShield
    /// On the Mac, the settings have a window of their own.
    case settings

    static func visible(isAdvanced: Bool, features: Set<BuildFeature>) -> [AspisSection] {
        var sections: [AspisSection] = [.home, .websites]
        if isAdvanced { sections.append(.filters) }
        if isAdvanced, features.contains(.dnsShield) { sections.append(.dnsShield) }
        #if os(iOS)
        sections.append(.settings)
        #endif
        return sections
    }

    var id: String { rawValue }

    var title: LocalizedStringResource {
        switch self {
        case .home: .tabShield
        case .websites: .tabWebsites
        case .filters: .tabFilters
        case .dnsShield: .tabDns
        case .settings: .tabSettings
        }
    }

    var systemImage: String {
        switch self {
        case .home: "shield.lefthalf.filled"
        case .websites: "globe"
        case .filters: "line.3.horizontal.decrease.circle"
        case .dnsShield: "network.badge.shield.half.filled"
        case .settings: "gearshape"
        }
    }
}
