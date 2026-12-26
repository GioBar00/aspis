// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
import Observation

/// Decides which animation the shield shows, and when. The window and the menu bar panel share one, so both show the same.
@Observable
@MainActor
public final class ShieldPlayer {
    /// What the shield says when nothing moves.
    public private(set) var look = ShieldLook.unknown
    public private(set) var motion: ShieldMotion?
    public private(set) var startedAt = Date.now
    /// What the shield said before Aspis was turned on, until the tick arrives. The text waits too, so both say the same.
    public private(set) var turningOnFrom: ShieldLook?
    /// Counted up for the iPhone's haptics.
    public private(set) var hits = 0
    public private(set) var results = 0

    private static let warningTime = 4.0
    /// Whether an update is shown.
    public private(set) var isUpdating = false
    /// The update is done, and the shield swings back to say so.
    private var isAwaitingSign = false
    /// Until the shield has its sign again. Text and button wait for that, so that all three always agree.
    public var isShowingUpdate: Bool { isUpdating || isAwaitingSign }
    /// Whether someone asked for the update that is shown. Only then does the iPhone tap along.
    private var isAskedFor = false
    private var isQuiet = false
    private var isNew = true
    private var current = ShieldLook.unknown
    private var categories: [ProtectionCategory] = []
    private var playback: Task<Void, Never>?
    private var taps: Task<Void, Never>?
    private var watch: Task<Void, Never>?
    /// Whether the work that `watch` follows still goes on.
    private var isFollowedWorkGoingOn: (@MainActor () -> Bool)?

    /// What the shield last said. iOS may close Aspis while its switches are turned on in Safari's settings, so this has
    /// to outlast the app.
    private var lastSeen: ShieldLook? {
        get { Self.lastSeen(in: memory) }
        set { memory.set(newValue?.rawValue, forKey: Self.memoryKey) }
    }

    @ObservationIgnored private let memory: UserDefaults
    private static let memoryKey = "aspis.lastSeenShield"

    /// - Parameter memory: Tests have one each, because they run at the same time.
    public init(memory: UserDefaults = .standard) { self.memory = memory }

    public static func lastSeen(in memory: UserDefaults = .standard) -> ShieldLook? {
        memory.string(forKey: memoryKey).flatMap(ShieldLook.init)
    }

    /// Call when the state in Safari changes and when the home screen appears. `isWatched` is false while nobody can
    /// see the screen: the animation for turning Aspis on then waits.
    public func show(_ state: ShieldLook, categories: [ProtectionCategory], isWatched: Bool, reduceMotion: Bool) {
        self.categories = categories
        current = state
        if isNew, state != .unknown, state != .on || (lastSeen ?? .on) == .on {
            // A new window: nothing has changed, so nothing moves.
            look = state
            lastSeen = state
        }
        isNew = false
        // Other changes wait for the end of what is shown. Switching blocking does not: whoever taps wants to see it happen,
        // also when they tap again at once.
        let isSwitched = (state == .switchedOff) != (destination == .switchedOff)
        if !isUpdating && playback == nil || isSwitched && (!reduceMotion || motion == nil) {
            settle(isWatched: isWatched, reduceMotion: reduceMotion)
        }
    }

    /// What the shield says once it has come to rest.
    private var destination: ShieldLook { motion?.to ?? look }

    /// Shows the update someone asked for, for as long as it takes. Returns when the work is done; the animation ends a
    /// little later.
    public func update(reduceMotion: Bool, _ work: @MainActor () async -> Bool) async {
        guard !isAskedFor else { return }
        isAskedFor = true
        defer { isAskedFor = false }
        if isUpdating {
            // The shield already blocks for an update that Aspis started. It goes on until this one is done too.
            _ = await work()
        } else {
            await showUpdate(reduceMotion: reduceMotion, work)
        }
    }

    /// Shows work on the rules that nobody asked for with the button: automatic updates, Siri, a list or a switch that
    /// changed. Call it when such work starts; more calls change nothing.
    /// - Parameters:
    ///   - delay: Work that is over sooner is not shown.
    ///   - worked: Asked at the end, with whether someone asked for an update meanwhile.
    public func follow(
        reduceMotion: Bool,
        delay: Duration = .milliseconds(400),
        while isWorking: @escaping @MainActor () -> Bool,
        worked: @escaping @MainActor (_ isAskedFor: Bool) -> Bool
    ) {
        guard watch == nil, isWorking() else { return }
        isFollowedWorkGoingOn = isWorking
        // A shield that already defends for this work needs its end, even if the work is over by now.
        let isNeeded = { isWorking() || self.motion?.isDefending == true }
        watch = Task {
            defer { (watch, isFollowedWorkGoingOn) = (nil, nil) }
            try? await Task.sleep(for: delay)
            // Another animation ends first, and nothing would bounce off a shield that is down.
            while isUpdating || playback != nil || current == .switchedOff {
                guard isNeeded() else { return }
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard isNeeded() else { return }
            await showUpdate(reduceMotion: reduceMotion) {
                // One change is often two pieces of work, with a short gap between them.
                var idle = 0
                while idle < 6 {
                    try? await Task.sleep(for: .milliseconds(50))
                    idle = isWorking() ? 0 : idle + 1
                }
                return worked(isAskedFor)
            }
        }
    }

    private func showUpdate(reduceMotion: Bool, _ work: @MainActor () async -> Bool) async {
        isUpdating = true
        // Someone turned blocking on, and the shield went over from rising to defending. It goes on, and says when it is done.
        let isTurningOn = motion?.isDefending == true
        if reduceMotion {
            stop()
        } else if !isTurningOn {
            start(.update(from: look, against: categories), isQuiet: !isAskedFor)
        }
        let worked = await work()
        isUpdating = false
        // Someone switched blocking meanwhile, and that animation goes to the state by itself.
        guard playback == nil else { return }
        isQuiet = !isAskedFor && !isTurningOn

        // The old rules still protect, so the warning goes away again. The text below the button stays.
        if reduceMotion {
            if !worked, current != .switchedOff {
                var warning = ShieldMotion.change(from: look, to: .updateFailed, reduceMotion: true)
                warning.change(to: current, after: Self.warningTime, reduceMotion: true)
                start(warning)
            }
        } else if motion?.isDefending == true {
            motion?.finish(at: Date.now.timeIntervalSince(startedAt), as: worked ? current : .updateFailed)
            if !worked { motion?.change(to: current, after: Self.warningTime, reduceMotion: false) }
        }
        isAwaitingSign = motion?.arrivals.isEmpty == false
        playOut(reduceMotion: reduceMotion)
    }

    /// Goes to the current state.
    private func settle(isWatched: Bool, reduceMotion: Bool) {
        let look = destination
        guard current != .unknown else {
            if look != .unknown { play(.change(from: look, to: .unknown, reduceMotion: reduceMotion), reduceMotion) }
            return
        }
        let before = lastSeen
        if current != look, current == .switchedOff || look == .switchedOff || before == .switchedOff {
            guard isWatched || current == .switchedOff else { return }
            lastSeen = current
            if reduceMotion || (current == .switchedOff && look == .unknown) {
                play(.change(from: look, to: current, reduceMotion: reduceMotion), reduceMotion)
            } else if current == .switchedOff {
                play(.switchedOff(from: look), reduceMotion)
            } else {
                play(.switchedOn(to: current, against: categories), reduceMotion)
            }
            return
        }
        if current == .on, look != .on, let before, before != .on {
            guard isWatched else { return }
            lastSeen = current
            if reduceMotion {
                play(.change(from: before, to: .on, reduceMotion: true), reduceMotion)
            } else {
                // The screen is still sliding in when someone comes back from Settings.
                play(.turnedOn(from: before, against: categories), reduceMotion, delay: 0.4)
                turningOnFrom = before
            }
            return
        }
        lastSeen = current
        if look != current { play(.change(from: look, to: current, reduceMotion: reduceMotion), reduceMotion) }
    }

    private func play(_ motion: ShieldMotion, _ reduceMotion: Bool, delay: Double = 0) {
        start(motion, delay: delay)
        playOut(reduceMotion: reduceMotion)
    }

    /// Goes along with a motion whose end is known, and then to the state, which may have changed meanwhile.
    private func playOut(reduceMotion: Bool) {
        playback = Task {
            if let signTime = motion?.signTime {
                await sleep(until: signTime)
                guard !Task.isCancelled else { return }
                if isUpdating || isFollowedWorkGoingOn?() == true { return defendBeforeSign() }
            }
            for arrival in motion?.arrivals ?? [] {
                await sleep(until: arrival.time)
                guard !Task.isCancelled else { return }
                look = arrival.look
                turningOnFrom = nil
                isAwaitingSign = false
                if arrival.isResult, !isQuiet { results += 1 }
            }
            await sleep(until: motion?.duration ?? 0)
            guard !Task.isCancelled else { return }
            motion = nil
            playback = nil
            if isUpdating, current == look, current != .switchedOff, !reduceMotion {
                start(.update(from: look, against: categories), isQuiet: !isAskedFor) // It was switched off and on meanwhile.
            } else {
                settle(isWatched: true, reduceMotion: reduceMotion)
            }
        }
    }

    /// Safari does not have the rules yet. A tick now, followed by an update, would look as if Aspis were done twice.
    private func defendBeforeSign() {
        motion?.postponeSign(at: Date.now.timeIntervalSince(startedAt))
        look = current // It has its colour again, and the words say that the protection is being updated.
        isAwaitingSign = true
        playback = nil
    }

    /// Whatever moves now goes over into it without a jump.
    private func start(_ motion: ShieldMotion, delay: Double = 0, isQuiet: Bool = false) {
        let running = self.motion, time = Date.now.timeIntervalSince(startedAt)
        stop()
        self.isQuiet = isQuiet
        var motion = motion
        let skipped = running.map { motion.takeOver(from: $0, at: time) } ?? 0
        startedAt = .now + delay - skipped
        self.motion = motion
        #if os(iOS)
        guard !isQuiet else { return }
        taps = Task {
            // A long update would otherwise buzz all the time.
            for index in 0..<6 {
                guard let time = self.motion?.hitTime(index) else { return }
                await sleep(until: time)
                guard !Task.isCancelled, self.motion?.hitTime(index) != nil else { return }
                hits += 1
            }
        }
        #endif
    }

    private func stop() {
        playback?.cancel()
        playback = nil
        taps?.cancel()
        motion = nil
        turningOnFrom = nil
        isAwaitingSign = false
    }

    private func sleep(until time: Double) async {
        try? await Task.sleep(for: .seconds(max(0, time - Date.now.timeIntervalSince(startedAt))))
    }
}
