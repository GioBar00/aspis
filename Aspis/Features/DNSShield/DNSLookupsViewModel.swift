// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import AspisDNS
import Foundation
import Network
import Observation

/// The names apps looked up last, with a button to decide otherwise about each.
@Observable
@MainActor
final class DNSLookupsViewModel {
    var showsOnlyBlocked = false
    var search = ""
    /// Changes only when asked to, so a button never moves away under the finger.
    private var lookups: [DNSLookup] = []

    @ObservationIgnored private let services: AppServices
    private var settings: DNSShieldSettings { services.settings.configuration.dnsShieldSettings }

    init(_ services: AppServices) { self.services = services }

    var isEmpty: Bool { lookups.isEmpty }

    var shown: [DNSLookup] {
        lookups.filter {
            (!showsOnlyBlocked || $0.action == .blocked) && (search.isEmpty || $0.domain.localizedStandardContains(search))
        }
    }

    var keepsLog: Bool {
        get { settings.enableInMemoryQueryLog }
        set { Task { await services.dnsShield.change { $0.enableInMemoryQueryLog = newValue } } }
    }

    func refresh() async {
        await services.dnsShield.refresh()
        show()
    }

    func clear() {
        Task {
            await services.dnsShield.clearLog()
            show()
        }
    }

    private func show() { lookups = DNSLookup.grouped(services.dnsShield.snapshot?.recentEntries ?? []) }

    /// What the user decided about this very name, if anything.
    func isAlwaysBlocked(_ lookup: DNSLookup) -> Bool? {
        if settings.customBlockedDomains.contains(lookup.domain) { return true }
        return settings.customAllowedDomains.contains(lookup.domain) ? false : nil
    }

    /// - Parameter isBlocked: Nothing to take the decision back.
    func decide(_ lookup: DNSLookup, isBlocked: Bool?) {
        Task {
            guard let domain = DNSShieldService.domain(from: lookup.domain) else { return }
            await services.dnsShield.decide(domain, isBlocked: isBlocked)
        }
    }
}
