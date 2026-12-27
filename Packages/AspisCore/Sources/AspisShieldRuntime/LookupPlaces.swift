// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
import Synchronization

/// Lets a limited number of lookups run at once. The others wait for a place, the first one first.
///
/// They wait because a refusal lasts: macOS takes it for "no such name" and keeps that for more than a minute, so a
/// website would not open although its name is fine.
final class LookupPlaces: Sendable {
    private struct State {
        var free: Int
        var queue: [(id: UUID, turn: CheckedContinuation<Bool, Never>)] = []
    }

    private let maxWaiting: Int
    private let state: Mutex<State>

    init(count: Int, maxWaiting: Int) {
        self.maxWaiting = maxWaiting
        state = Mutex(State(free: count))
    }

    var waitingCount: Int { state.withLock { $0.queue.count } }

    /// Returns false without a place after `limit`, when the task is cancelled, and at once when too many wait already.
    /// With a place, call `giveBack` when done.
    func take(within limit: Duration) async -> Bool {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { turn in
                let answer: Bool? = state.withLock { state in
                    if state.free > 0 {
                        state.free -= 1
                        return true
                    }
                    // `leave` found nothing if the task was cancelled before it got here.
                    guard !Task.isCancelled, state.queue.count < maxWaiting else { return false }
                    state.queue.append((id, turn))
                    return nil
                }
                if let answer { return turn.resume(returning: answer) }
                Task {
                    try? await Task.sleep(for: limit)
                    leave(id)
                }
            }
        } onCancel: {
            leave(id)
        }
    }

    /// Hands the place to whoever waits longest.
    func giveBack() {
        let next = state.withLock { state in
            guard !state.queue.isEmpty else {
                state.free += 1
                return CheckedContinuation<Bool, Never>?.none
            }
            return state.queue.removeFirst().turn
        }
        next?.resume(returning: true)
    }

    private func leave(_ id: UUID) {
        let turn = state.withLock { state in
            state.queue.firstIndex { $0.id == id }.map { state.queue.remove(at: $0).turn }
        }
        turn?.resume(returning: false)
    }
}
