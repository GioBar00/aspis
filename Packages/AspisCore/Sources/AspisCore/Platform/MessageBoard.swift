// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
import Observation

/// What Aspis has to say at the bottom of its pages, at most one message of each kind. A message leaves by itself after a while.
/// That time runs only while the message is on the screen and no work is going on, so nobody misses the end of a long update.
@MainActor
@Observable
public final class MessageBoard {
    /// In the order they are shown.
    public enum Kind: Int, CaseIterable, Sendable {
        case repair, error, status

        /// Enough to read it twice. What went wrong stays longer.
        var shortestTime: Duration {
            switch self {
            case .repair: .seconds(20)
            case .error: .seconds(12)
            case .status: .seconds(6)
            }
        }
    }

    public struct Message: Identifiable, Equatable, Sendable {
        /// A new one for each message, even if it says the same again.
        public let id: Int
        public let kind: Kind
        public let text: String
        let writtenAt: ContinuousClock.Instant
        let time: Duration
        fileprivate(set) var left: Duration
        fileprivate(set) var runsSince: ContinuousClock.Instant?
        /// The windows that show it. Two on an iPad with Aspis beside itself.
        fileprivate var viewers = 0

        public var isRunning: Bool { runsSince != nil }

        public func timeLeft(at now: ContinuousClock.Instant = .now) -> Duration {
            max(.zero, left - (runsSince.map { now - $0 } ?? .zero))
        }

        /// 1 when it appears, 0 when it leaves.
        public func shareLeft(at now: ContinuousClock.Instant = .now) -> Double { timeLeft(at: now) / time }
    }

    public private(set) var messages: [Message] = []
    @ObservationIgnored private var lastID = 0

    public init() {}

    public subscript(kind: Kind) -> String? {
        get { messages.first { $0.kind == kind }?.text }
        set { write(newValue, as: kind) }
    }

    func write(_ text: String?, as kind: Kind, at now: ContinuousClock.Instant = .now) {
        let old = messages.firstIndex { $0.kind == kind }
        guard let text else {
            if let old { messages.remove(at: old) }
            return
        }
        lastID += 1
        // About 15 letters a second, a slow reader's speed.
        let time = max(kind.shortestTime, .seconds(Double(text.count) / 15 + 2))
        let message = Message(id: lastID, kind: kind, text: text, writtenAt: now, time: time, left: time)
        if let old { messages[old] = message } else {
            messages.insert(message, at: messages.firstIndex { $0.kind.rawValue > kind.rawValue } ?? messages.endIndex)
        }
    }

    /// Waits while a message is on the screen, and returns `true` when its time is over. Cancelling stops its clock.
    public func countDown(_ id: Int) async -> Bool {
        guard let left = start(id) else { return false }
        do {
            try await Task.sleep(for: left, clock: .continuous)
            return messages.contains { $0.id == id }
        } catch {
            stop(id)
            return false
        }
    }

    /// The time it still has, or nothing if it is gone.
    func start(_ id: Int, at now: ContinuousClock.Instant = .now) -> Duration? {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return nil }
        messages[index].viewers += 1
        if messages[index].viewers == 1 { messages[index].runsSince = now }
        return messages[index].timeLeft(at: now)
    }

    func stop(_ id: Int, at now: ContinuousClock.Instant = .now) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].viewers -= 1
        guard messages[index].viewers == 0 else { return }
        messages[index].left = messages[index].timeLeft(at: now)
        messages[index].runsSince = nil
    }

    /// Someone opens Aspis. "Rules added" from hours ago is no news, but what went wrong meanwhile is.
    public func forgetOldNews(at now: ContinuousClock.Instant = .now) {
        messages.removeAll { $0.kind == .status && $0.viewers == 0 && now - $0.writtenAt > .seconds(60) }
    }
}
