// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// Runs a limited number of tasks at once and can cancel them together.
final class TaskSlots: @unchecked Sendable {
    private let limit: Int
    private let lock = NSLock()
    private var isOpen = false
    private var tasks: [UUID: Task<Void, Never>] = [:]

    init(limit: Int) {
        self.limit = limit
    }

    var runningCount: Int { lock.withLock { tasks.count } }
    var isAccepting: Bool { lock.withLock { isOpen } }

    func open() {
        lock.withLock { isOpen = true }
    }

    func closeAndCancelAll() {
        let cancelled = lock.withLock {
            defer { tasks.removeAll() }
            isOpen = false
            return Array(tasks.values)
        }
        cancelled.forEach { $0.cancel() }
    }

    /// Returns false, without running anything, if every slot is taken or the slots are closed.
    func run(_ operation: @escaping @Sendable () async -> Void) -> Bool {
        lock.withLock {
            guard isOpen, tasks.count < limit else { return false }
            let id = UUID()
            // The task is stored before the lock is released. Even a task that is done at once has to
            // wait for the lock to free its slot, so it cannot do that before the slot is taken.
            tasks[id] = Task {
                await operation()
                self.free(id)
            }
            return true
        }
    }

    private func free(_ id: UUID) {
        _ = lock.withLock { tasks.removeValue(forKey: id) }
    }
}
