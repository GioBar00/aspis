// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import AspisDNS
import Foundation
import Network
import Observation

/// The names that are always blocked or allowed, and those that only the network's own DNS server knows.
@Observable
@MainActor
final class DNSDomainsViewModel {
    @ObservationIgnored private let services: AppServices
    private var settings: DNSShieldSettings { services.settings.configuration.dnsShieldSettings }

    init(_ services: AppServices) { self.services = services }

    var blocked: [String] { settings.customBlockedDomains }
    var allowed: [String] { settings.customAllowedDomains }
    var network: [String] { settings.networkDNSDomains }
    /// What this network calls itself, if that is not in the list yet.
    private(set) var suggestions: [String] = []

    func lookForSuggestions() {
        suggestions = services.networkDomains().compactMap(DNSShieldService.domain).filter { !network.contains($0) }
    }

    /// Returns what is wrong with the text, or nothing.
    func add(_ text: String, isBlocked: Bool) async -> String? {
        guard let domain = DNSShieldService.domain(from: text) else { return String(localized: .domainInvalidTracker) }
        await services.dnsShield.decide(domain, isBlocked: isBlocked)
        return nil
    }

    func remove(_ domain: String) async { await services.dnsShield.decide(domain, isBlocked: nil) }

    /// Returns what is wrong with the text, or nothing.
    func addNetworkDomain(_ text: String) async -> String? {
        guard let domain = DNSShieldService.domain(from: text) else { return String(localized: .domainInvalidHome) }
        await services.dnsShield.change { $0.networkDNSDomains = Set($0.networkDNSDomains + [domain]).sorted() }
        return nil
    }

    func removeNetworkDomain(_ domain: String) async {
        await services.dnsShield.change { $0.networkDNSDomains.removeAll { $0 == domain } }
    }
}
