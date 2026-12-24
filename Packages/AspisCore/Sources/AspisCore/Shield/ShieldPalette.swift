// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// A colour in sRGB, each part from 0 to 1.
public struct ShieldColor: Equatable, Sendable, ExpressibleByIntegerLiteral {
    public var rgb: SIMD3<Double>

    public init(_ rgb: SIMD3<Double>) { self.rgb = rgb }

    public init(integerLiteral hex: Int) {
        rgb = SIMD3(Double(hex >> 16 & 0xFF), Double(hex >> 8 & 0xFF), Double(hex & 0xFF)) / 255
    }

    public static let white: ShieldColor = 0xFFFFFF
    public static let black: ShieldColor = 0x000000

    /// `amount` 0 is this colour, 1 the other.
    public func mixed(with other: ShieldColor, _ amount: Double) -> ShieldColor {
        ShieldColor(rgb + (other.rgb - rgb) * amount)
    }

    /// Goes through a light tone halfway, because teal or indigo mixed with orange turns to mud.
    func faded(to other: ShieldColor, _ amount: Double) -> ShieldColor {
        let middle = mixed(with: other, 0.5).mixed(with: .white, 0.62)
        return amount < 0.5 ? mixed(with: middle, amount * 2) : middle.mixed(with: other, amount * 2 - 1)
    }
}

/// The colours of the shield, the same as in the app icon.
public struct ShieldPalette: Equatable, Sendable {
    /// From top to bottom.
    public struct Tones: Equatable, Sendable {
        public var top, bottom: ShieldColor

        public init(_ top: ShieldColor, _ bottom: ShieldColor) {
            self.top = top
            self.bottom = bottom
        }

        public func map(_ change: (ShieldColor) -> ShieldColor) -> Tones { Tones(change(top), change(bottom)) }
    }

    public var face, dome, metal, darkMetal: Tones
    public var ink: ShieldColor

    /// Only for an update that failed.
    static let orange = ShieldPalette(face: Tones(0xFFA63D, 0xE67E00), dome: Tones(0xFFC27A, 0xE98A14),
                                      metal: Tones(0xFFFFFF, 0xFFF0DC), darkMetal: Tones(0xFFE3BD, 0xF0AE5C), ink: 0x5A2C00)
    /// While Aspis does not know whether it is on.
    static let gray = ShieldPalette(face: Tones(0xA9A9B0, 0x85858D), dome: Tones(0xC2C2C8, 0x909098),
                                    metal: Tones(0xFFFFFF, 0xEDEDF0), darkMetal: Tones(0xD6D6DB, 0x9C9CA3), ink: 0x3A3A3F)

    /// The colours for one moment of the animation.
    public func colors(for frame: ShieldFrame) -> ShieldPalette {
        func blend(_ part: KeyPath<ShieldPalette, Tones>) -> Tones {
            let own = self[keyPath: part], orange = Self.orange[keyPath: part], gray = Self.gray[keyPath: part]
            func blend(_ tone: KeyPath<Tones, ShieldColor>) -> ShieldColor {
                own[keyPath: tone].mixed(with: gray[keyPath: tone], frame.gray).faded(to: orange[keyPath: tone], frame.orange)
            }
            return Tones(blend(\.top), blend(\.bottom))
        }
        return ShieldPalette(face: blend(\.face), dome: blend(\.dome), metal: blend(\.metal), darkMetal: blend(\.darkMetal),
                             ink: ink.mixed(with: Self.gray.ink, frame.gray).faded(to: Self.orange.ink, frame.orange))
    }
}

extension ShieldArt {
    // MARK: - Depth, which the icon only hints at. z points out of the shield.

    static let curve = 0.2
    static let domeHeight = 0.21

    /// The bulging face, `radius` away from the centre.
    public static func faceHeight(at radius: Double) -> Double {
        curve * (1 - min(1, (radius / faceRadius) * (radius / faceRadius)))
    }

    /// Where the dome starts.
    public static let domeBase = faceHeight(at: domeRadius)

    /// The dome, part of a ball.
    public static func domeHeight(at radius: Double) -> Double {
        let ball = (domeRadius * domeRadius + domeHeight * domeHeight) / (2 * domeHeight)
        return domeBase + max(0, ball * ball - radius * radius).squareRoot() - (ball - domeHeight)
    }
}
