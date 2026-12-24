// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisExtensionKit
import Foundation

final class ContentBlockerRequestHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        ContentBlockerExtensionHandler.handleRequest(
            for: .annoyances,
            context: context,
            bundle: Bundle(for: Self.self)
        )
    }
}
