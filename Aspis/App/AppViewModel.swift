// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// What belongs to the app as a whole and not to one page: its pages, its colour and coming to the front.
@Observable
@MainActor
final class AppViewModel {
    let services: AppServices
    let navigation: AppNavigation
    /// One for all windows, because an update may go on while the page that started it is gone.
    let protection: ProtectionViewModel
    /// What the new version brings, once after an update. Seen when someone closes it: Aspis also starts without a window.
    var showsNews: Bool {
        didSet { if !showsNews { services.memory.set(News.version, forKey: Self.newsKey) } }
    }
    private static let newsKey = "aspis.lastNews"

    init(services: AppServices = .shared, navigation: AppNavigation = .shared) {
        self.services = services
        self.navigation = navigation
        protection = ProtectionViewModel(services)
        // Whoever installs Aspis now has rules only later, and nothing is new to them.
        let isUpdate = services.settings.configuration.compilerRevision != nil
        showsNews = isUpdate && services.memory.string(forKey: Self.newsKey) != News.version
        if !isUpdate { services.memory.set(News.version, forKey: Self.newsKey) }
    }

    var theme: AppTheme { services.settings.configuration.interfaceSettings.theme }

    /// The pages, one tab each.
    var sections: [AspisSection] {
        AspisSection.visible(isAdvanced: services.settings.configuration.interfaceSettings.isAdvanced, features: services.features)
    }

    /// The page on the screen went away, for example because Advanced Mode was switched off.
    func leaveHiddenSection() {
        if !sections.contains(navigation.section) { navigation.section = .home }
    }

    func scenePhaseChanged(to phase: ScenePhase) {
        if phase == .active { Task { await services.comeBack() } }
        #if os(iOS)
        // iOS stops Aspis soon, and the time until it comes back is not time in which Safari was silent.
        if phase == .background { services.safari.monitor.startOver() }
        #endif
    }
}
