// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// The switch for Advanced Mode, on a card that lights up while it is on. Before it goes on, a page says what it brings and
/// what can go wrong with it.
struct AdvancedModeSection: View {
    nonisolated static let symbol = "gearshape.2"
    @Bindable var model: SettingsViewModel
    var navigation = AppNavigation.shared
    /// Someone came here from the link in Aspis: Extra.
    @State private var highlights = 0

    var body: some View {
        Section {
            Toggle(isOn: $model.advancedSwitch) {
                Text(.advancedToggle)
                Text(.advancedSummary)
            }
            .highlightsRow(trigger: highlights)
            .task(id: navigation.settingsRequests) { await pointOut() }
            // The switch moves when the page is gone, so that it can be seen.
            .sheet(isPresented: $model.isIntroducingAdvanced, onDismiss: model.introductionClosed) {
                AdvancedModeIntroduction(hasDNSShield: model.hasDNSShield, turnOn: model.agreeToAdvanced)
            }
        } footer: {
            if model.hasAdvancedChanges {
                VStack(alignment: .leading, spacing: Space.s) {
                    if !model.isAdvanced { Text(.advancedChanged) }
                    Button(.advancedReset) { model.isAskingToReset = true }
                        .buttonStyle(.row)
                        .confirmationDialog(.advancedResetQuestion, isPresented: $model.isAskingToReset, titleVisibility: .visible) {
                            Button(.resetAction, role: .destructive, action: model.resetAdvanced)
                        } message: {
                            Text(verbatim: model.resetText)
                        }
                }
            }
        }
    }
}

extension AdvancedModeSection {
    private func pointOut() async {
        guard navigation.pointsAtAdvancedMode else { return }
        navigation.pointsAtAdvancedMode = false
        try? await Task.sleep(for: .milliseconds(500)) // The page is still sliding in.
        highlights += 1
    }
}

/// What Advanced Mode brings and what can go wrong with it. Calm on purpose: by itself it changes nothing.
private struct AdvancedModeIntroduction: View {
    let hasDNSShield: Bool
    let turnOn: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        #if os(iOS)
        NavigationStack {
            // The button comes after the text, so nobody turns it on without having had the risks on the screen.
            CenteredPage { texts } buttons: { buttons }
                .toolbar { CloseButton { dismiss() } }
        }
        .presentationDragIndicator(.visible)
        #else
        CenteredPage { texts } buttons: { buttons }
        #endif
    }

    private var texts: some View {
        VStack(alignment: .leading, spacing: Space.xxl) {
            VStack(spacing: Space.m) {
                Image(systemName: AdvancedModeSection.symbol)
                    .font(.system(size: 50, weight: .medium))
                    .foregroundStyle(.tint)
                    .padding(.bottom, Space.xs)
                    .accessibilityHidden(true)
                Text(.advancedToggle)
                    .font(.title.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(.advancedIntro)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)

            group(.advancedGives) {
                point(.advancedGivesLists, "line.3.horizontal.decrease")
                if hasDNSShield { point(.advancedGivesDns, "network") }
                point(.advancedGivesDetails, "info.circle")
            }
            group(.advancedRisks) {
                point(.advancedRisksRules, "globe")
                point(.advancedRisksLists, "eye")
                if hasDNSShield { point(.advancedRisksDns, "wifi.exclamationmark") }
            }
        }
    }

    private func group(_ title: LocalizedStringResource, @ViewBuilder points: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            points()
        }
    }

    private func point(_ text: LocalizedStringResource, _ systemImage: String) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s)) : AnyLayout(HStackLayout(spacing: Space.l))
        return layout {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(.tint)
                .frame(minWidth: 34)
                .accessibilityHidden(true)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var buttons: some View {
        VStack(spacing: Space.m) {
            Text(.advancedLeave)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, Space.xs)
            #if os(iOS)
            turnOnButton
            #else
            HStack(spacing: Space.m) {
                cancelButton
                turnOnButton
            }
            #endif
        }
        .controlSize(.large)
    }

    private var turnOnButton: some View {
        Button(action: turnOn) {
            Text(.advancedTurnOn).foregroundStyle(.onTheme).frame(maxWidth: .infinity)
        }
        .primaryButton()
        .keyboardShortcut(.defaultAction)
    }

    #if os(macOS)
    private var cancelButton: some View {
        Button(role: .cancel) { dismiss() } label: {
            Text(.commonCancel).frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .keyboardShortcut(.cancelAction)
    }
    #endif
}
