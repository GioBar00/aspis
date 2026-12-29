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
    var hasRedirects: Bool { services.features.contains(.ownRedirects) }
    var pauses: [PausedWebsite] { configuration.pauses }
    var hiddenParts: [HiddenPart] { configuration.hiddenParts }

    /// Counts the parts of one website, the first that was hidden as 1. Its rule says something only to people who write rules.
    func number(of part: HiddenPart) -> Int {
        let parts = hiddenParts.filter { $0.website == part.website }
        return parts.count - (parts.firstIndex(of: part) ?? 0)
    }

    var isDNSShieldOn: Bool { services.dnsShield.status.isActive }

    /// The website whose parts are open.
    var chosen: String?

    /// Returns what is wrong with the text, or nothing.
    func chooseParts(_ text: String) -> String? {
        chosen = DomainNormalizer.website(from: text)
        return chosen == nil ? String(localized: .domainInvalid) : nil
    }

    /// Returns what is wrong with the text, or nothing.
    func pause(_ text: String) async -> String? {
        guard let domain = DomainNormalizer.website(from: text) else { return String(localized: .domainInvalid) }
        guard !configuration.pausedWebsites.contains(domain) else { return String(localized: .websitesAlreadyPaused) }
        await websites.pause(domain)
        return nil
    }

    func setLength(_ length: PauseLength, of pause: PausedWebsite) { Task { await websites.pause(pause.website, for: length) } }

    /// "Until 15:30", with the day if it is another one.
    func duration(of pause: PausedWebsite) -> String {
        guard let end = pause.end else { return String(localized: .websitesPausedAlways) }
        let time = Date.FormatStyle.dateTime.hour().minute()
        return String(localized: .websitesPausedUntil(end.formatted(Calendar.current.isDateInToday(end) ? time : time.weekday(.wide))))
    }

    // MARK: - Parts of Aspis

    var exceptions: [WebsiteException] { configuration.websiteExceptions }

    func titles(of exception: WebsiteException) -> String {
        WebsitePart.allCases.filter(exception.parts.contains).map(\.title).joined(separator: ", ")
    }

    /// The parts to choose from on this website: those in use, and those that are off here already.
    func parts(for website: String) -> [WebsitePart] {
        let shown = configuration.partsOff(on: website).union(configuration.partsInUse)
        return WebsitePart.allCases.filter(shown.contains)
    }

    func isOn(_ part: WebsitePart, on website: String) -> Bool { !configuration.partsOff(on: website).contains(part) }

    func set(_ part: WebsitePart, isOn: Bool, on website: String) {
        services.rules.set { settings in
            var off = settings.partsOff(on: website)
            if isOn { off.remove(part) } else { off.insert(part) }
            settings.setPartsOff(off, on: website)
        }
    }

    func resume(_ domain: String) { Task { await websites.resume(domain) } }

    func showAgain(_ part: HiddenPart) { Task { await services.rules.change { $0.showAgain(part) } } }
}
