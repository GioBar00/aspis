// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisDNS

/// Waits for `work`, but not longer than `limit`. After that the work goes on by itself. For calls into the system that
/// have no limit of their own.
public func waiting(atMost limit: Duration, for work: @escaping @Sendable () async -> Void) async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        let first = OneShotContinuation(continuation)
        let timeout = Task {
            try await Task.sleep(for: limit)
            first.resume(returning: ())
        }
        Task {
            await work()
            first.resume(returning: ())
            timeout.cancel()
        }
    }
}
