// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Synchronization

/// A continuation that several callbacks may resume, such as an answer and a timeout. Only the first one counts.
package final class OneShotContinuation<Value: Sendable, Failure: Error>: Sendable {
    private let continuation: Mutex<CheckedContinuation<Value, Failure>?>

    package init(_ continuation: CheckedContinuation<Value, Failure>) {
        self.continuation = Mutex(continuation)
    }

    package func resume(with result: Result<Value, Failure>) {
        let waiting = continuation.withLock { $0.take() }
        waiting?.resume(with: result)
    }

    package func resume(returning value: Value) {
        resume(with: .success(value))
    }
}
