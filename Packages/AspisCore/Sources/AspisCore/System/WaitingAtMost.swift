// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisDNS

/// Waits for `work`, but not longer than `limit`. After that the work goes on by itself. For calls into the system that
/// have no limit of their own.
public func waiting(atMost limit: Duration, for work: @escaping @Sendable () async -> Void) async {
    await firstAnswer(within: limit, otherwise: ()) { answer in
        Task {
            await work()
            answer(())
        }
    }
}

/// What `ask` passes to its handler, or `silence` if that takes longer than `limit`. A later answer does no harm.
func firstAnswer<Answer: Sendable>(
    within limit: Duration, otherwise silence: Answer, isolation: isolated (any Actor)? = #isolation,
    _ ask: (_ answer: @escaping @Sendable (Answer) -> Void) -> Void
) async -> Answer {
    await withCheckedContinuation { (continuation: CheckedContinuation<Answer, Never>) in
        let first = OneShotContinuation(continuation)
        let timeout = Task {
            try await Task.sleep(for: limit)
            first.resume(returning: silence)
        }
        ask { answer in
            timeout.cancel()
            first.resume(returning: answer)
        }
    }
}
