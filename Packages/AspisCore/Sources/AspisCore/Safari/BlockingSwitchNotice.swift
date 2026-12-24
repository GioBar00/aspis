// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
import notify

/// Tells a running app that Aspis: Extra switched blocking, an add-on or the own rules, so that the app shows it and does the rest.
/// It says only that something changed. What, is in the settings.
public enum BlockingSwitchNotice {
    private static let name = "dev.barbiero.aspis.blocking-switched"

    static func post() { notify_post(name) }

    /// Goes on until its task is cancelled.
    public static func arrivals() -> AsyncStream<Void> {
        AsyncStream { continuation in
            var token: Int32 = 0
            guard notify_register_dispatch(name, &token, .global(), { _ in continuation.yield() }) == NOTIFY_STATUS_OK else {
                return continuation.finish()
            }
            let registered = token
            continuation.onTermination = { _ in notify_cancel(registered) }
        }
    }
}
