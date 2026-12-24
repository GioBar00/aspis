// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// The switch for Advanced Mode, on a card that lights up while it is on. Before it goes on, a page says what it brings and
/// what can go wrong with it.
struct AdvancedModeSection: View {
    static let id = "advancedMode"
    nonisolated static let symbol = "gearshape.2"
    @Bindable var model: SettingsViewModel
    /// Someone came here from Safari to switch it on.
    var isPointedAt = false

    var body: some View {
        CardSection {
            Toggle(isOn: $model.advancedSwitch) {
                Text(.advancedToggle)
                Text(.advancedSummary)
            }
            .toggleStyle(AdvancedModeStyle(isPointedAt: isPointedAt))
            .id(Self.id)
            // The card lights up when the page is gone, so that it can be seen.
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

private struct AdvancedModeStyle: ToggleStyle {
    let isPointedAt: Bool

    func makeBody(configuration: Configuration) -> some View {
        Card(configuration: configuration, isPointedAt: isPointedAt)
    }

    private struct Card: View {
        let configuration: Configuration
        let isPointedAt: Bool
        /// Counted up when it goes on, not when a page with it on appears.
        @State private var timesTurnedOn = 0
        @Environment(\.theme) private var theme
        @Environment(\.colorScheme) private var colorScheme
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        private var isOn: Bool { configuration.isOn }
        private var isDark: Bool { colorScheme == .dark }
        private var color: Color { theme.color }

        var body: some View {
            CardToggle(configuration: configuration) {
                CardToggleLayout {} texts: {
                    TitleAndDetail(label: configuration.label, spacing: 3) { isTitle in
                        isOn && isDark ? AnyShapeStyle(.white.opacity(isTitle ? 1 : 0.9)) : AnyShapeStyle(isTitle ? .primary : .secondary)
                    }
                } state: {
                    knob
                }
                .padding(Space.l)
                .background { lights }
                #if os(macOS)
                .background(.quaternary.opacity(0.5)) // The page behind it is as white as a card.
                #endif
                .card()
                .clipShape(.card)
                .overlay { RoundedRectangle.card.strokeBorder(color, lineWidth: 3).opacity(isPointedAt ? 1 : 0) }
            }
            .animation(reduceMotion ? .easeInOut : .spring(duration: 0.55, bounce: 0.3), value: isOn)
            .onChange(of: isOn) { if isOn { timesTurnedOn += 1 } }
            .sensoryFeedback(.success, trigger: timesTurnedOn)
        }

        /// The card's colours while it is on, with a ray of light passing once as it goes on.
        private var lights: some View {
            // In dark mode white has to be readable on it. In light mode a full colour would be the darkest thing on the page.
            LinearGradient(
                colors: isDark ? [color.mix(with: .black, by: 0.3), color.mix(with: .black, by: 0.55)] : [color.opacity(0.12), color.opacity(0.26)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .overlay {
                GeometryReader { card in
                    let width = card.size.width
                    LinearGradient(colors: [.clear, .white.opacity(isDark ? 0.35 : 0.8), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: width * 0.5, height: card.size.height * 2)
                        .rotationEffect(.degrees(18))
                        .offset(y: -card.size.height / 2)
                        .keyframeAnimator(initialValue: -1.0, trigger: reduceMotion ? 0 : timesTurnedOn) { ray, position in
                            ray.offset(x: position * width)
                        } keyframes: { _ in
                            MoveKeyframe(-0.8)
                            CubicKeyframe(1.4, duration: 0.9)
                            MoveKeyframe(-1)
                        }
                }
            }
            .opacity(isOn ? 1 : 0)
        }

        private var knob: some View {
            Capsule()
                .fill(!isOn ? AnyShapeStyle(.quaternary) : isDark ? AnyShapeStyle(.white.opacity(0.28)) : AnyShapeStyle(color))
                .frame(width: 66, height: 36)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Image(systemName: AdvancedModeSection.symbol)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(isOn ? AnyShapeStyle(color.mix(with: .black, by: 0.2)) : AnyShapeStyle(.gray))
                        .frame(width: 30, height: 30)
                        .background(.white, in: .circle)
                        .shadow(color: .black.opacity(0.2), radius: 2, y: 1)
                        .rotationEffect(.degrees(isOn && !reduceMotion ? 180 : 0))
                        .padding(3)
                }
        }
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
        // In the middle of the screen, and scrolling if it does not fit. The button comes after the text, so nobody turns it on
        // without having had the risks on the screen.
        NavigationStack {
            GeometryReader { screen in
                ScrollView {
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        texts
                        Spacer(minLength: Space.xl)
                        buttons
                    }
                    .padding(.horizontal, Space.xxl)
                    .padding(.bottom, Space.l)
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity, minHeight: screen.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .toolbar { CloseButton { dismiss() } }
        }
        .presentationDragIndicator(.visible)
        #else
        VStack(spacing: Space.xxl) {
            texts
            buttons
        }
        .padding(Space.xxl)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 440)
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
