// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// Whether Aspis works, what it blocks and, until it is set up, what is left to do.
struct HomeView: View {
    let services: AppServices
    let protection: ProtectionViewModel
    @State private var model: HomeViewModel
    @State private var dnsShield: DNSShieldViewModel
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize

    init(services: AppServices, protection: ProtectionViewModel) {
        self.services = services
        self.protection = protection
        _model = State(initialValue: HomeViewModel(services))
        _dnsShield = State(initialValue: DNSShieldViewModel(services))
    }

    var body: some View {
        GeometryReader { page in
            ScrollView {
                VStack(spacing: Space.xxl) {
                    ProtectionStatus(model: protection, shieldRadius: shieldRadius(on: page.size), middleOfScreen: middleOfScreen(from: page))
                    if !model.switchesGoneOff.isEmpty {
                        GoneOffSection(model: model)
                    } else if model.needsSetup {
                        SetupSection(model: model)
                    }
                    if let version = model.newVersion { NewVersionSection(model: model, version: version) }
                    if model.hasDNSShield { DNSShieldCard(model: dnsShield) }
                    HomeSection(title: .homeBlocks) { CategoryTiles(model: model) }
                        .disabled(!model.isBlockingOn)
                    if model.isAdvanced { detailsLink }
                }
                .frame(maxWidth: 700)
                .padding(.horizontal, Space.l)
                .padding(.vertical, Space.xl)
                .frame(maxWidth: .infinity)
            }
        }
        .background {
            ShieldGlow(look: protection.shield.look)
                #if os(iOS)
                .background(Color(.systemGroupedBackground))
                #endif
                .ignoresSafeArea()
        }
        .animation(.default, value: model.needsSetup)
        .animation(.default, value: model.switchesGoneOff)
        .animation(.default, value: model.newVersion)
        .animation(.default, value: model.installation)
        .task(id: scenePhase == .background) {
            if scenePhase != .background { await model.watchSafari() }
        }
        .onChange(of: model.switchesGoneOff, initial: true) { model.switchesGoneOffChanged() }
        .onAppear { showShield() }
        .onChange(of: protection.look) { showShield() }
        .onChange(of: scenePhase) { showShield() }
        .pageTitle(.commonAspis, isInline: true)
        #if os(iOS)
        // The shield is the header.
        .toolbar(removing: .title)
        .toolbar(.hidden, for: .navigationBar)
        .id(theme) // The spinner below takes its colour when it is made.
        .onAppear { UIRefreshControl.appearance().tintColor = UIColor(theme.color) }
        .refreshable {
            // The shield and the button show the update, so iOS's spinner only says that it has started. If it stayed to the end, it
            // would no longer turn after a visit to another tab. In a task of its own, because SwiftUI cancels this one.
            Task { await protection.update(reduceMotion: reduceMotion) }
            try? await Task.sleep(for: .milliseconds(600))
        }
        #else
        .toolbar { SettingsToolbarButton() }
        #endif
    }

    /// With very large text, the words need the room.
    private func shieldRadius(on page: CGSize) -> Double {
        typeSize.isAccessibilitySize ? ShieldView.smallRadius : ShieldView.radius(on: page)
    }

    /// The crease of an iPhone Duo is in the middle of its screen. Upright, it lies across the page instead.
    private func middleOfScreen(from page: GeometryProxy) -> Double? {
        page.size.width > page.size.height ? (page.safeAreaInsets.trailing - page.safeAreaInsets.leading) / 2 : nil
    }

    private func showShield() {
        protection.showShield(isWatched: scenePhase == .active, reduceMotion: reduceMotion)
    }

    /// Advanced mode.
    private var detailsLink: some View {
        NavigationLink {
            SafariDetailsView(services: services)
        } label: {
            HStack {
                Label(.safariSwitches, systemImage: "safari").labelStyle(.themed)
                Spacer()
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(Space.l)
            .card()
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Setup

/// What to do in Safari until everything is on.
private struct SetupSection: View {
    let model: HomeViewModel

    var body: some View {
        HomeSection(title: .setupTitle) {
            VStack(alignment: .leading, spacing: Space.l) {
                if model.protection == .on {
                    SetupStep(number: 1, title: .setupEveryWebsite) {
                        allowEverywhereText
                        Text(.setupOpenAWebsite)
                        SafariSettingsButton { model.openSafariSettings(for: [.extra]) }
                    }
                } else {
                    SetupStep(number: 1, title: .setupOpenSettings) {
                        #if os(macOS)
                        Text(.setupOpenSettingsWhere)
                        #endif
                        SafariSettingsButton { model.openSafariSettings() }
                    }
                    SetupStep(number: 2, title: .setupSwitches) {
                        if model.protection == .unknown {
                            Text(.setupSwitchesUnknown)
                        } else if model.enabledSwitchCount == 0 {
                            Text(.setupSwitchesAll(model.switchCount))
                        } else {
                            Text(.setupSwitchesMissing(model.switchesOff.map(\.name).formatted(.list(type: .and))))
                        }
                    }
                    SetupStep(number: 3, title: .setupEveryWebsite) { allowEverywhereText }
                }
                if model.canHideSetup {
                    Button(.setupHide, systemImage: "checkmark") {
                        withAnimation { model.hideSetup() }
                    }
                }
            }
            .padding(Space.l)
            .card()
        }
    }

    private var allowEverywhereText: Text {
        #if os(iOS)
        Text(.setupEveryWebsiteIos)
        #else
        Text(.setupEveryWebsiteMac)
        #endif
    }

}

/// Everything was set up, so only what is missing now and the way to it.
private struct GoneOffSection: View {
    let model: HomeViewModel

    var body: some View {
        HomeSection(title: .setupSwitches) {
            VStack(alignment: .leading, spacing: Space.s) {
                Text(.homeGoneOffText(model.switchesGoneOff.map(\.name).formatted(.list(type: .and))))
                SafariSettingsButton { model.openSafariSettings(for: model.switchesGoneOff) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.l)
            .card()
        }
    }
}

/// There is a newer Aspis. Below what is wrong, and gone for good once someone skips it.
private struct NewVersionSection: View {
    let model: HomeViewModel
    let version: NewVersion
    @Environment(\.openURL) private var openURL
    @Environment(\.theme) private var theme

    var body: some View {
        HomeSection(title: .versionAvailable(model.newVersionName)) {
            VStack(alignment: .leading, spacing: Space.m) {
                switch model.installation {
                case nil: Text(.versionInstalled(model.installedVersion))
                case .downloading(let part):
                    ProgressView(value: part) { Text(.versionDownloading) }
                        .tint(theme.color)
                case .preparing: Label { Text(.versionPreparing) } icon: { Spinner() }
                case .reopening: Label { Text(.versionReopening) } icon: { Spinner() }
                case .failed(let reason):
                    Text(.versionFailed)
                    Text(reason).font(.footnote).foregroundStyle(.secondary)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.m) { buttons }
                    VStack(alignment: .leading, spacing: Space.m) { buttons }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.l)
            .card()
        }
    }

    @ViewBuilder private var buttons: some View {
        switch model.installation {
        case .downloading: Button(.commonCancel) { model.cancelInstallation() }.secondaryButton()
        case .preparing, .reopening: EmptyView() // Nothing can stop it any more, and it takes a moment.
        case nil where !model.canInstallNewVersion:
            openButton(model.isNewVersionInAppStore ? .versionOpenStore : .versionOpenPage)
            skipButton
        case nil:
            installButton
            openButton(.versionWhatsNew)
            skipButton
        case .failed: // The page has the file to install by hand.
            installButton
            openButton(.versionOpenPage)
            skipButton
        }
    }

    private var installButton: some View {
        Button { Task { await model.installNewVersion() } } label: {
            Label(.versionInstall, systemImage: "arrow.down.circle").foregroundStyle(.onTheme)
        }
        .labelStyle(.titleAndIcon)
        .primaryButton()
    }

    private func openButton(_ title: LocalizedStringResource) -> some View {
        Button(title, systemImage: "arrow.up.forward.app") { openURL(version.page) }
            .labelStyle(.titleAndIcon)
            .secondaryButton()
    }

    private var skipButton: some View { Button(.versionSkip) { model.skipNewVersion() }.secondaryButton() }
}

/// Before iOS 26.2 no app can open Safari's extension settings, so the step says where they are.
private struct SafariSettingsButton: View {
    let open: () -> Void

    var body: some View {
        #if os(iOS)
        if #available(iOS 26.2, *) { button } else { Text(.setupOpenSettingsWhereIos) }
        #else
        button
        #endif
    }

    private var button: some View {
        Button(action: open) {
            Group {
                #if os(iOS)
                Label(.setupOpenSettingsButtonIos, systemImage: "arrow.up.forward.app")
                #else
                Label(.setupOpenSettingsButtonMac, systemImage: "arrow.up.forward.app")
                #endif
            }
            .foregroundStyle(.onTheme) // The grey of the text around it would win otherwise.
        }
        .labelStyle(.titleAndIcon)
        .primaryButton()
        .padding(.top, Space.xs)
    }
}
