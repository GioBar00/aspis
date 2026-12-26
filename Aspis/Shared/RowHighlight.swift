// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import SwiftUI

extension View {
    /// Lights up this row of a form each time `trigger` changes, and moves VoiceOver there. For someone who came by a link and has to find it.
    ///
    /// Like Apple's Settings app: the row is lit for a while and fades back. SwiftUI has nothing ready for that.
    func highlightsRow(trigger: some Equatable, seconds: Double = 2) -> some View {
        modifier(HighlightsRow(trigger: trigger, seconds: seconds))
    }
}

private struct HighlightsRow<Trigger: Equatable>: ViewModifier {
    let trigger: Trigger
    let seconds: Double
    @AccessibilityFocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .accessibilityFocused($isFocused)
            .onChange(of: trigger) { isFocused = true }
            #if os(macOS)
            // `listRowBackground` is for lists, and the Mac's form is none. It cuts this one to the shape of the group.
            .background { light.padding(-Space.m) }
            #else
            .listRowBackground(light.background(Color(.secondarySystemGroupedBackground)))
            #endif
    }

    /// Always there and only fades, because a list swaps one background for another at once.
    private var light: some View {
        Rectangle()
            .fill(.themedSurface)
            .phaseAnimator([false, true], trigger: trigger) { surface, isLit in
                surface.opacity(isLit ? 1 : 0)
            } animation: { isLit in
                isLit ? .easeInOut(duration: 0.4) : .easeInOut(duration: 0.8).delay(seconds)
            }
    }
}
