// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisEngine

public extension LinkCleaner {
    /// With the rules on this device.
    init(store: any AspisStoring) async {
        let settings = await store.loadConfiguration()
        self.init(bundle: await store.loadWebExtensionBundle(), paused: settings.exemptions.websites(without: .links))
    }
}
