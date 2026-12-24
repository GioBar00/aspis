// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// The sizes of the shield, the same as in the app icon (`scripts/generate-app-icon.swift`). Lengths are in shield radii from
/// the centre, y down.
public enum ShieldArt {
    public static let faceRadius = 0.885
    public static let domeRadius = 0.35
    public static let bossRadius = 0.25
}

/// The wreath on the shield, which the app reads from a file: the drawing is not under the GPL, the code is (ARTWORK.md).
/// Without the file the shield is plain.
public struct ShieldLaurel: Equatable, Sendable {
    public typealias Shape = [SIMD2<Double>]

    /// Stem and leaves of the left branch. The right one is its mirror image.
    public private(set) var branch: [Shape] = []
    /// The half of each leaf that looks away from the light, on both branches.
    public private(set) var leafShade: [Shape] = []
    public private(set) var tie: [Shape] = []
    public private(set) var tieShade: [Shape] = []

    public init(contentsOf file: URL?) {
        guard let file, let data = try? Data(contentsOf: file),
              let parts = try? JSONDecoder().decode([String: String].self, from: data) else { return }
        branch = Self.shapes(parts["branch"])
        leafShade = Self.shapes(parts["leafShade"])
        tie = Self.shapes(parts["tie"])
        tieShade = Self.shapes(parts["tieShade"])
    }

    /// "x y x y|x y x y" is two shapes with two points each.
    private static func shapes(_ text: String?) -> [Shape] {
        (text ?? "").split(separator: "|").map { shape in
            let numbers = shape.split(separator: " ").compactMap { Double($0) }
            return stride(from: 0, to: numbers.count - 1, by: 2).map { SIMD2(numbers[$0], numbers[$0 + 1]) }
        }
    }
}

extension ShieldPalette {
    public init(theme: AppTheme) {
        self = switch theme {
        case .teal:
            ShieldPalette(face: Tones(0x229C8E, 0x127B6F), dome: Tones(0x4CCBB9, 0x17897B),
                          metal: Tones(0xFFFFFF, 0xDCEFEB), darkMetal: Tones(0xB4EFE4, 0x55C2B2), ink: 0x073A35)
        case .bronze:
            ShieldPalette(face: Tones(0xBD7A30, 0x8F5016), dome: Tones(0xEDB46A, 0xA8682A),
                          metal: Tones(0xFFFFFF, 0xFAE8CE), darkMetal: Tones(0xFFDCA6, 0xCB8F45), ink: 0x42220A)
        case .indigo:
            ShieldPalette(face: Tones(0x5B6AE6, 0x3A44BE), dome: Tones(0x8E9BFF, 0x4A55D2),
                          metal: Tones(0xFFFFFF, 0xE0E4FF), darkMetal: Tones(0xC3CAFF, 0x7583F2), ink: 0x1A1D62)
        case .crimson:
            ShieldPalette(face: Tones(0xD04036, 0xA01F22), dome: Tones(0xEA6054, 0xAD2428),
                          metal: Tones(0xFFF3D6, 0xEBC782), darkMetal: Tones(0xF6D596, 0xBE8A42), ink: 0x4A0A0D)
        }
    }
}
