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
        set { change { $0[addOn] = newValue } }
    }

    subscript(skips category: SponsorCategory) -> Bool {
        get { settings.alsoSkips.contains(category) }
        set { change { if newValue { $0.alsoSkips.insert(category) } else { $0.alsoSkips.remove(category) } } }
    }

    var videoQuality: VideoQuality {
        get { settings.videoQuality }
        set { change { $0.videoQuality = newValue } }
    }

    subscript(hides part: YouTubePart) -> Bool {
        get { settings.hiddenOnYouTube.contains(part) }
        set { change { if newValue { $0.hiddenOnYouTube.insert(part) } else { $0.hiddenOnYouTube.remove(part) } } }
    }

    private func change(_ change: @escaping @Sendable (inout AddOnSettings) -> Void) {
        services.settings.set { change(&$0.addOns) } then: { await self.services.safari.notifyExtra() }
    }
}
