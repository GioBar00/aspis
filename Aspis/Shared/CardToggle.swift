// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import SwiftUI

// What the switches that are drawn as cards have in common.

/// A card that is one large button. VoiceOver and Voice Control see an ordinary switch.
struct CardToggle<Content: View>: View {
    let configuration: ToggleStyleConfiguration
    @ViewBuilder let content: Content
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button { configuration.isOn.toggle() } label: { content }
            .buttonStyle(PressedStyle())
            .opacity(isEnabled ? 1 : 0.55)
            .accessibilityRepresentation { Toggle(configuration) }
    }
}

/// Symbol, texts and state of such a card.
struct CardToggleLayout<Icon: View, Texts: View, State: View>: View {
    /// The texts below instead of between the others, for a card that is not wide.
    var isStacked = false
    var spacing = Space.l
    @ViewBuilder let icon: Icon
    @ViewBuilder let texts: Texts
    @ViewBuilder let state: State
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Beside each other, very large text would get only a few letters in a line.
        if isStacked || typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: Space.m) {
                HStack(alignment: .top) {
                    icon
                    Spacer()
                    state
                }
                texts
            }
        } else {
            HStack(spacing: spacing) {
                icon
                texts.frame(maxWidth: .infinity, alignment: .leading)
                state
            }
        }
    }
}

/// A symbol in a circle that is filled while the switch is on.
struct SwitchIcon: View {
    let systemImage: String
    let isOn: Bool
    let size: CGFloat
    @ScaledMetric(relativeTo: .body) private var scale = 1

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.45 * min(scale, 1.6), weight: .semibold))
            .foregroundStyle(isOn ? AnyShapeStyle(.onTheme) : AnyShapeStyle(.secondary))
            .frame(width: size * min(scale, 1.6), height: size * min(scale, 1.6))
            .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .circle)
            .accessibilityHidden(true)
    }
}

struct PressedStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
    }
}
