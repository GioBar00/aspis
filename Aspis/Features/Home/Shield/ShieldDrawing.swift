// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// Draws the shield from the shapes of the app icon. The parts are stacked along z, and a tilt moves them sideways by
/// their height, which looks like a solid shield as long as higher parts are drawn later.
struct ShieldDrawing {
    var context: GraphicsContext
    let middle: CGPoint
    let radius: Double
    let frame: ShieldFrame
    let threats: [ShieldThreat]
    let isDark: Bool

    private let cosine, sine, center: Double
    private let face, dome, metal: ShieldPalette.Tones
    private let ink: ShieldColor
    /// 1 for the round shield, whose parts stand out, 0 for the flat classic one.
    private let depth: Double

    private static let laurel = ShieldLaurel(contentsOf: Bundle.main.url(forResource: "ShieldLaurel", withExtension: "json"))

    init(context: GraphicsContext, middle: CGPoint, radius: Double, frame: ShieldFrame, threats: [ShieldThreat],
         palette: ShieldPalette, isDark: Bool) {
        self.context = context
        self.middle = middle
        self.radius = radius
        self.frame = frame
        self.threats = threats
        self.isDark = isDark
        cosine = cos(frame.tilt)
        sine = sin(frame.tilt)
        center = middle.x + frame.shift * radius
        depth = 1 - frame.classic
        let colors = palette.colors(for: frame)
        face = isDark ? colors.face.map { $0.mixed(with: .black, 0.2) } : colors.face
        dome = isDark ? colors.dome.map { $0.mixed(with: .black, 0.1) } : colors.dome
        metal = isDark ? colors.darkMetal : colors.metal
        ink = colors.ink
    }

    mutating func draw() {
        drawPulse()
        drawBody()
        if frame.classic < 0.45 { drawLaurel(opacity: 1 - frame.classic * 2.2) }
        drawImpacts()
        drawFadingCenter()
        if frame.signOpacity > 0.01 { drawSign() }
    }

    // MARK: - Geometry

    private func point(_ x: Double, _ y: Double, _ z: Double) -> CGPoint {
        CGPoint(x: center + radius * (x * cosine + z * sine), y: middle.y + radius * y)
    }

    private func circle(_ size: Double, _ z: Double, dy: Double = 0) -> Path {
        let corner = point(0, dy, z), r = size * radius
        return Path(ellipseIn: CGRect(x: corner.x - r * cosine, y: corner.y - r, width: 2 * r * cosine, height: 2 * r))
    }

    /// The outline, between the circle and the classic shape.
    private func outline(_ size: Double, _ z: Double) -> Path {
        if frame.classic == 0 { return circle(size, z) }
        return Path { path in
            path.addLines(ClassicShape.points.map { direction, reach in
                let r = size * (1 + (reach - 1) * frame.classic)
                return point(direction.x * r, direction.y * r, z)
            })
            path.closeSubpath()
        }
    }

    /// Shapes that lie on the bulging face.
    private func onFace(_ shapes: [[SIMD2<Double>]], mirrored: Bool = false, lift: Double = 0.012, dy: Double = 0) -> Path {
        Path { path in
            for shape in shapes {
                path.addLines(shape.map { p in
                    point(mirrored ? -p.x : p.x, p.y + dy, ShieldArt.faceHeight(at: (p.x * p.x + p.y * p.y).squareRoot()) + lift)
                })
                path.closeSubpath()
            }
        }
    }

    private func shading(_ tones: ShieldPalette.Tones, _ size: Double) -> GraphicsContext.Shading {
        .linearGradient(Gradient(colors: [Color(tones.top), Color(tones.bottom)]),
                        startPoint: CGPoint(x: 0, y: middle.y - radius * size), endPoint: CGPoint(x: 0, y: middle.y + radius * size))
    }

    private func shading(_ color: ShieldColor, _ opacity: Double = 1) -> GraphicsContext.Shading {
        .color(Color(color).opacity(opacity))
    }

    // MARK: - Parts

    private func drawPulse() {
        guard frame.pulse > 0 else { return }
        let spread = 1 - pow(frame.pulse, 3), r = radius * (1 + 0.45 * spread)
        let ring = Path(ellipseIn: CGRect(x: center - r, y: middle.y - r, width: 2 * r, height: 2 * r))
        context.stroke(ring, with: shading(dome.top, frame.pulse * 0.8), lineWidth: radius * 0.07 * frame.pulse + 0.5)
    }

    private func drawBody() {
        var shadow = context
        shadow.addFilter(.shadow(color: .black.opacity(isDark ? 0.7 : 0.28), radius: radius * 0.14, y: radius * 0.1))
        shadow.fill(outline(1, -0.1), with: shading(ink))

        if sine > 0.01 {
            let edge = ShieldPalette.Tones(metal.bottom.mixed(with: ink, 0.45), metal.bottom.mixed(with: ink, 0.72))
            for step in 0..<8 { context.fill(outline(1, -0.1 + 0.0125 * Double(step)), with: shading(edge, 1)) }
        }
        context.fill(outline(1, 0), with: shading(metal, 1))
        context.fill(outline(ShieldArt.faceRadius + 0.012, 0), with: shading(face.bottom.mixed(with: ink, 0.55)))
        for step in 0..<(depth > 0 ? 14 : 1) {
            let size = ShieldArt.faceRadius * (1 - Double(step) / 14 * 0.6)
            context.fill(outline(size, ShieldArt.faceHeight(at: size) * depth), with: shading(face, ShieldArt.faceRadius))
        }
        let surface = outline(ShieldArt.faceRadius, 0)
        if sine > 0.01 { // The side that turns away gets darker.
            context.fill(surface, with: .linearGradient(
                Gradient(stops: [.init(color: .black.opacity(0.32 * sine), location: 0), .init(color: .clear, location: 0.6),
                                 .init(color: .white.opacity(0.16 * sine), location: 1)]),
                startPoint: point(-ShieldArt.faceRadius, 0, 0), endPoint: point(ShieldArt.faceRadius, 0, 0.2)))
        }
        context.fill(surface, with: .radialGradient(Gradient(colors: [.white.opacity(0.19), .white.opacity(0)]),
                                                    center: point(0, -0.75, 0.1), startRadius: 0, endRadius: radius * 1.1))
    }

    private func drawLaurel(opacity: Double) {
        var layer = context
        layer.opacity = opacity
        for mirrored in [false, true] {
            layer.fill(onFace(Self.laurel.branch, mirrored: mirrored, lift: 0.004, dy: 0.02), with: shading(ink, 0.38))
        }
        for mirrored in [false, true] {
            layer.fill(onFace(Self.laurel.branch, mirrored: mirrored), with: shading(metal, ShieldArt.faceRadius))
        }
        layer.fill(onFace(Self.laurel.leafShade), with: shading(ink, 0.24))
        let tie = onFace(Self.laurel.tie)
        layer.stroke(tie, with: shading(face.top.mixed(with: face.bottom, 0.82)), lineWidth: radius * 0.032)
        layer.fill(tie, with: shading(metal, ShieldArt.faceRadius))
        layer.fill(onFace(Self.laurel.tieShade), with: shading(ink, 0.24))
    }

    /// A ring where something hit, on the curve of the face. The rim cuts it off.
    private func drawImpacts() {
        var context = context
        context.clip(to: outline(ShieldArt.faceRadius, 0))
        for threat in threats where threat.age >= 0 && threat.age < 0.45 {
            let progress = threat.age / 0.45, size = 0.06 + 0.26 * (1 - pow(1 - progress, 3))
            let ring = (0..<40).map { step in
                let angle = Double(step) / 40 * 2 * .pi
                return threat.target + SIMD2(cos(angle), sin(angle)) * size
            }
            context.stroke(onFace([ring], lift: 0.02), with: .color(.white.opacity((1 - progress) * 0.85)),
                           lineWidth: radius * 0.05 * (1 - progress) + 0.5)
        }
    }

    /// The centre shrinks when the classic shield comes. It also fades, or a last speck of it shows behind the tick.
    private func drawFadingCenter() {
        let opacity = depth * 2.5 - 0.75
        if opacity >= 1 { return drawCenter() }
        guard opacity > 0 else { return }
        var faded = context
        faded.opacity = opacity
        faded.drawLayer { layer in
            var drawing = self
            drawing.context = layer
            drawing.drawCenter()
        }
    }

    /// The dome, and on it a lighter cap that follows its curve.
    private func drawCenter() {
        let steps = 22, domeSize = ShieldArt.domeRadius * depth, bossSize = ShieldArt.bossRadius * depth
        context.fill(circle(domeSize * 1.07, ShieldArt.domeBase * depth, dy: 0.035), with: shading(ink, 0.4 * depth))
        for step in 0..<steps {
            let rise = Double(step) / Double(steps), size = domeSize * cos(rise * .pi / 2)
            let tones = ShieldPalette.Tones(dome.top.mixed(with: .white, 0.12 * rise), dome.bottom.mixed(with: dome.top, 0.35 * rise))
            context.fill(circle(size, domeHeight(size)), with: shading(tones, ShieldArt.domeRadius))
        }
        let foot = domeHeight(bossSize), lift = 0.03 * depth
        let side = ShieldPalette.Tones(metal.bottom.mixed(with: ink, 0.3), metal.bottom.mixed(with: ink, 0.62))
        for step in 0...5 { context.fill(circle(bossSize, foot + lift * Double(step) / 5), with: shading(side, bossSize)) }
        for step in 0..<steps {
            let rise = Double(step) / Double(steps), size = bossSize * cos(rise * .pi / 2)
            let edge = metal.bottom.mixed(with: ink, 0.2 * pow(1 - rise, 1.5))
            let tones = ShieldPalette.Tones(metal.top.mixed(with: edge, 0.35).mixed(with: .white, 0.5 * rise),
                                            edge.mixed(with: ink, 0.16 * (1 - rise)).mixed(with: metal.top, 0.5 * rise))
            context.fill(circle(size, domeHeight(size) + lift), with: shading(tones, bossSize))
        }
        if sine > 0.02 {
            context.fill(circle(bossSize, foot + lift), with: .linearGradient(
                Gradient(colors: [Color(ink).opacity(0.38 * sine), Color(ink).opacity(0)]),
                startPoint: point(-bossSize, 0, foot + lift), endPoint: point(bossSize * 0.5, 0, domeHeight(0) + lift)))
        }
    }

    private func domeHeight(_ size: Double) -> Double {
        depth > 0.02 ? ShieldArt.domeHeight(at: size / depth) * depth : 0
    }

    // MARK: - Sign

    /// Two strokes. Every sign is made of two, so that each can turn into the others. The exclamation mark and the slash
    /// lie flat here and are turned.
    private static let bar: [SIMD2<Double>] = [[-1, 0], [0, 0], [0, 0], [1, 0]]
    private static let tick: [SIMD2<Double>] = [[-0.92, 0.06], [-0.24, 0.72], [-0.24, 0.72], [1, -0.72]]
    private static let exclamation: [SIMD2<Double>] = [[-1.02, 0], [0.2, 0], [0.94, 0], [0.94, 0]]
    private static let slash: [SIMD2<Double>] = [[-2.62, 0], [0, 0], [0, 0], [2.62, 0]]

    private func drawSign() {
        let slash = frame.slash, rest = 1 - frame.tick - frame.exclamation - slash
        let turn = frame.exclamation * .pi / 2 + slash * .pi / 4
        let size = 0.128 * (1 + 2.1 * frame.classic)
        let ends = (0..<4).map { index -> SIMD2<Double> in
            let own = Self.bar[index] * rest + Self.tick[index] * frame.tick
            let turned = Self.exclamation[index] * frame.exclamation + Self.slash[index] * slash
            let p = (own + turned) * size
            return SIMD2(p.x * cos(turn) - p.y * sin(turn), p.x * sin(turn) + p.y * cos(turn))
        }
        let width = 0.0235 * (1 + 3 * frame.classic) * (1 - 0.18 * slash)

        var layer = context
        layer.opacity = frame.signOpacity
        if slash > 0.01 { // The gap on both sides, as in the system's symbols for things that are off.
            var gap = layer
            gap.blendMode = .destinationOut
            gap.opacity = frame.signOpacity * min(1, slash * 2)
            gap.fill(strokes(ends, width + 0.075 * min(1, slash * 1.5)), with: .color(.black))
        }
        let onClassic = isDark ? metal.top : .white
        let color = ink.mixed(with: onClassic, min(1, max(0, frame.classic * 1.6 - 0.3)))
            .mixed(with: face.top.mixed(with: face.bottom, 0.5), min(1, max(0, slash * 1.6 - 0.3)))
        layer.fill(strokes(ends, width), with: shading(color))
    }

    /// Strokes with round ends, laid over the curve of the centre.
    private func strokes(_ ends: [SIMD2<Double>], _ width: Double) -> Path {
        let bossSize = ShieldArt.bossRadius * depth
        let first = ends[1] - ends[0], second = ends[3] - ends[2]
        // The bar and the slash are one straight line. As two strokes, a small one is thicker where they meet.
        let isStraight = ends[1] == ends[2] && abs(first.x * second.y - first.y * second.x) < 1e-9
        return Path { path in
            for (start, end) in isStraight ? [(ends[0], ends[3])] : [(ends[0], ends[1]), (ends[2], ends[3])] {
                let angle = atan2(end.y - start.y, end.x - start.x), steps = 24
                var points: [SIMD2<Double>] = []
                for (from, to, turn) in [(start, end, -Double.pi / 2), (end, start, Double.pi / 2)] {
                    let across = SIMD2(cos(angle + turn), sin(angle + turn)) * width
                    for step in 0...steps { points.append(from + (to - from) * (Double(step) / Double(steps)) + across) }
                    for step in 1..<steps {
                        let around = angle + turn + Double(step) / Double(steps) * .pi
                        points.append(to + SIMD2(cos(around), sin(around)) * width)
                    }
                }
                path.addLines(points.map { p in
                    let distance = (p.x * p.x + p.y * p.y).squareRoot()
                    return point(p.x, p.y, domeHeight(min(distance, bossSize)) + 0.031 * depth)
                })
                path.closeSubpath()
            }
        }
    }
}

/// The outline of the classic shield: directions all the way round, and how far it reaches in each.
private enum ClassicShape {
    static let points: [(direction: SIMD2<Double>, reach: Double)] = {
        let corners: [[SIMD2<Double>]] = [
            [[0, -1.02], [0.22, -0.86], [0.5, -0.76], [0.76, -0.72]], [[0.76, -0.72], [0.86, -0.7], [0.88, -0.64], [0.88, -0.54]],
            [[0.88, -0.54], [0.88, -0.2], [0.9, 0.1], [0.78, 0.36]], [[0.78, 0.36], [0.64, 0.68], [0.3, 0.92], [0, 1.06]]
        ]
        let right = corners.flatMap { c in
            (0...24).map { step -> SIMD2<Double> in
                let t = Double(step) / 24, u = 1 - t
                let first = c[0] * (u * u * u) + c[1] * (3 * u * u * t)
                return first + c[2] * (3 * u * t * t) + c[3] * (t * t * t)
            }
        }
        return (right + right.reversed().map { SIMD2(-$0.x, $0.y) }).map { p in
            let reach = (p.x * p.x + p.y * p.y).squareRoot()
            return (p / reach, reach)
        }
    }()
}
