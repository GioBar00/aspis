// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import SwiftUI

/// Asks iOS to let the app finish (it allows about half a minute) when the user goes to Safari right after a change.
/// Without it the app is suspended within seconds and Safari keeps the old rules until the app is opened again.
@MainActor
final class BackgroundTime {
    #if os(iOS)
    private var id = UIBackgroundTaskIdentifier.invalid
    #endif

    init(for reason: String) {
        #if os(iOS)
        id = UIApplication.shared.beginBackgroundTask(withName: reason) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
        #endif
    }

    func end() {
        #if os(iOS)
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
        #endif
    }
}
