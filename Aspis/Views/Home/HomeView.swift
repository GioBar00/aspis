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

    init(services: AppServices, protection: ProtectionViewModel) {
        self.services = services
        self.protection = protection
        _model = State(initialValue: HomeViewModel(services))
        _dnsShield = State(initialValue: DNSShieldViewModel(services))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Space.xxl) {
                ProtectionStatus(model: protection)
                if !model.switchesGoneOff.isEmpty {
                    GoneOffSection(model: model)
                } else if model.needsSetup {
                    SetupSection(model: model)
                }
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
        .background {
            ShieldGlow(look: protection.shield.look)
                #if os(iOS)
                .background(Color(.systemGroupedBackground))
                #endif
                .ignoresSafeArea()
        }
        .animation(.default, value: model.needsSetup)
        .animation(.default, value: model.switchesGoneOff)
        .task(id: scenePhase == .background) {
            if scenePhase != .background { await model.watchSafari() }
        }
        .onChange(of: model.switchesGoneOff, initial: true) { model.switchesGoneOffChanged() }
        .onAppear { showShield() }
        .onChange(of: protection.look) { showShield() }
        .onChange(of: scenePhase) { showShield() }
        .navigationTitle(.commonAspis)
        #if os(iOS)
        // The shield is the header.
        .toolbar(removing: .title)
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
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

// MARK: - Advanced mode

/// Advanced mode: every switch in Safari and the rules behind it.
private struct SafariDetailsView: View {
    @State private var model: SafariDetailsViewModel
    @Environment(\.scenePhase) private var scenePhase

    init(services: AppServices) { _model = State(initialValue: SafariDetailsViewModel(services)) }

    var body: some View {
        let report = model.report
        Form {
            Section {
                ForEach(ContentBlockerSlot.allCases) { slot in
                    row(SafariSwitch(slot), detail: Text(.rulesCount(model.ruleCount(of: slot))))
                }
                row(
                    .extra,
                    detail: Text([
                        String(localized: .rulesScriptletsCount(report?.activeScriptletRules ?? 0)),
                        String(localized: .rulesProceduralCount(report?.activeProceduralRules ?? 0)),
                        String(localized: .rulesParametersCount(report?.dnrRemoveParamRules ?? 0)),
                    ].formatted(.list(type: .and, width: .narrow)))
                )
            }
            Section {
                ButtonBar {
                    Button(.safariExtensionSettings, systemImage: "safari") { model.openSafariSettings() }
                }
            }
            Section {
                ButtonBar {
                    Button(.updateDownloadAll, systemImage: "arrow.down.circle") { model.downloadAll() }
                    Button(.updateRebuild, systemImage: "hammer") { model.rebuild() }
                }
            }
        }
        .subpageTitle(.safariSwitches)
        .task(id: scenePhase == .background) {
            if scenePhase != .background { await model.watchSafari() }
        }
    }

    private func row(_ safariSwitch: SafariSwitch, detail: Text) -> some View {
        DetailRow(title: Text(verbatim: safariSwitch.name), detail: detail, image: safariSwitch.image) {
            switch model.state(of: safariSwitch) {
            case .on: state(.commonOn, "checkmark.circle.fill", .good)
            case .off: state(.commonOff, "xmark.circle.fill", .warning)
            case .checking: Text(.safariChecking)
            case .unknown(let reason): Text(.commonUnknown).help(reason ?? "")
            }
        }
    }
}

private func state(_ text: LocalizedStringResource, _ systemImage: String, _ color: Color) -> some View {
    Label { Text(text) } icon: { Image(systemName: systemImage).foregroundStyle(color) }
}

private extension SafariSwitch {
    var image: Image {
        ContentBlockerSlot.allCases.first { SafariSwitch($0) == self }.map { Image(systemName: $0.systemImage) } ?? .aspis
    }
}
