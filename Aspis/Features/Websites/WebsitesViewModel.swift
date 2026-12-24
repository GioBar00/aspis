// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import Foundation
import Observation

/// The websites Aspis is paused on, and what someone hid.
@Observable
@MainActor
final class WebsitesViewModel {
    @ObservationIgnored private let services: AppServices
    private var configuration: AspisConfiguration { services.settings.configuration }
    private var websites: PausedWebsites { PausedWebsites(settings: services.settings, rules: services.rules) }

    init(_ services: AppServices) { self.services = services }

    var isAdvanced: Bool { configuration.interfaceSettings.isAdvanced }
    var paused: [String] { configuration.allowlistedDomains }
    var hiddenParts: [HiddenPart] { configuration.hiddenParts }

    /// Counts the parts of one website, the first that was hidden as 1. Its rule says something only to people who write rules.
    func number(of part: HiddenPart) -> Int {
        let parts = hiddenParts.filter { $0.website == part.website }
        return parts.count - (parts.firstIndex(of: part) ?? 0)
    }

    var isDNSShieldOn: Bool { services.dnsShield.status.isActive }

    /// Returns what is wrong with the text, or nothing.
    func pause(_ text: String) async -> String? {
        guard let domain = DomainNormalizer.website(from: text) else { return String(localized: .domainInvalid) }
        guard !paused.contains(domain) else { return String(localized: .websitesAlreadyPaused) }
        await websites.pause(domain)
        return nil
    }

    func resume(_ domain: String) { Task { await websites.resume(domain) } }

    func showAgain(_ part: HiddenPart) { Task { await services.rules.change { $0.showAgain(part) } } }
}
