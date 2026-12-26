// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// What the shield on the home screen says at rest.
public enum ShieldLook: String, Sendable, CaseIterable {
    /// Aspis is still asking Safari, or Safari does not answer: grey and without a sign.
    case unknown
    /// What Safari says about the switches in its settings.
    case off, partlyOn, on
    /// Someone switched all blocking off in Aspis.
    case switchedOff
    /// Shown for a moment after an update that failed.
    case updateFailed

    public enum Sign: Sendable { case tick, slash, exclamation }

    public var sign: Sign? {
        switch self {
        case .unknown: nil
        case .off, .switchedOff: .slash
        case .partlyOn, .updateFailed: .exclamation
        case .on: .tick
        }
    }
}

/// How the shield looks at one moment.
public struct ShieldFrame: Equatable, Sendable {
    /// Turn to the side, in radians.
    public var tilt = 0.0
    /// Sideways move, in shield radii.
    public var shift = 0.0
    /// Upward move, in shield radii.
    public var lift = 0.0
    /// Turn in the plane of the picture, in radians.
    public var roll = 0.0
    /// 0 is the round shield of the icon, 1 the shape everyone knows from other apps.
    public var classic = 1.0
    /// How much of each sign there is. What is missing to 1 is the bar of the icon.
    public var tick = 0.0, slash = 0.0, exclamation = 0.0
    public var signOpacity = 1.0
    /// How far the theme's colour has turned into these.
    public var orange = 0.0, gray = 0.0
    /// A ring of light that spreads when it is done: 1 at the start, 0 at the end.
    public var pulse = 0.0

    public init() {}

    public init(resting look: ShieldLook) { blend([(look, 1)]) }
}

/// Something that flies at the shield and bounces off.
public struct ShieldThreat: Equatable, Sendable, Identifiable {
    public let id: Int
    public let category: ProtectionCategory
    /// Where it hits, on the shield and in shield radii.
    public let target: SIMD2<Double>
    /// Seconds since the hit, negative before it.
    public let age: Double
    /// Goes to 0 when the shield turns to something else and nothing flies at it any more.
    var presence = 1.0

    static let flight = 0.5, rebound = 1.0

    /// From the middle of the picture, in shield radii.
    public struct Placement: Equatable, Sendable {
        public var position: SIMD2<Double>
        public var scale, rotation, opacity: Double
        /// Its colour goes away once it was stopped.
        public var gray: Double
    }

    /// Where it hits, seen from the front.
    public var impact: SIMD2<Double> {
        let height = ShieldArt.faceHeight(at: (target.x * target.x + target.y * target.y).squareRoot()) + 0.17
        return SIMD2(ShieldMotion.sidestep + target.x * cos(ShieldMotion.lean) + height * sin(ShieldMotion.lean), target.y)
    }

    /// `edge` is where the picture ends on the right.
    public func placement(edge: Double) -> Placement {
        let random = { (salt: Int) in ShieldMotion.random(id, salt) }
        if age < 0 {
            let left = -age / Self.flight
            let start = SIMD2(min(edge, 3.6) + 0.4, target.y * 1.7 + (random(3) - 0.5) * 0.5)
            return Placement(position: impact + (start - impact) * left, scale: 1 + 0.35 * left,
                             rotation: left * (random(4) - 0.5) * 3, opacity: unit((1 - left) * 6) * presence, gray: 0)
        }
        let speed = SIMD2(1.9 + 1.1 * random(5), -1.5 + target.y * 2.3 - 0.5 * random(6))
        return Placement(position: impact + speed * age + SIMD2(0, 2.6 * age * age),
                         scale: (1 - 0.35 * age) * (1 - 0.25 * exp(-22 * age)),
                         rotation: age * (4 + 5 * random(7)) * (id % 2 == 0 ? -1 : 1),
                         opacity: unit((1 - age) * 2) * presence, gray: unit(age * 5))
    }
}

/// The shield's animations as functions of time, so that every moment can be drawn and tested by itself.
///
/// Each one is a chain of phases. A phase that brings something back is the same phase backwards.
public struct ShieldMotion: Equatable, Sendable {
    struct Phase: Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            /// The classic shield with this look's sign becomes the round one.
            case open(ShieldLook)
            /// The round shield turns to the side.
            case lean
            /// Threats fly at the shield and bounce off.
            case defend
            /// A ring of light spreads.
            case pulse
            /// The round shield loses its colour. Backwards, it gets it back.
            case drain
            /// The round shield drops, bounces and lies still.
            case fall
            /// From where it fell back to its place.
            case settle
            /// The round shield is snatched up.
            case raise
            /// The sign of one look becomes that of another.
            case change(ShieldLook, ShieldLook)
            /// The same for people who chose to reduce motion: one sign fades out, then the other in.
            case fade(ShieldLook, ShieldLook)
        }

        let kind: Kind
        let start: Double
        /// Infinite while nobody knows when it ends.
        var duration: Double
        var isBackwards = false

        var end: Double { start + duration }
    }

    static let lean = 44 * Double.pi / 180
    static let sidestep = -0.55
    static let ground = -0.34
    private static let hitInterval = 0.24
    /// The last hit is this long before the shield swings back.
    private static let calm = 0.28

    private let from: ShieldLook
    /// What the sign will be, while the shield defends and nobody knows yet when it comes.
    private var awaited: ShieldLook?
    private(set) var phases: [Phase] = []
    private let categories: [ProtectionCategory]
    private var takeover: Takeover?

    private init(from: ShieldLook, categories: [ProtectionCategory] = []) {
        self.from = from
        self.categories = categories.isEmpty ? [.ads] : categories
    }

    // MARK: - Chains

    /// An update. It goes on until `finish`.
    public static func update(from: ShieldLook, against categories: [ProtectionCategory]) -> ShieldMotion {
        var motion = ShieldMotion(from: from, categories: categories)
        motion.phases = [
            Phase(kind: .open(from), start: 0.1, duration: 0.42),
            Phase(kind: .lean, start: 0.46, duration: 0.45),
            Phase(kind: .defend, start: 0.91, duration: .infinity)
        ]
        return motion
    }

    /// Aspis was just turned on in Safari.
    public static func turnedOn(from: ShieldLook, against categories: [ProtectionCategory]) -> ShieldMotion {
        var motion = update(from: from, against: categories)
        motion.swingBack(at: 2.3, as: .on)
        return motion
    }

    /// Someone switched blocking off: the shield is laid down and loses its colour.
    public static func switchedOff(from: ShieldLook) -> ShieldMotion {
        var motion = ShieldMotion(from: from)
        motion.phases = [
            Phase(kind: .open(from), start: 0, duration: 0.42),
            Phase(kind: .fall, start: 0.28, duration: 0.8),
            Phase(kind: .drain, start: 0.36, duration: 0.6),
            Phase(kind: .settle, start: 1.1, duration: 0.42),
            Phase(kind: .open(.switchedOff), start: 1.1, duration: 0.42, isBackwards: true)
        ]
        return motion
    }

    /// Someone switched blocking on again: the shield is taken up and lights up.
    public static func switchedOn(to look: ShieldLook, against categories: [ProtectionCategory] = []) -> ShieldMotion {
        var motion = ShieldMotion(from: .switchedOff, categories: categories)
        motion.phases = [
            Phase(kind: .open(.switchedOff), start: 0, duration: 0.42),
            Phase(kind: .drain, start: 0.3, duration: 0.45, isBackwards: true),
            Phase(kind: .raise, start: 0.26, duration: 0.72),
            Phase(kind: .open(look), start: 0.8, duration: 0.42, isBackwards: true),
            Phase(kind: .pulse, start: 0.98, duration: 0.65)
        ]
        return motion
    }

    public static func change(from: ShieldLook, to: ShieldLook, reduceMotion: Bool) -> ShieldMotion {
        var motion = ShieldMotion(from: from)
        motion.change(to: to, after: 0, reduceMotion: reduceMotion)
        return motion
    }

    /// When the shield that was taken up turns to its sign. Until then, it can still go on without it.
    var signTime: Double? {
        guard phases.contains(where: { $0.kind == .raise }) else { return nil }
        return phases.first { if case .open = $0.kind { $0.isBackwards } else { false } }?.start
    }

    /// Lets the shield that was taken up defend first, as in an update. Its sign comes with `finish`.
    mutating func postponeSign(at time: Double) {
        guard let signTime else { return }
        awaited = to
        phases.removeAll { $0.start >= signTime }
        let start = max(signTime, time)
        phases.append(Phase(kind: .lean, start: start, duration: 0.45))
        phases.append(Phase(kind: .defend, start: start + 0.45, duration: .infinity))
    }

    /// Ends an update. What is already in the air still hits, and even the shortest update shows a few hits.
    public mutating func finish(at time: Double, as look: ShieldLook) {
        guard let defence = phases.last, defence.duration == .infinity else { return }
        swingBack(at: max(defence.start + 0.9, time + ShieldThreat.flight + Self.calm), as: look)
    }

    /// Adds a change of the sign at the end, `delay` seconds later.
    public mutating func change(to look: ShieldLook, after delay: Double, reduceMotion: Bool) {
        phases.append(Phase(kind: reduceMotion ? .fade(to, look) : .change(to, look), start: (duration ?? 0) + delay, duration: 0.45))
    }

    // MARK: - Taking over

    /// What is left of the animation that was running when this one took over.
    private struct Takeover: Equatable, Sendable {
        /// When this one began, on its own clock. Not at 0, because it leaves out what the shield has done already.
        let start: Double
        /// How far the shield was from this animation's picture at that moment, and how fast it moved away from it.
        let offset, speed: ShieldFrame.Values
        let threats: [ShieldThreat]

        static let duration = 0.55
        private static let stiffness = 15.0

        /// A spring without overshoot, so that neither the place nor the speed of the shield jumps.
        func rest(at time: Double) -> ShieldFrame.Values {
            let time = time - start
            guard time < Self.duration else { return .zero }
            return (offset + (speed + offset * Self.stiffness) * time) * exp(-Self.stiffness * time)
        }
    }

    /// Lets this animation go on from the middle of another one, for example when someone switches back at once. It starts at
    /// its moment that looks most like what the shield shows now.
    /// - Returns: The time to start it at.
    public mutating func takeOver(from other: ShieldMotion, at time: Double) -> Double {
        let step = 1.0 / 120
        let now = other.frame(at: time).values
        var start = 0.0, distance = Double.infinity
        for index in 0...Int((duration ?? defence?.start ?? 0) / step) {
            let candidate = Double(index) * step
            let difference = (frame(at: candidate).values - now).length
            if difference < distance { (start, distance) = (candidate, difference) }
        }
        let speed = now - other.frame(at: time - step).values
        let ownSpeed = frame(at: start + step).values - frame(at: start).values
        takeover = Takeover(
            start: start,
            offset: now - frame(at: start).values,
            speed: (speed - ownSpeed) * (1 / step),
            threats: other.threats(at: time)
        )
        return start
    }

    private mutating func swingBack(at time: Double, as look: ShieldLook) {
        phases[phases.count - 1].duration = time - phases[phases.count - 1].start
        phases.append(Phase(kind: .lean, start: time, duration: 0.45, isBackwards: true))
        phases.append(Phase(kind: .open(look), start: time + 0.36, duration: 0.42, isBackwards: true))
        if look != .updateFailed, look != .switchedOff { phases.append(Phase(kind: .pulse, start: time + 0.55, duration: 0.65)) }
    }

    /// The look at the end, as far as it is known.
    public var to: ShieldLook { arrivals.last?.look ?? awaited ?? from }

    private var phaseEnd: Double { phases.map(\.end).max() ?? 0 }

    /// Nil while an update goes on.
    public var duration: Double? {
        let end = max(phaseEnd, takeover.map { $0.start + Takeover.duration } ?? 0)
        return end == .infinity ? nil : end
    }

    /// A new look that can be read from this time on.
    public struct Arrival: Equatable, Sendable {
        public let time: Double
        public let look: ShieldLook
        /// Whether it is the result of taking the hits, and not only a change of the sign.
        public let isResult: Bool
    }

    public var arrivals: [Arrival] {
        phases.compactMap { phase in
            switch phase.kind {
            case .open(let look) where phase.isBackwards: Arrival(time: phase.start + phase.duration / 2, look: look, isResult: true)
            case .change(_, let look), .fade(_, let look): Arrival(time: phase.start + phase.duration / 2, look: look, isResult: false)
            default: nil
            }
        }
    }

    // MARK: - Hits

    private var defence: Phase? { phases.first { $0.kind == .defend } }

    /// Whether threats fly at the shield, and nobody knows yet when that ends.
    var isDefending: Bool { phases.last?.duration == .infinity }

    public func hitTime(_ index: Int) -> Double? {
        guard let defence else { return nil }
        let time = defence.start + 0.05 + Double(index) * Self.hitInterval
        return time <= defence.end - Self.calm + 1e-9 ? time : nil
    }

    public func threats(at time: Double) -> [ShieldThreat] {
        ownThreats(at: time) + leavingThreats(at: time)
    }

    /// Those of the animation before this one. They fly on for a moment, and nothing jumps out of the picture.
    private func leavingThreats(at time: Double) -> [ShieldThreat] {
        guard let takeover, time - takeover.start < 0.3 else { return [] }
        let elapsed = max(0, time - takeover.start)
        return takeover.threats.map { threat in
            // Those that have not hit yet fade where they are, as the shield is no longer there to stop them.
            var leaving = ShieldThreat(id: threat.id, category: threat.category, target: threat.target,
                                       age: threat.age < 0 ? min(threat.age + elapsed, -0.001) : threat.age + elapsed)
            leaving.presence = threat.presence * (1 - elapsed / 0.3)
            return leaving
        }
    }

    private func ownThreats(at time: Double) -> [ShieldThreat] {
        guard let first = hitTime(0) else { return [] }
        let oldest = max(0, Int(((time - ShieldThreat.rebound - first) / Self.hitInterval).rounded(.up)))
        let newest = Int(((time + ShieldThreat.flight - first) / Self.hitInterval).rounded(.down))
        guard newest >= oldest else { return [] }
        let heights = [-0.45, 0.35, -0.05, 0.6, -0.62, 0.12]
        return (oldest...newest).compactMap { index in
            guard let hit = hitTime(index) else { return nil }
            let target = SIMD2(0.05 + 0.5 * Self.random(index, 1), heights[index % heights.count] + 0.1 * Self.random(index, 2))
            return ShieldThreat(id: index, category: categories[index % categories.count], target: target, age: time - hit)
        }
    }

    /// Always the same for the same threat, so that it keeps its path from one frame to the next.
    static func random(_ index: Int, _ salt: Int) -> Double {
        let value = sin(Double(index) * 127.1 + Double(salt) * 311.7) * 43758.5453
        return value - value.rounded(.down)
    }

    // MARK: - Frames

    /// Each phase that has started changes its own part of the picture, and leaves it as it is at its end.
    public func frame(at time: Double) -> ShieldFrame {
        var frame = ownFrame(at: time)
        if let takeover, time < takeover.start + Takeover.duration { frame.values += takeover.rest(at: time) }
        return frame
    }

    private func ownFrame(at time: Double) -> ShieldFrame {
        if time >= phaseEnd { return ShieldFrame(resting: to) }
        var frame = ShieldFrame(resting: from)
        let drains = phases.contains { $0.kind == .drain }
        for phase in phases where time > phase.start {
            let elapsed = part(time, phase.start, phase.end)
            switch phase.kind {
            case .open(let look):
                frame.open(look, phase.isBackwards ? 1 - elapsed : elapsed)
                if drains, look == .switchedOff { frame.gray = 1 } // Its colour comes and goes while it is round.
            case .lean:
                let amount = overshoot(elapsed)
                frame.lean(phase.isBackwards ? 1 - amount : amount)
            case .defend: break
            case .pulse: frame.pulse = 1 - elapsed
            case .drain: frame.gray = ease(phase.isBackwards ? 1 - elapsed : elapsed)
            case .fall:
                frame.lift = Self.ground * bounce(elapsed)
                frame.roll = -0.3 * pow(1 - elapsed, 2) * sin(elapsed * 4 * .pi)
            case .settle: frame.lift = Self.ground * (1 - ease(elapsed))
            case .raise:
                // It dips first, as something does that someone reaches for.
                frame.lift = elapsed < 0.25 ? -0.1 * pow(sin(elapsed * 4 * .pi), 2) : 0.34 * pow(sin((elapsed - 0.25) / 0.75 * .pi), 2)
                frame.roll = 0.22 * pow(1 - elapsed, 1.5) * sin(elapsed * 3 * .pi)
            case .change(let old, let new): frame.change(old, new, ease(elapsed))
            case .fade(let old, let new): frame.fade(old, new, elapsed)
            }
        }
        for threat in ownThreats(at: time) where threat.age >= 0 && threat.age < 0.6 {
            let push = exp(-9 * threat.age)
            frame.tilt -= 0.11 * push * sin(26 * threat.age)
            frame.shift -= 0.09 * push * sin(20 * threat.age)
        }
        return frame
    }
}

extension ShieldFrame {
    /// Everything that says how the shield looks, as numbers to calculate with.
    struct Values: Equatable, Sendable {
        /// Turns and moves.
        var place: SIMD8<Double>
        /// Shares between 0 and 1.
        var shares: SIMD8<Double>

        static let zero = Values(place: .zero, shares: .zero)

        /// The pulse is only light and does not count.
        var length: Double {
            var shares = shares
            shares[6] = 0
            return (place * place).sum() + (shares * shares).sum()
        }

        static func + (a: Values, b: Values) -> Values { Values(place: a.place + b.place, shares: a.shares + b.shares) }
        static func - (a: Values, b: Values) -> Values { a + b * -1 }
        static func * (a: Values, factor: Double) -> Values { Values(place: a.place * factor, shares: a.shares * factor) }
        static func += (a: inout Values, b: Values) { a = a + b }
    }

    var values: Values {
        get {
            Values(place: [tilt, shift, lift, roll, 0, 0, 0, 0], shares: [classic, tick, slash, exclamation, signOpacity, orange, pulse, gray])
        }
        set {
            (tilt, shift, lift, roll) = (newValue.place[0], newValue.place[1], newValue.place[2], newValue.place[3])
            let shares = newValue.shares.clamped(lowerBound: .zero, upperBound: .one)
            (classic, tick, slash, exclamation) = (shares[0], shares[1], shares[2], shares[3])
            (signOpacity, orange, pulse, gray) = (shares[4], shares[5], shares[6], shares[7])
        }
    }
}

private extension ShieldFrame {
    /// 0 is the classic shield, 1 the round one. The sign is the first to go, and the last to come when this runs backwards.
    mutating func open(_ look: ShieldLook, _ progress: Double) {
        classic = 1 - ease(part(progress, 0.05, 1))
        blend([(look, 1 - ease(part(progress, 0, 0.8)))])
    }

    mutating func lean(_ amount: Double) {
        tilt = ShieldMotion.lean * amount
        shift = ShieldMotion.sidestep * amount
    }

    mutating func change(_ old: ShieldLook, _ new: ShieldLook, _ progress: Double) {
        blend([(old, 1 - progress), (new, progress)])
        // A sign that comes from nothing or goes away fades, as there is nothing to turn it from or into.
        if old.sign == nil || new.sign == nil { only(old.sign ?? new.sign) }
    }

    mutating func fade(_ old: ShieldLook, _ new: ShieldLook, _ progress: Double) {
        change(old, new, progress)
        guard let first = old.sign, let last = new.sign else { return }
        only(progress < 0.5 ? first : last)
        if first != last { signOpacity = abs(2 * progress - 1) }
    }

    private mutating func blend(_ looks: [(look: ShieldLook, amount: Double)]) {
        func amount(_ has: (ShieldLook) -> Bool) -> Double { looks.reduce(0) { $0 + (has($1.look) ? $1.amount : 0) } }
        tick = amount { $0.sign == .tick }
        slash = amount { $0.sign == .slash }
        exclamation = amount { $0.sign == .exclamation }
        signOpacity = 1 - amount { $0.sign == nil }
        orange = amount { $0 == .updateFailed }
        gray = amount { $0 == .unknown || $0 == .switchedOff }
    }

    private mutating func only(_ sign: ShieldLook.Sign?) {
        tick = sign == .tick ? 1 : 0
        slash = sign == .slash ? 1 : 0
        exclamation = sign == .exclamation ? 1 : 0
    }
}

// MARK: - Easing

private func unit(_ value: Double) -> Double { min(1, max(0, value)) }

/// How much of the way from `start` to `end` is done.
private func part(_ value: Double, _ start: Double, _ end: Double) -> Double { unit((value - start) / (end - start)) }

private func ease(_ x: Double) -> Double { x < 0.5 ? 4 * x * x * x : 1 - pow(2 - 2 * x, 3) / 2 }

/// Falls to 1 and bounces twice.
private func bounce(_ x: Double) -> Double {
    if x < 0.45 { return pow(x / 0.45, 2) }
    if x < 0.8 { return 1 - 0.28 * (1 - pow((x - 0.625) / 0.175, 2)) }
    return 1 - 0.07 * (1 - pow((x - 0.9) / 0.1, 2))
}

/// Goes a little too far and comes back.
private func overshoot(_ x: Double) -> Double { 1 + 2.2 * pow(x - 1, 3) + 1.2 * pow(x - 1, 2) }
