// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisModel
import Foundation
import Observation

/// One switch Safari shows for Aspis: a content blocker or Aspis: Extra.
public enum SafariSwitch: String, Codable, CaseIterable, Sendable {
    case ads, privacy, security, annoyances, custom
    case extra

    public init(_ slot: ContentBlockerSlot) {
        self = switch slot {
        case .ads: .ads
        case .privacy: .privacy
        case .security: .security
        case .annoyances: .annoyances
        case .custom: .custom
        }
    }

    /// `nil` for Aspis: Extra.
    public var slot: ContentBlockerSlot? { ContentBlockerSlot(rawValue: rawValue) }

    /// The name in Safari's settings, which is the same in every language.
    public var name: String { slot?.displayName ?? "Aspis: Extra" }
}

public enum SafariProtection: Sendable {
    /// `checking`: Safari has never answered yet. `unknown`: it does not say, which means neither on nor off.
    case checking, unknown, off, partlyOn, on
}

/// What Safari said about Aspis's switches in one check.
public struct SafariSwitches: Equatable, Sendable {
    /// Without Aspis: Extra where an app cannot ask about it (before iOS 26.2).
    public let states: [SafariSwitch: SlotExtensionState]

    public init(_ states: [SafariSwitch: SlotExtensionState]) {
        self.states = states
    }

    public var saysWhetherExtraIsOn: Bool { states[.extra] != nil }

    /// In the order of Safari's settings.
    public var turnedOn: [SafariSwitch] { SafariSwitch.allCases.filter { states[$0] == .enabled } }
    public var turnedOff: [SafariSwitch] { SafariSwitch.allCases.filter { states[$0] == .disabled } }

    /// `on` only if Safari said so for every switch it was asked about.
    public var protection: SafariProtection {
        if states.isEmpty || turnedOn.count + turnedOff.count < states.count { return .unknown }
        if turnedOff.isEmpty { return .on }
        // Aspis: Extra alone blocks next to nothing.
        return turnedOn.contains { $0 != .extra } ? .partlyOn : .off
    }
}

extension AspisConfiguration {
    /// Remembers which switches were on, so that Aspis can tell a switch that went off from one that was never turned
    /// on. Returns whether anything changed.
    @discardableResult
    public mutating func remember(_ switches: SafariSwitches) -> Bool {
        let before = self
        safariSwitchesSeenOn.formUnion(switches.turnedOn)
        // Aspis: Extra reports this again when it runs. Until then nobody knows, because Safari forgets on which
        // websites it may run when it forgets the switch.
        if switches.states[.extra] == .disabled { extraRunsOnEveryWebsite = false }
        return self != before
    }

    /// Switches that were on before and are off now.
    public func switchesGoneOff(in switches: SafariSwitches?) -> [SafariSwitch] {
        switches?.turnedOff.filter(safariSwitchesSeenOn.contains) ?? []
    }
}

/// The state of Safari's switches as the app shows it. Safari tells no one when they change, so Aspis asks again and again.
///
/// Its last answer stays on the screen while Aspis asks, because it is nearly always still true, and a page that turns grey
/// for a second looks broken. But it stays only for a while: `isAsking` says that it is not confirmed yet, and without an
/// answer the state becomes `unknown`, so that Aspis never goes on saying that everything is on when nobody knows.
@Observable
@MainActor
public final class SafariSwitchMonitor {
    /// Safari's last answer. `nil` before the first one, and when Safari has not answered for too long.
    public private(set) var switches: SafariSwitches?
    /// Safari takes longer than usual to confirm what `switches` says.
    public private(set) var isAsking = false
    /// Safari has not answered for so long that its last answer no longer counts.
    public private(set) var isSilent = false

    public struct Timing: Sendable {
        /// How long an answer counts. Longer than the pause between two checks.
        var validity = Duration.seconds(15)
        /// How long an answer that is too old stays without a sign that Aspis is asking. Safari mostly answers within a
        /// quarter of a second.
        var patience = Duration.milliseconds(700)
        /// How long after that Aspis gives up. Enough for a second question if the first one got lost.
        var limit = Duration.seconds(8)
        /// Before Aspis asks again when Safari's answer was an error, as now and then when an app wakes up.
        var pause = Duration.milliseconds(300)

        public init() {}
    }

    @ObservationIgnored private let coordinator: any SafariBlockerCoordinating
    @ObservationIgnored private let timing: Timing
    @ObservationIgnored private let memory: UserDefaults?
    @ObservationIgnored private var lastAnswer: SafariSwitches?
    @ObservationIgnored private var answeredAt: ContinuousClock.Instant?
    @ObservationIgnored private var silentSince: ContinuousClock.Instant?
    @ObservationIgnored private var checks = 0
    @ObservationIgnored private var wait: Task<Void, Never>?

    /// - Parameter memory: Where the last answer is kept for the next launch.
    public init(coordinator: any SafariBlockerCoordinating, memory: UserDefaults? = nil, timing: Timing = Timing()) {
        self.coordinator = coordinator
        self.memory = memory
        self.timing = timing
        lastAnswer = memory.flatMap(SafariSwitches.init(rememberedIn:))
        switches = lastAnswer
    }

    public var protection: SafariProtection { isSilent ? .unknown : switches?.protection ?? .checking }

    /// Forgets how long Safari has been silent. Call when Aspis goes to the background, because iOS stops the app there but
    /// not the clock, and when someone looks again after a while.
    /// - Parameter onlyIfOld: Does nothing unless Safari has been silent for a while.
    public func startOver(onlyIfOld: Bool = false) {
        if onlyIfOld {
            guard let silentSince, .now - silentSince >= timing.validity else { return }
        }
        checks += 1 // An answer that is still on its way is from before, too.
        endWait()
        guard isSilent else { return }
        isSilent = false
        silentSince = nil
        switches = lastAnswer
    }

    /// Asks Safari until it answers for every switch or Aspis gives up. If two checks overlap, the one that started last
    /// counts. Returns the answer, or `nil` if there was none.
    @discardableResult
    public func check() async -> SafariSwitches? {
        checks += 1
        let check = checks
        if wait == nil { startWait() }
        var answer = await coordinator.switches()
        while answer.protection == .unknown, check == checks, !isSilent, !Task.isCancelled {
            try? await Task.sleep(for: timing.pause)
            guard check == checks, !Task.isCancelled else { break }
            answer = await coordinator.switches()
        }
        guard check == checks else { return nil }
        endWait()
        guard answer.protection != .unknown else {
            if isSilent, switches != answer { switches = answer } // For the page that shows every switch.
            return nil
        }
        answeredAt = .now
        silentSince = nil
        if isSilent { isSilent = false }
        if switches != answer { switches = answer }
        if lastAnswer != answer {
            lastAnswer = answer
            if let memory { answer.remember(in: memory) }
        }
        return answer
    }

    private func startWait() {
        let age = answeredAt.map { .now - $0 } ?? timing.validity
        let patience = max(timing.patience, timing.validity - age)
        wait = Task {
            // This clock stops while a Mac sleeps.
            try? await Task.sleep(for: patience, clock: .suspending)
            guard !Task.isCancelled, !isSilent else { return }
            isAsking = true
            try? await Task.sleep(for: timing.limit, clock: .suspending)
            guard !Task.isCancelled else { return }
            isAsking = false
            isSilent = true
            silentSince = .now
            switches = nil
        }
    }

    private func endWait() {
        wait?.cancel()
        wait = nil
        if isAsking { isAsking = false }
    }
}

extension SafariSwitches {
    private static let key = "aspis.lastSafariSwitches"

    init?(rememberedIn memory: UserDefaults) {
        guard let stored = memory.dictionary(forKey: Self.key) as? [String: Bool], !stored.isEmpty else { return nil }
        states = stored.reduce(into: [:]) { states, entry in
            if let name = SafariSwitch(rawValue: entry.key) { states[name] = entry.value ? .enabled : .disabled }
        }
    }

    func remember(in memory: UserDefaults) {
        memory.set(states.reduce(into: [String: Bool]()) { $0[$1.key.rawValue] = $1.value.isEnabled }, forKey: Self.key)
    }
}
