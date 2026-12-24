// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// An ad, a tracker's eye, a virus, a cookie or a pop-up on its way to the shield or off it.
struct ThreatDrawing {
    let threat: ShieldThreat
    let radius: Double
    let middle: CGPoint
    let size: CGSize
    let spark: ShieldColor
    let isDark: Bool

    func draw(in context: GraphicsContext) {
        let place = threat.placement(edge: size.width / 2 / radius)
        let position = CGPoint(x: middle.x + place.position.x * radius, y: middle.y + place.position.y * radius)
        // It fades towards the edge of the picture instead of being cut off there.
        let half = radius * 0.27 // Of the largest icon, which is the one that flies in from the right.
        let room = min(size.width - half - position.x, position.y, size.height - position.y) / (radius * 0.3)
        let opacity = place.opacity * min(1, max(0, room))
        drawSparks(in: context) // Below the icon, or they lie on it.
        guard opacity > 0 else { return }
        var faded = context
        faded.opacity = opacity
        // In a layer of its own, so that it fades as one thing and its parts do not shine through each other.
        faded.drawLayer { layer in
            layer.translateBy(x: position.x, y: position.y)
            layer.rotate(by: .radians(place.rotation))
            let scale = radius * 0.2 * place.scale
            layer.scaleBy(x: scale, y: scale)
            let gray: ShieldColor = isDark ? 0x8A8A92 : 0x9A9AA2
            drawIcon(in: layer, .color(Color(color.mixed(with: gray, place.gray))))
        }
    }

    private var color: ShieldColor {
        switch threat.category {
        case .ads: 0xF08A00
        case .trackers: 0x7A4FD0
        case .dangerousSites: 0xD9304F
        case .cookieBanners: 0xA9692F
        case .popups: 0x2478E0
        }
    }

    private func drawSparks(in context: GraphicsContext) {
        guard threat.age >= 0, threat.age < 0.28 else { return }
        let start = threat.impact, reach = 0.1 + 1.5 * threat.age
        let lines = Path { path in
            for index in 0..<5 {
                let angle = -1.1 + Double(index) * 0.55 + threat.target.y * 0.5, direction = SIMD2(cos(angle), sin(angle))
                for (step, distance) in [reach, reach + 0.1].enumerated() {
                    let p = start + direction * distance
                    let end = CGPoint(x: middle.x + p.x * radius, y: middle.y + p.y * radius)
                    if step == 0 { path.move(to: end) } else { path.addLine(to: end) }
                }
            }
        }
        context.stroke(lines, with: .color(Color(spark).opacity(1 - threat.age / 0.28)),
                       style: StrokeStyle(lineWidth: radius * 0.035, lineCap: .round))
    }

    // MARK: - Icons, about one unit in each direction from the middle

    private func dot(_ x: Double, _ y: Double, _ r: Double) -> Path {
        Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }

    private func box(_ width: Double, _ height: Double, _ corner: Double) -> Path {
        Path(roundedRect: CGRect(x: -width / 2, y: -height / 2, width: width, height: height), cornerRadius: corner)
    }

    private func drawIcon(in context: GraphicsContext, _ color: GraphicsContext.Shading) {
        switch threat.category {
        case .ads:
            context.fill(box(2.2, 1.44, 0.3), with: color)
            // Large and made smaller: the system rounds the measures of a text one point high, and it was off the middle.
            var text = context
            text.scaleBy(x: 0.01, y: 0.01)
            text.draw(Text(verbatim: "AD").font(.system(size: 105, weight: .heavy)).foregroundStyle(.white), at: .zero)
        case .trackers:
            context.fill(Path { path in
                path.move(to: CGPoint(x: -1.1, y: 0))
                path.addQuadCurve(to: CGPoint(x: 1.1, y: 0), control: CGPoint(x: 0, y: -1.25))
                path.addQuadCurve(to: CGPoint(x: -1.1, y: 0), control: CGPoint(x: 0, y: 1.25))
            }, with: color)
            context.fill(dot(0, 0, 0.44), with: .color(.white))
            context.fill(dot(0, 0, 0.21), with: .color(.black.opacity(0.85)))
        case .dangerousSites:
            for index in 0..<8 {
                let angle = Double(index) * .pi / 4
                let spike = Path { path in
                    path.move(to: .zero)
                    path.addLine(to: CGPoint(x: cos(angle) * 0.92, y: sin(angle) * 0.92))
                }
                context.stroke(spike, with: color, lineWidth: 0.17)
                context.fill(dot(cos(angle) * 0.95, sin(angle) * 0.95, 0.17), with: color)
            }
            context.fill(dot(0, 0, 0.66), with: color)
            for (x, y, r) in [(-0.2, -0.2, 0.17), (0.24, 0.02, 0.13), (-0.08, 0.3, 0.11)] {
                context.fill(dot(x, y, r), with: .color(.white.opacity(0.6)))
            }
        case .cookieBanners:
            context.fill(dot(0, 0, 0.92).subtracting(dot(0.72, -0.62, 0.42)), with: color)
            for (x, y) in [(-0.35, -0.4), (0.12, 0.02), (-0.45, 0.25), (0.3, 0.5), (-0.02, -0.62)] {
                context.fill(dot(x, y, 0.13), with: .color(.black.opacity(0.45)))
            }
        case .popups:
            context.fill(box(2, 1.6, 0.26), with: color)
            context.fill(Path(CGRect(x: -0.82, y: -0.28, width: 1.64, height: 0.88)), with: .color(.white))
            context.stroke(Path { path in
                path.move(to: CGPoint(x: 0.52, y: -0.64))
                path.addLine(to: CGPoint(x: 0.74, y: -0.42))
                path.move(to: CGPoint(x: 0.74, y: -0.64))
                path.addLine(to: CGPoint(x: 0.52, y: -0.42))
            }, with: .color(.white), style: StrokeStyle(lineWidth: 0.13, lineCap: .round))
        }
    }
}
