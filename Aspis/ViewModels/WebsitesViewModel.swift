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
    var isCompiling: Bool { services.rules.isCompiling }
    var isDNSShieldOn: Bool { services.dnsShield.status.isActive }

    /// Returns what is wrong with the text, or nothing.
    func pause(_ text: String) async -> String? {
        guard let domain = PausedWebsites.domain(from: text) else { return String(localized: .domainInvalid) }
        guard !paused.contains(domain) else { return String(localized: .websitesAlreadyPaused) }
        await websites.pause(domain)
        return nil
    }

    func resume(_ domain: String) { Task { await websites.resume(domain) } }

    func showAgain(_ part: HiddenPart) { Task { await services.rules.change { $0.showAgain(part) } } }
}
