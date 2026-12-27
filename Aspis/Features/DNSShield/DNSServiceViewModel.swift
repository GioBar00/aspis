// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import AspisDNS
import Foundation
import Network
import Observation

/// Who answers the lookups the DNS Shield does not block, and how it answers those it does.
@Observable
@MainActor
final class DNSServiceViewModel {
    /// What is typed for a service of one's own.
    var address: String
    var ipAddress: String
    private(set) var problem: String?
    /// The choice while the address of a service of one's own is not saved yet.
    private(set) var isAddingService = false
    /// The service just chosen, until it has answered and is in use.
    private var chosen: DNSUpstreamPreset?
    @ObservationIgnored private var switching: Task<Void, Never>?

    @ObservationIgnored private let services: AppServices
    private var settings: DNSShieldSettings { services.settings.configuration.dnsShieldSettings }

    init(_ services: AppServices) {
        self.services = services
        let settings = services.settings.configuration.dnsShieldSettings
        address = settings.customDoHURLString
        ipAddress = settings.customDoHBootstrapIP
    }

    var isChecking: Bool { services.dnsShield.isCheckingResolver }
    var isOwnServiceInUse: Bool { settings.customUpstreamHost != nil }
    var canSave: Bool { !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    /// The one with the tick. A service of one's own gets it when it is in use, not while its address is typed.
    var selection: DNSUpstreamPreset { chosen ?? settings.upstreamPreset }
    var showsOwnService: Bool { isAddingService || selection == .customDoH }

    func isChecking(_ preset: DNSUpstreamPreset) -> Bool { isChecking && preset == (isAddingService ? .customDoH : selection) }

    subscript<Value: Sendable>(field: WritableKeyPath<DNSShieldSettings, Value> & Sendable) -> Value {
        get { settings[keyPath: field] }
        set { Task { await services.dnsShield.change { $0[keyPath: field] = newValue } } }
    }

    func select(_ preset: DNSUpstreamPreset) {
        problem = nil
        // A service of one's own is in use once its address is saved, which needs an answer.
        isAddingService = preset == .customDoH && selection != .customDoH
        guard preset != .customDoH else { return }
        chosen = preset
        guard switching == nil else { return } // The loop below goes on until it has done the last choice.
        switching = Task {
            while let next = chosen, next != settings.upstreamPreset {
                await services.dnsShield.change { $0.upstreamPreset = next }
                if chosen == next { break } // Also if it did not answer: the tick goes back, and a message says why.
            }
            chosen = nil
            switching = nil
        }
    }

    func save() {
        Task {
            problem = await saveOwnService()
            if problem == nil { isAddingService = false }
        }
    }

    /// Returns what is wrong with the service, or nothing.
    private func saveOwnService() async -> String? {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        let ipAddress = ipAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let host = EphemeralHTTPSClient.publicURL(from: address)?.host else { return String(localized: .DNSShield.dnsServiceAddressInvalid) }
        if !ipAddress.isEmpty {
            guard IPv4Address(ipAddress) != nil || IPv6Address(ipAddress) != nil, !EphemeralHTTPSClient.isDisallowedHost(ipAddress)
            else { return String(localized: .DNSShield.dnsServiceIpInvalid) }
        }
        let isSaved = await services.dnsShield.change { settings in
            settings.upstreamPreset = .customDoH
            settings.customDoHURLString = address
            settings.customDoHBootstrapIP = ipAddress
        }
        guard isSaved else { return String(localized: .DNSShield.dnsServiceSilent) }
        services.settings.messages[.status] = String(localized: .DNSShield.dnsServiceChanged(host))
        return nil
    }
}
