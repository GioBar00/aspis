// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import SwiftUI

/// Says for its content whether work goes on, without flashing. Work that is over at once is not shown, and what is shown stays
/// long enough to be seen. The content keeps its size, so that nothing around it moves.
struct WhileBusy<Content: View>: View {
    let isBusy: Bool
    /// Nothing for work someone just asked for with this very button: it has to answer at once.
    var delay = Duration.milliseconds(400)
    var minimum = Duration.milliseconds(800)
    @ViewBuilder let content: (_ isShown: Bool) -> Content
    @State private var isShown = false

    var body: some View {
        content(isShown)
            .animation(.easeOut(duration: 0.2), value: isShown)
            .shows($isShown, while: isBusy, delay: delay, minimum: minimum)
    }
}

extension View {
    /// The timing of `WhileBusy` for a page that shows its work somewhere else. A toolbar on iPhone needs it: iOS draws the symbols
    /// of its labels itself, and nothing inside them can change on its own.
    func shows(
        _ isShown: Binding<Bool>, while isBusy: Bool, delay: Duration = .milliseconds(400), minimum: Duration = .milliseconds(800)
    ) -> some View {
        modifier(BusyTiming(isShown: isShown, isBusy: isBusy, delay: delay, minimum: minimum))
    }
}

private struct BusyTiming: ViewModifier {
    @Binding var isShown: Bool
    let isBusy: Bool
    let delay: Duration
    let minimum: Duration
    @State private var shownAt: ContinuousClock.Instant?

    func body(content: Content) -> some View {
        content.task(id: isBusy) {
            do {
                if isBusy, shownAt == nil {
                    try await Task.sleep(for: delay)
                    shownAt = .now
                    isShown = true
                } else if !isBusy, let shownAt {
                    try await Task.sleep(until: shownAt + minimum)
                    self.shownAt = nil
                    isShown = false
                }
            } catch {} // It changed again meanwhile, and the next task goes on from here.
        }
    }
}

/// A symbol that turns into a spinner of the same size while work goes on.
struct BusySymbol: View {
    let systemImage: String
    let isBusy: Bool

    var body: some View {
        Image(systemName: systemImage)
            .opacity(isBusy ? 0 : 1)
            .overlay { if isBusy { Spinner().transition(.opacity) } }
    }
}
