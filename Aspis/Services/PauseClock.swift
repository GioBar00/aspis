// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation
import Observation

/// Waits for the end of the next pause of a website while the app runs, whoever set it.
@MainActor
final class PauseClock {
    private let settings: LiveSettings
    private let isOver: @MainActor () async -> Void
    /// The next end is another one now.
    var didMove: @MainActor () -> Void = {}
    private var end: Date?
    private var waiting: Task<Void, Never>?

    init(settings: LiveSettings, isOver: @escaping @MainActor () async -> Void) {
        self.settings = settings
        self.isOver = isOver
    }

    func start() {
        let next = withObservationTracking { settings.configuration.nextPauseEnd } onChange: { [weak self] in
            Task { @MainActor in self?.start() }
        }
        guard next != end else { return }
        end = next
        didMove()
        waiting?.cancel()
        waiting = next.map { next in
            Task { [isOver] in
                // A little later, so that it is surely over then.
                try? await Task.sleep(for: .seconds(max(next.timeIntervalSinceNow, 0) + 0.5))
                if !Task.isCancelled { await isOver() }
            }
        }
    }
}
