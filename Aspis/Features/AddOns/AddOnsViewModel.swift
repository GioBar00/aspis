// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import AspisEngine
import Foundation
import Observation

@Observable
@MainActor
final class AddOnsViewModel {
    /// Only those groups this build has add-ons for.
    let groups = AddOn.Group.allCases.map { group in (group: group, addOns: AddOn.included().filter { $0.group == group }) }.filter { !$0.addOns.isEmpty }

    @ObservationIgnored private let services: AppServices
    private var settings: AddOnSettings { services.settings.configuration.addOns }

    init(_ services: AppServices) { self.services = services }

    // No rule depends on whether an add-on is on, so nothing is compiled.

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

    // MARK: - Single websites

    /// The websites this add-on is off on, or nothing if it is not for all websites.
    func exceptions(for addOn: AddOn) -> [String]? { addOn.websitePart.map(services.settings.configuration.exceptions) }

    /// Returns what is wrong with the text, or nothing.
    func turnOff(_ addOn: AddOn, on text: String) -> String? {
        guard let website = DomainNormalizer.website(from: text) else { return String(localized: .domainInvalid) }
        set(addOn, isOn: false, on: website)
        return nil
    }

    func turnOn(_ addOn: AddOn, on website: String) { set(addOn, isOn: true, on: website) }

    private func set(_ addOn: AddOn, isOn: Bool, on website: String) {
        if let part = addOn.websitePart { services.rules.set(part, isOn: isOn, on: website) }
    }

    private func change(_ change: @escaping @Sendable (inout AddOnSettings) -> Void) {
        services.settings.set { change(&$0.addOns) } then: { await self.services.safari.notifyExtra() }
    }
}
