// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Notices when someone closes a folding iPhone a little and opens it again at once, like a nod.
///
/// How often the system reports the angle is up to it, so this needs only one report on the way. Folding it to stand on a
/// table, closing it, or opening it from there is no nod.
public struct HingeGesture: Sendable {
    /// In degrees. 180 is flat.
    static let open = 160.0, dip = 150.0, tooFar = 60.0
    /// Seconds from leaving the open position to being back.
    public static let timeLimit = 1.5

    private var isOpen = false
    private var angle = 0.0
    /// When it left the open position, and how far it has closed since.
    private var nod: (start: Double, lowest: Double)?

    public init() {}

    /// Takes a new angle in degrees. Returns true when it completes a nod.
    public mutating func move(to angle: Double, at time: Double) -> Bool {
        self.angle = angle
        if angle >= Self.open {
            defer { isOpen = true; nod = nil }
            guard let nod else { return false }
            return nod.lowest <= Self.dip && nod.lowest >= Self.tooFar && time - nod.start <= Self.timeLimit
        }
        if isOpen {
            nod = (time, angle)
        } else if let lowest = nod?.lowest {
            nod?.lowest = min(lowest, angle)
        }
        isOpen = false
        return false
    }

    /// How far the shield leans with the phone, from 0 to 1. Only while this can still be a nod by the angles seen so far.
    public var lean: Double {
        guard isOpen || (nod?.lowest ?? 0) >= Self.tooFar else { return 0 }
        return min(1, max(0, (180 - angle) / 60))
    }
}
