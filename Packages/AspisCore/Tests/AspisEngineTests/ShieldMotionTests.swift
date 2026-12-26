// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

@testable import AspisCore
import Foundation
import Testing

@Suite("Shield on the home screen")
struct ShieldMotionTests {
    private let everything = ProtectionCategory.allCases

    /// Times from just before the animation to just after it, 120 a second.
    private func times(_ duration: Double) -> [Double] { (-10...Int(duration * 120) + 10).map { Double($0) / 120 } }

    private func finishedUpdate(at time: Double, as look: ShieldLook, from: ShieldLook = .on) -> ShieldMotion {
        var motion = ShieldMotion.update(from: from, against: everything)
        motion.finish(at: time, as: look)
        return motion
    }

    @Test("Every animation starts and ends as a shield at rest", arguments: ShieldLook.allCases, ShieldLook.allCases)
    func startsAndEndsAtRest(from: ShieldLook, to: ShieldLook) throws {
        let motions = [
            ShieldMotion.change(from: from, to: to, reduceMotion: false),
            ShieldMotion.change(from: from, to: to, reduceMotion: true),
            finishedUpdate(at: 3, as: to, from: from)
        ] + (from == to ? [] : to == .switchedOff ? [.switchedOff(from: from)] : from == .switchedOff ? [.switchedOn(to: to)] : [])
        for motion in motions {
            let duration = try #require(motion.duration)
            #expect(motion.frame(at: 0) == ShieldFrame(resting: from))
            #expect(motion.frame(at: duration) == ShieldFrame(resting: to))
            #expect(motion.threats(at: duration).allSatisfy { $0.placement(edge: 3).opacity < 1 })
        }
    }

    @Test("Nothing jumps from one frame to the next")
    func isSmooth() throws {
        var motions = [ShieldMotion.turnedOn(from: .off, against: everything), .turnedOn(from: .partlyOn, against: everything)]
        for look in ShieldLook.allCases { motions.append(finishedUpdate(at: 2.4, as: look)) }
        motions.append(failedUpdate(at: 2.4))
        for look in ShieldLook.allCases where look != .switchedOff { motions += [.switchedOff(from: look), .switchedOn(to: look)] }
        for from in ShieldLook.allCases {
            for to in ShieldLook.allCases { motions.append(.change(from: from, to: to, reduceMotion: false)) }
        }
        for motion in motions {
            let frames = times(try #require(motion.duration)).map(motion.frame)
            for (a, b) in zip(frames, frames.dropFirst()) {
                #expect(isSmooth(a, b), "\(motion.phases)")
            }
        }
    }

    private func isSmooth(_ a: ShieldFrame, _ b: ShieldFrame) -> Bool {
        func visible(_ frame: ShieldFrame) -> [Double] {
            [frame.tilt, frame.shift, frame.lift, frame.roll, frame.classic, frame.orange, frame.gray]
                + [frame.tick, frame.slash, frame.exclamation].map { $0 * frame.signOpacity }
        }
        return zip(visible(a), visible(b)).allSatisfy { abs($0 - $1) < 0.12 }
    }

    @Test("Switching back at any moment goes on from what the shield shows, and is over sooner", arguments: [true, false])
    func takesOver(isGoingOff: Bool) throws {
        let first = isGoingOff ? ShieldMotion.switchedOff(from: .on) : .switchedOn(to: .on)
        let duration = try #require(first.duration)
        for time in stride(from: 0, through: duration, by: 0.05) {
            var second = isGoingOff ? ShieldMotion.switchedOn(to: .on) : .switchedOff(from: .on)
            let full = try #require(second.duration)
            let start = second.takeOver(from: first, at: time)
            #expect(isSmooth(first.frame(at: time), second.frame(at: start)))
            let end = try #require(second.duration)
            #expect(end - start <= full + 0.01)
            if time < 0.1 { #expect(end - start < 0.7) } // It has hardly left, so it is back at once.
            let frames = stride(from: start, through: end + 0.1, by: 1.0 / 120).map(second.frame)
            #expect(zip(frames, frames.dropFirst()).allSatisfy(isSmooth), "\(time)")
            #expect(frames.last == ShieldFrame(resting: isGoingOff ? .on : .switchedOff))
        }
    }

    @Test("A shield that is taken up can defend before it shows its sign, without a jump", arguments: [0.5, 0.8, 0.86])
    func postponedSign(at time: Double) throws {
        let plain = ShieldMotion.switchedOn(to: .on, against: everything)
        var motion = plain
        motion.postponeSign(at: time)
        #expect(motion.isDefending && motion.to == .on && motion.duration == nil)
        #expect(isSmooth(plain.frame(at: max(time, 0.8)), motion.frame(at: max(time, 0.8))))
        motion.finish(at: 3, as: .on)
        let end = try #require(motion.duration)
        let frames = times(end).map(motion.frame)
        #expect(zip(frames, frames.dropFirst()).allSatisfy(isSmooth))
        #expect(times(3).map(motion.frame).allSatisfy { $0.tick * $0.signOpacity < 0.01 })
        #expect(motion.frame(at: end) == ShieldFrame(resting: .on))
        #expect(motion.arrivals.map(\.look) == [.on])
    }

    @Test("Switching off during an update lays the shield down at once, and what flew at it fades")
    func takesOverFromUpdate() throws {
        let update = ShieldMotion.update(from: .on, against: everything)
        var off = ShieldMotion.switchedOff(from: .on)
        let start = off.takeOver(from: update, at: 5)
        #expect(off.threats(at: start).map(\.id) == update.threats(at: 5).map(\.id))
        #expect(off.threats(at: start + 0.2).allSatisfy { $0.placement(edge: 3).opacity < 0.4 })
        #expect(off.threats(at: start + 0.4).isEmpty)
        let frames = stride(from: start, through: try #require(off.duration), by: 1.0 / 120).map(off.frame)
        #expect(isSmooth(update.frame(at: 5), frames[0]))
        #expect(zip(frames, frames.dropFirst()).allSatisfy(isSmooth))
    }

    @Test("Reduced motion only fades: no round shield, no tilt, no threats, no mixed signs")
    func reducedMotion() throws {
        for from in ShieldLook.allCases {
            for to in ShieldLook.allCases {
                let motion = ShieldMotion.change(from: from, to: to, reduceMotion: true)
                for time in times(try #require(motion.duration)) {
                    let frame = motion.frame(at: time)
                    #expect(frame.classic == 1 && frame.tilt == 0 && frame.shift == 0 && frame.pulse == 0)
                    #expect([frame.tick, frame.slash, frame.exclamation].allSatisfy { $0 == 0 || $0 == 1 })
                    #expect(motion.threats(at: time).isEmpty)
                }
            }
        }
    }

    @Test("An update goes on until it is finished")
    func updateGoesOn() {
        let motion = ShieldMotion.update(from: .on, against: everything)
        #expect(motion.duration == nil)
        let frame = motion.frame(at: 60)
        #expect(frame.classic == 0 && frame.tick == 0 && frame.tilt > 0.5)
        #expect(!motion.threats(at: 60).isEmpty)
    }

    @Test("A long update keeps the shield tilted and under attack, and swings back only at its end", arguments: [30.0, 600.0])
    func longUpdate(end: Double) throws {
        let running = ShieldMotion.update(from: .on, against: everything)
        var hits = 0
        for time in stride(from: 1.5, to: end, by: 1.0 / 60) {
            let frame = running.frame(at: time)
            #expect(frame.classic == 0 && frame.pulse == 0 && abs(frame.tilt - ShieldMotion.lean) < 0.2)
            let threats = running.threats(at: time)
            #expect(threats.contains { $0.age < 0 } && threats.contains { $0.age >= 0 })
            #expect(threats.count < 10) // It must not get slower the longer it takes.
            hits += threats.count { $0.age >= 0 && $0.age < 1.0 / 60 }
        }
        #expect(Double(hits) > (end - 1.5) * 4)

        let finished = finishedUpdate(at: end, as: .on)
        #expect(finished.frame(at: end) == running.frame(at: end))
        #expect(try #require(finished.arrivals.first).time > end)
        #expect(try #require(finished.duration) < end + 2.5)
    }

    @Test("Finishing an update lets what is in the air land, and adds nothing", arguments: [0.0, 0.3, 1.1, 2.0, 7.77])
    func finishKeepsThreatsInTheAir(time: Double) throws {
        let running = ShieldMotion.update(from: .on, against: everything)
        let finished = finishedUpdate(at: time, as: .on)
        #expect(finished.threats(at: time).map(\.id) == running.threats(at: time).map(\.id))
        #expect(finished.frame(at: time) == running.frame(at: time))
        let swing = try #require(finished.phases.first { $0.kind == .defend }?.end)
        #expect(finished.threats(at: swing).allSatisfy { $0.age > 0 })
        #expect(finished.hitTime(1) != nil) // Even the shortest one shows more than one hit.
    }

    private func failedUpdate(at time: Double) -> ShieldMotion {
        var motion = finishedUpdate(at: time, as: .updateFailed)
        motion.change(to: .on, after: 4, reduceMotion: false)
        return motion
    }

    @Test("A failed update shows the orange warning for a while and then goes back to the state")
    func warningGoesAway() throws {
        let motion = failedUpdate(at: 2)
        #expect(motion.arrivals.map(\.look) == [.updateFailed, .on])
        #expect(motion.arrivals.map(\.isResult) == [true, false])
        let shown = motion.arrivals[0].time + 1
        for time in stride(from: shown, to: shown + 3, by: 0.1) {
            #expect(motion.frame(at: time) == ShieldFrame(resting: .updateFailed))
        }
        #expect(motion.frame(at: try #require(motion.duration)) == ShieldFrame(resting: .on))
    }

    @Test("Closing is opening backwards")
    func phasesRunBackwards() throws {
        let motion = finishedUpdate(at: 2, as: .on)
        let opening = try #require(motion.phases.first), closing = try #require(motion.phases.last { $0.kind == .open(.on) })
        #expect(closing.isBackwards && closing.duration == opening.duration)
        for step in 1..<20 {
            let time = opening.duration * Double(step) / 20
            let a = motion.frame(at: opening.start + time), b = motion.frame(at: closing.end - time)
            #expect(abs(a.classic - b.classic) < 1e-9 && abs(a.tick - b.tick) < 1e-9)
        }
    }

    @Test("A failed update has no pulse, and nothing else is orange")
    func onlyFailureIsOrange() throws {
        let failed = finishedUpdate(at: 2, as: .updateFailed), good = finishedUpdate(at: 2, as: .on)
        let all = times(try #require(failed.duration))
        #expect(all.allSatisfy { failed.frame(at: $0).pulse == 0 })
        #expect(all.contains { good.frame(at: $0).pulse > 0 })
        #expect(ShieldFrame(resting: .updateFailed).orange == 1)
        #expect(ShieldLook.allCases.filter { ShieldFrame(resting: $0).orange > 0 } == [.updateFailed])
    }

    @Test("Only what is switched on flies at the shield")
    func onlyEnabledCategories() {
        let motion = ShieldMotion.update(from: .on, against: [.trackers, .popups])
        let seen = Set(times(6).flatMap { motion.threats(at: $0).map(\.category) })
        #expect(seen == [.trackers, .popups])
        #expect(!ShieldMotion.update(from: .on, against: []).threats(at: 3).isEmpty)
    }

    @Test("Threats hit the shield, and stay in the picture until they do")
    func threatsHitTheShield() {
        let motion = ShieldMotion.update(from: .on, against: everything)
        for time in times(20) {
            for threat in motion.threats(at: time) {
                let place = threat.placement(edge: 2.8)
                #expect(place.position.x > -0.6)
                #expect((0...1).contains(place.opacity) && place.scale > 0)
                #expect((threat.target.x * threat.target.x + threat.target.y * threat.target.y).squareRoot() < ShieldArt.faceRadius)
            }
        }
    }

    @Test("Switched off, the shield falls and loses its colour; switched on, it rises, lights up and pulses")
    func switching() throws {
        let off = ShieldMotion.switchedOff(from: .on), on = ShieldMotion.switchedOn(to: .on)
        let offFrames = times(try #require(off.duration)).map(off.frame), onFrames = times(try #require(on.duration)).map(on.frame)
        #expect(offFrames.map(\.lift).min()! == ShieldMotion.ground && offFrames.allSatisfy { $0.lift <= 0 && $0.pulse == 0 })
        #expect(onFrames.map(\.lift).max()! > 0.3 && onFrames.contains { $0.pulse > 0.5 })
        // Never both a tick and grey, which would say two things at once.
        #expect((offFrames + onFrames).allSatisfy { $0.tick * $0.signOpacity < 0.3 || $0.gray < 0.3 })
        #expect(try #require(off.duration) < 1.7 && #require(on.duration) < 1.7)
        #expect(off.arrivals.map(\.look) == [.switchedOff] && on.arrivals.map(\.look) == [.on])
        #expect(ShieldFrame(resting: .switchedOff).gray == 1 && ShieldFrame(resting: .switchedOff).slash == 1)
    }

    /// Angles in degrees with their time in seconds. Returns how many nods there were.
    private func nods(_ moves: (Double, Double)...) -> Int {
        var gesture = HingeGesture()
        return moves.count { gesture.move(to: $0.0, at: $0.1) }
    }

    @Test("Closing the hinge a little and opening it again at once is a nod, and nothing else is")
    func hinge() {
        #expect(nods((180, 0), (165, 5), (140, 5.1), (120, 5.3), (150, 5.5), (175, 5.7)) == 1)
        #expect(nods((180, 0), (130, 5), (180, 5.4)) == 1) // One report on the way is enough.
        #expect(nods((180, 0), (130, 1), (180, 1.4), (130, 2), (180, 2.4)) == 2)
        #expect(nods((180, 0), (155, 5), (180, 5.2)) == 0) // It only trembled.
        #expect(nods((180, 0), (110, 5), (110, 9), (180, 9.4)) == 0) // It stood on a table.
        #expect(nods((180, 0), (120, 5), (20, 5.3), (180, 5.9)) == 0) // It was closed.
        #expect(nods((0, 0), (90, 0.2), (180, 0.4)) == 0) // It was opened.
        #expect(nods((110, 0), (90, 0.2), (180, 0.4)) == 0)
    }

    @Test("The shield leans with the hinge, but not on a phone that is closed or was opened only halfway")
    func hingeLean() {
        func lean(_ angles: Double...) -> Double {
            var gesture = HingeGesture()
            for angle in angles { _ = gesture.move(to: angle, at: 0) }
            return gesture.lean
        }
        #expect(lean(180) == 0 && lean(180, 150) == 0.5 && lean(180, 100) == 1 && lean(180, 150, 180) == 0)
        #expect(lean(0) == 0 && lean(0, 110) == 0 && lean(180, 120, 30) == 0 && lean(180, 30, 110) == 0)
    }

    /// The artwork is not under the GPL (ARTWORK.md), so a copy of Aspis may come without these files.
    private static let repository = URL(filePath: #filePath).appending(path: "../../../../..").standardized
    private static let laurelFile = repository.appending(path: "Aspis/ShieldLaurel.json")
    private static let iconScript = repository.appending(path: "scripts/generate-app-icon.swift")

    @Test("The laurel can be read", .enabled(if: FileManager.default.fileExists(atPath: laurelFile.path)))
    func laurel() {
        let laurel = ShieldLaurel(contentsOf: Self.laurelFile)
        #expect(!laurel.branch.isEmpty && !laurel.leafShade.isEmpty && !laurel.tie.isEmpty && !laurel.tieShade.isEmpty)
        let points = (laurel.branch + laurel.leafShade + laurel.tie + laurel.tieShade).flatMap { $0 }
        #expect(points.allSatisfy { ($0.x * $0.x + $0.y * $0.y).squareRoot() < ShieldArt.faceRadius })
    }

    @Test("Without its file the shield has no laurel, and nothing else happens")
    func noLaurel() throws {
        let damaged = FileManager.default.temporaryDirectory.appending(path: "laurel-\(UUID().uuidString).json")
        try Data("{\"branch\": \"0.1 | x\"".utf8).write(to: damaged)
        defer { try? FileManager.default.removeItem(at: damaged) }
        for file in [nil, URL(filePath: "/nowhere.json"), damaged] {
            #expect(ShieldLaurel(contentsOf: file).branch.isEmpty)
        }
    }

    @Test("The moving shield has the colours and sizes of the icon", .enabled(if: FileManager.default.fileExists(atPath: iconScript.path)),
          arguments: AppTheme.allCases)
    func colours(theme: AppTheme) throws {
        let script = try String(contentsOf: Self.iconScript, encoding: .utf8)
        let start = try #require(script.range(of: "Palette(name: \"\(theme.rawValue.capitalized)\""))
        let palette = script[start.upperBound...].prefix(400)
        func hex(_ colour: ShieldColor) -> String {
            let parts = [colour.rgb.x, colour.rgb.y, colour.rgb.z].map { String(format: "%02X", Int(($0 * 255).rounded())) }
            return "\"#\(parts.joined())\""
        }
        let shield = ShieldPalette(theme: theme)
        for (part, tones) in [("face", shield.face), ("dome", shield.dome), ("metal", shield.metal), ("darkMetal", shield.darkMetal)] {
            #expect(palette.contains("\(part): (\(hex(tones.top)), \(hex(tones.bottom)))"), "\(part)")
        }
        #expect(palette.contains("ink: \(hex(shield.ink))"))
        for (name, size) in [("face", ShieldArt.faceRadius), ("dome", ShieldArt.domeRadius), ("boss", ShieldArt.bossRadius)] {
            #expect(script.contains("let \(name)Radius = \(size)\n"))
        }
    }
}
