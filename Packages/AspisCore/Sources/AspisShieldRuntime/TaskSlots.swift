// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
import Synchronization

/// Runs a limited number of tasks at once and can cancel them together.
package final class TaskSlots: Sendable {
    private struct State {
        var isOpen = false
        var tasks: [UUID: Task<Void, Never>] = [:]
    }

    private let limit: Int
    private let state = Mutex(State())

    package init(limit: Int) {
        self.limit = limit
    }

    package var runningCount: Int { state.withLock { $0.tasks.count } }
    package var isAccepting: Bool { state.withLock { $0.isOpen } }

    package func open() {
        state.withLock { $0.isOpen = true }
    }

    package func closeAndCancelAll() {
        let cancelled = state.withLock { state in
            defer { state = State() }
            return Array(state.tasks.values)
        }
        cancelled.forEach { $0.cancel() }
    }

    /// Returns false, without running anything, if every slot is taken or the slots are closed.
    package func run(_ operation: @escaping @Sendable () async -> Void) -> Bool {
        state.withLock { state in
            guard state.isOpen, state.tasks.count < limit else { return false }
            let id = UUID()
            // The task is stored before the lock is released. Even a task that is done at once has to
            // wait for the lock to free its slot, so it cannot do that before the slot is taken.
            state.tasks[id] = Task {
                await operation()
                self.free(id)
            }
            return true
        }
    }

    private func free(_ id: UUID) {
        state.withLock { $0.tasks[id] = nil }
    }
}
