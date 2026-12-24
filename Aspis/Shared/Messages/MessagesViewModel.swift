// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation
import Observation

/// The messages at the bottom of a page.
@Observable
@MainActor
final class MessagesViewModel {
    @ObservationIgnored private let services: AppServices

    init(_ services: AppServices) { self.services = services }

    var messages: [MessageBoard.Message] { services.settings.messages.messages }

    /// Messages of an update that is still running are replaced by the next, so their time does not run.
    var isWorking: Bool { services.rules.isWorking }

    /// Shows the message for its time, and then lets it leave.
    func run(_ message: MessageBoard.Message) async {
        if await services.settings.messages.countDown(message.id) { dismiss(message) }
    }

    func dismiss(_ message: MessageBoard.Message) { services.settings.dismiss(message.kind) }
}
