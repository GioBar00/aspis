// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// The app's pages as tabs: at the bottom on iPhone, at the top on iPad, in the toolbar on the Mac.
struct RootNavigationView: View {
    let model: AppViewModel
    @Bindable var navigation: AppNavigation

    init(model: AppViewModel) {
        self.model = model
        navigation = model.navigation
    }

    var body: some View {
        TabView(selection: $navigation.section) {
            ForEach(model.sections) { section in
                Tab(section.title, systemImage: section.systemImage, value: section) {
                    screen(for: section).solidTabBar()
                }
            }
        }
        .onChange(of: model.sections) { model.leaveHiddenSection() }
        .onChange(of: navigation.offeredList, initial: true) { navigation.showOfferedList(in: model.sections) }
    }

    private func screen(for section: AspisSection) -> some View {
        let services = model.services
        return Group {
            switch section {
            case .home: NavigationStack { HomeView(services: services, protection: model.protection) }
            case .websites: NavigationStack { WebsitesView(services: services) }
            case .filters: FilterListsView(services: services, navigation: navigation) // With columns of their own, like the next two.
            case .dnsShield:
                #if ASPIS_DNS_SHIELD
                DNSShieldView(services: services)
                #endif
            case .settings:
                #if os(iOS)
                SettingsView(services: services, navigation: navigation)
                #endif
            }
        }
        .id(section == .settings ? navigation.settingsRequests : 0)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            FeedbackBannerOverlay(services: services)
        }
    }
}

private extension View {
    /// Before iOS 26 the bar loses its background at the end of a page, and the page's last lines run into its symbols.
    @ViewBuilder func solidTabBar() -> some View {
        #if os(iOS)
        if #available(iOS 26, *) { self } else { toolbarBackgroundVisibility(.visible, for: .tabBar) }
        #else
        self
        #endif
    }
}
