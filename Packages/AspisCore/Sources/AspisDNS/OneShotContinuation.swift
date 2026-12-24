// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation

/// A continuation that several callbacks may resume, such as an answer and a timeout. Only the first one counts.
package final class OneShotContinuation<Value: Sendable, Failure: Error>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Failure>?

    package init(_ continuation: CheckedContinuation<Value, Failure>) {
        self.continuation = continuation
    }

    package func resume(with result: Result<Value, Failure>) {
        let waiting = lock.withLock {
            defer { continuation = nil }
            return continuation
        }
        waiting?.resume(with: result)
    }

    package func resume(returning value: Value) {
        resume(with: .success(value))
    }
}
