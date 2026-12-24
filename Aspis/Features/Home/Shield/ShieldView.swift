// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// The shield at the top of the home screen and of the menu bar panel. It draws only while something moves.
struct ShieldView: View {
    static let smallRadius = 56.0

    let player: ShieldPlayer
    var radius = smallRadius
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        TimelineView(.animation(paused: player.motion == nil)) { timeline in
            let time = timeline.date.timeIntervalSince(player.startedAt)
            ShieldPicture(
                frame: player.motion?.frame(at: time) ?? ShieldFrame(resting: player.look),
                threats: player.motion?.threats(at: time) ?? [],
                theme: theme,
                isDark: colorScheme == .dark,
                radius: radius
            )
        }
        #if os(iOS)
        .sensoryFeedback(.impact(weight: .light), trigger: player.hits)
        .sensoryFeedback(trigger: player.results) {
            switch player.look {
            case .updateFailed: .warning
            case .switchedOff: .impact(weight: .heavy)
            default: .success
            }
        }
        #endif
        .accessibilityIgnoresInvertColors()
        .accessibilityHidden(true)
    }
}

extension ShieldView {
    /// The shield is what the main page is about, so it grows with the screen or the Mac's window.
    static func radius(on page: CGSize) -> Double {
        #if os(iOS)
        let share = 0.14, largest = 120.0
        #else
        let share = 0.17, largest = 150.0 // The words and buttons are smaller there, which leaves more room.
        #endif
        return min(largest, max(smallRadius, min(page.height * share, page.width * 0.25)))
    }
}

/// One moment of the shield.
struct ShieldPicture: View {
    let frame: ShieldFrame
    var threats: [ShieldThreat] = []
    let theme: AppTheme
    let isDark: Bool
    var radius = 56.0

    var body: some View {
        Canvas { context, size in
            let middle = CGPoint(x: size.width / 2, y: size.height / 2)
            let palette = ShieldPalette(theme: theme)
            // In a layer of its own, because the slash cuts a gap into the shield and not into the screen.
            context.drawLayer { layer in
                layer.translateBy(x: middle.x, y: middle.y - frame.lift * radius)
                layer.rotate(by: .radians(frame.roll))
                layer.translateBy(x: -middle.x, y: -middle.y)
                var drawing = ShieldDrawing(context: layer, middle: middle, radius: radius, frame: frame, threats: threats,
                                            palette: palette, isDark: isDark)
                drawing.draw()
            }
            for threat in threats {
                ThreatDrawing(threat: threat, radius: radius, middle: middle, size: size, spark: palette.dome.top, isDark: isDark)
                    .draw(in: context)
            }
        }
    }
}

extension Color {
    init(_ color: ShieldColor) {
        self.init(.sRGB, red: color.rgb.x, green: color.rgb.y, blue: color.rgb.z)
    }
}

#Preview("Looks") {
    Grid {
        ForEach(AppTheme.allCases) { theme in
            GridRow {
                ForEach(ShieldLook.allCases, id: \.self) { look in
                    ShieldPicture(frame: ShieldFrame(resting: look), theme: theme, isDark: false, radius: 30)
                        .frame(width: 75, height: 80)
                }
            }
        }
    }
}

#Preview("Switched off and on") {
    let off = ShieldMotion.switchedOff(from: .on), on = ShieldMotion.switchedOn(to: .on)
    Grid {
        ForEach([off, on].indices, id: \.self) { index in
            ForEach(0..<2) { row in
                GridRow {
                    ForEach(0..<5) { column in
                        ShieldPicture(frame: [off, on][index].frame(at: Double(row * 5 + column) * 0.165), theme: .teal, isDark: false, radius: 24)
                            .frame(width: 75, height: 80)
                    }
                }
            }
        }
    }
}

#Preview("Turned on") {
    let motion = ShieldMotion.turnedOn(from: .off, against: ProtectionCategory.allCases)
    Grid {
        ForEach(0..<6) { row in
            GridRow {
                ForEach(0..<3) { column in
                    let time = [0, 0.24, 0.32, 0.42, 0.7, 1.05, 1.3, 1.68, 1.9, 2.2, 2.45, 2.6, 2.7, 2.8, 2.9, 3.0, 3.2, 3.65][row * 3 + column]
                    ShieldPicture(frame: motion.frame(at: time), threats: motion.threats(at: time), theme: .teal, isDark: false, radius: 32)
                        .frame(width: 125, height: 100)
                }
            }
        }
    }
}
