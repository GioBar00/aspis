// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(macOS)
import AppKit
import AspisCore
import SwiftUI

/// What opens from the icon in the menu bar: the first screen of the app in small, and the way to the rest.
struct MenuBarPanel: View {
    let services: AppServices
    let protection: ProtectionViewModel
    @State private var model: HomeViewModel
    @State private var isOpen = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    init(services: AppServices, protection: ProtectionViewModel) {
        self.services = services
        self.protection = protection
        _model = State(initialValue: HomeViewModel(services))
    }

    var body: some View {
        VStack(spacing: Space.l) {
            ProtectionStatus(model: protection, isCompact: true, shieldRadius: 42)
            if !model.switchesGoneOff.isEmpty {
                Button { model.openSafariSettings(for: model.switchesGoneOff) } label: {
                    Text(.setupOpenSettingsButtonMac).foregroundStyle(.onTheme)
                }
                .primaryButton()
            } else if model.isBlockingOn, model.protection == .off || model.protection == .partlyOn {
                Button { openMainWindow() } label: { Text(.setupTitle).foregroundStyle(.onTheme) }
                    .primaryButton()
            }
            if model.hasDNSShield { DNSShieldPanelCard(services: services) }
            PanelCard {
                ForEach(ProtectionCategory.allCases) { category in
                    PanelSwitch(title: category.title, systemImage: category.systemImage, isOn: $model[blocks: category])
                }
            }
            .disabled(!model.isBlockingOn)
            FeedbackBannerOverlay(services: services)
                .padding(.horizontal, -Space.l) // It has a margin of its own.
            footer
        }
        .padding(Space.l)
        .frame(width: 320)
        .background {
            ShieldGlow(look: protection.shield.look, end: .center)
                .ignoresSafeArea()
        }
        .onAppear {
            isOpen = true
            showShield()
            model.panelOpened()
        }
        .onDisappear { isOpen = false }
        .task(id: isOpen) {
            if isOpen { await model.watchSafari() }
        }
        .onChange(of: protection.look) { showShield() }
    }

    private var footer: some View {
        HStack(spacing: Space.s) {
            Button { openMainWindow() } label: {
                Text(.menuOpen).frame(maxWidth: .infinity)
            }
            Menu {
                Button(.menuSettings, systemImage: "gearshape") {
                    dismiss()
                    openWindow.settings()
                }
                .keyboardShortcut(",")
                Button(.menuSafariSettings, systemImage: "safari") { model.openSafariSettings() }
                Button(.helpWindow, systemImage: "questionmark.circle") {
                    dismiss()
                    MacAppDelegate.comeForward()
                    openWindow(id: "help")
                }
                Divider()
                Button(.menuQuit) { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q")
            } label: {
                Label(.menuMore, systemImage: "ellipsis")
                    .labelStyle(.iconOnly)
                    .frame(height: 16) // As high as the button beside it.
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
    }

    private func openMainWindow() {
        dismiss()
        MacAppDelegate.comeForward()
        openWindow(id: "main")
    }

    private func showShield() {
        protection.showShield(isWatched: isOpen, reduceMotion: reduceMotion)
    }
}

/// The DNS Shield's switch.
private struct DNSShieldPanelCard: View {
    @State private var model: DNSShieldViewModel

    init(services: AppServices) { _model = State(initialValue: DNSShieldViewModel(services)) }

    var body: some View {
        PanelCard {
            PanelSwitch(title: .dnsToggle, detail: model.label, systemImage: "square.grid.2x2", isOn: $model.isOn)
                .disabled(!model.canSwitch)
            if let notice = model.notice, model.isNoticeAProblem {
                Notice(notice)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, Space.s)
            }
        }
    }
}

private struct PanelCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.xs)
            .background(.quinary, in: .card)
    }
}

private struct PanelSwitch: View {
    let title: LocalizedStringResource
    var detail: String?
    let systemImage: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: Space.m) {
            Image(systemName: systemImage)
                .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityHidden(true)
            Spacer(minLength: Space.xs)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .accessibilityValue(detail.map { Text($0) } ?? Text(isOn ? .commonOn : .commonOff))
        }
        .padding(.vertical, Space.xs)
        .frame(minHeight: 30)
        .fixedSize(horizontal: false, vertical: true) // Some languages need two lines, and a minimum height alone lets the row shrink.
    }
}
#endif
