// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation
import Observation

@Observable
@MainActor
final class AddOnsViewModel {
    let addOns = AddOn.included()

    @ObservationIgnored private let services: AppServices
    private var settings: AddOnSettings { services.settings.configuration.addOns }

    init(_ services: AppServices) { self.services = services }

    // No rule depends on the add-ons, so nothing is compiled.

    subscript(isOn addOn: AddOn) -> Bool {
        get { settings[addOn] }
        set { services.settings.set { $0.addOns[addOn] = newValue } then: { await self.services.safari.notifyExtra() } }
    }

    subscript(skips category: SponsorCategory) -> Bool {
        get { settings.alsoSkips.contains(category) }
        set {
            services.settings.set {
                if newValue { $0.addOns.alsoSkips.insert(category) } else { $0.addOns.alsoSkips.remove(category) }
            } then: { await self.services.safari.notifyExtra() }
        }
    }
}
