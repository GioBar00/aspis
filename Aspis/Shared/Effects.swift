// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

extension View {
    /// A ring around the card someone was led to. It goes by itself.
    func pointedOut(_ isPointedOut: Binding<Bool>) -> some View { modifier(PointedOut(isPointedOut: isPointedOut)) }

    /// A ray of light passes over it once, each time the number goes up.
    func rayOfLight(_ times: Int, opacity: Double) -> some View { modifier(RayOfLight(times: times, opacity: opacity)) }
}

private struct PointedOut: ViewModifier {
    @Binding var isPointedOut: Bool
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .overlay { RoundedRectangle.card.strokeBorder(theme.color, lineWidth: 3).opacity(isPointedOut ? 1 : 0) }
            .task(id: isPointedOut) {
                guard isPointedOut else { return }
                try? await Task.sleep(for: .seconds(2))
                withAnimation(.easeOut(duration: 0.6)) { isPointedOut = false }
            }
    }
}

private struct RayOfLight: ViewModifier {
    let times: Int
    let opacity: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay {
            GeometryReader { place in
                let width = place.size.width
                LinearGradient(colors: [.clear, .white.opacity(opacity), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: width * 0.5, height: place.size.height * 2)
                    .rotationEffect(.degrees(18))
                    .offset(y: -place.size.height / 2)
                    .keyframeAnimator(initialValue: -1.0, trigger: reduceMotion ? 0 : times) { ray, position in
                        ray.offset(x: position * width)
                    } keyframes: { _ in
                        MoveKeyframe(-0.8)
                        CubicKeyframe(1.4, duration: 0.9)
                        MoveKeyframe(-1)
                    }
            }
        }
    }
}
