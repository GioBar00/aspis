// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import Foundation
import notify

/// Aspis: Extra posts these for the parts of Aspis that run beside it. They say only that something changed. What, is in the settings.
public enum SettingsNotice: String, Sendable {
    /// Blocking, an add-on, the own rules or a pause, for the app, which shows it and does the rest.
    case changed = "dev.barbiero.aspis.settings-changed"
    /// The websites where Aspis is paused, for the iPhone's DNS Shield. The Mac's cannot read the settings and gets them from the app.
    case pausesChanged = "dev.barbiero.aspis.pauses-changed"

    package func post() { notify_post(rawValue) }

    /// Goes on until its task is cancelled. Several that come while the last one is still worked on count as one.
    public func arrivals() -> AsyncStream<Void> {
        AsyncStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            var token: Int32 = 0
            guard notify_register_dispatch(rawValue, &token, .global(), { _ in continuation.yield() }) == NOTIFY_STATUS_OK else {
                return continuation.finish()
            }
            let registered = token
            continuation.onTermination = { _ in notify_cancel(registered) }
        }
    }
}
