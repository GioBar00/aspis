// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

#if os(iOS)
import AspisCore
import SwiftUI

/// On a folding iPhone: closing it a little and opening it again at once switches blocking, and the shield leans with it.
struct HingeSwitch: ViewModifier {
    struct Position: Equatable {
        /// Whether this is a folding iPhone that is not closed.
        var canFold = false
        /// From 0 to 1. Goes back to 0 when it takes too long for the gesture, as someone set the phone up like that.
        var lean = 0.0
    }

    /// Set once someone has used it, so that the tip goes away.
    static let usedKey = "aspis.usedHingeSwitch"

    @Binding var position: Position
    let onNod: () -> Void
    @State private var gesture = HingeGesture()
    @State private var isShown = false
    @State private var rest: Task<Void, Never>?
    @AppStorage(Self.usedKey) private var wasUsed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        #if compiler(>=6.4)
        if #available(iOS 27.1, *) {
            content
                .onAppear { isShown = true }
                .onDisappear { isShown = false }
                .onHingeChange(isEnabled: isShown) { _, context in
                    position.canFold = context.hinge.map { $0.status != .closed } ?? false
                    if let hinge = context.hinge { move(to: hinge.angle.degrees) }
                }
        } else {
            content
        }
        #else
        content
        #endif
    }

    private func move(to angle: Double) {
        if gesture.move(to: angle, at: ProcessInfo.processInfo.systemUptime) {
            wasUsed = true
            onNod()
        }
        let lean = reduceMotion ? 0 : gesture.lean
        if lean == 0 {
            rest?.cancel()
            rest = nil
            position.lean = 0
        } else if rest == nil {
            position.lean = lean
            rest = Task {
                try? await Task.sleep(for: .seconds(HingeGesture.timeLimit))
                if !Task.isCancelled { position.lean = 0 }
            }
        } else if position.lean > 0 {
            position.lean = lean
        }
    }

    struct Tip: View {
        @AppStorage(HingeSwitch.usedKey) private var wasUsed = false

        var body: some View {
            if !wasUsed {
                Text(.blockingHinge)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, Space.xs)
            }
        }
    }
}
#endif
