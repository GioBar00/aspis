// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import AspisDNS
import Foundation
import Network
import Observation

/// The DNS Shield's switch with what is said around it, on the main page, in the menu bar panel and on its own page.
@Observable
@MainActor
final class DNSShieldViewModel {
    @ObservationIgnored private let services: AppServices
    private var shield: DNSShieldService { services.dnsShield }
    private var settings: DNSShieldSettings { services.settings.configuration.dnsShieldSettings }

    init(_ services: AppServices) { self.services = services }

    var isOn: Bool {
        get { shield.isOn }
        set { shield.isOn = newValue }
    }

    var isActive: Bool { shield.status.isActive }
    var isBlockingOn: Bool { services.settings.configuration.isBlockingOn }
    var canSwitch: Bool { isBlockingOn }

    /// The state in a few words.
    var label: String {
        if !isBlockingOn, settings.isEnabled { return String(localized: .dnsPaused) }
        return switch shield.status {
        case .disconnected, .notConfigured: String(localized: isOn ? .dnsStarting : .commonOff)
        default: shield.status.label
        }
    }

    /// What the user should know when the shield is on but not working as chosen.
    var notice: String? {
        switch shield.status {
        case .notFiltering(.notAnswering): return String(localized: .dnsNoticeSilent)
        case .notFiltering(.rulesNotLoaded): return String(localized: .dnsNoticeOldRules)
        case .awaitingSystemApproval: return DNSTunnelError.awaitingSystemApproval.localizedDescription
        case .connected: break
        default: return nil
        }
        guard let snapshot = shield.snapshot else { return nil }
        return switch snapshot.upstreamState {
        case .chosenResolver: nil
        case .backupResolver: String(localized: .dnsNoticeBackupService(snapshot.upstreamName))
        case .vpnDNS: String(localized: .dnsNoticeVpn(snapshot.upstreamName))
        case .networkDNS: String(localized: .dnsNoticeUnencrypted(snapshot.upstreamName))
        case .unreachable: String(localized: .dnsNoticeUnreachable)
        }
    }

    #if os(macOS)
    /// macOS asks once and then waits, so the way to its settings stays here.
    var needsApproval: Bool { shield.status == .awaitingSystemApproval }
    func openSystemSettings() { services.loginItem.openSystemSettings() }
    #endif

    /// A VPN with a DNS server of its own, such as Tailscale, is worth knowing but nothing to fix.
    var isNoticeAProblem: Bool { !(shield.status == .connected && shield.snapshot?.upstreamState == .vpnDNS) }

    /// iOS runs one VPN of this kind at a time, and the shield would take the other's place.
    var otherVPNNotice: LocalizedStringResource? {
        guard !isActive else { return nil }
        return switch shield.otherVPN {
        case .tailscale: .dnsTailscale
        case .unnamed: .dnsOtherVpn
        case nil: nil
        }
    }

    // MARK: - Its page

    var snapshot: DNSShieldSnapshot? { shield.snapshot }
    var serviceName: String { settings.primaryEndpoint.name }
    var overrides: String { count(settings.customBlockedDomains.count + settings.customAllowedDomains.count) }
    var networkDomains: String { count(settings.networkDNSDomains.count) }

    private func count(_ count: Int) -> String { count == 0 ? String(localized: .dnsOverridesNone) : count.formatted() }

    /// Keeps the numbers current until cancelled.
    func watch() async {
        while !Task.isCancelled {
            if !shield.isSwitching { await shield.refresh() }
            try? await Task.sleep(for: .seconds(5))
        }
    }
}

/// Who answers the lookups the DNS Shield does not block, and how it answers those it does.
@Observable
@MainActor
final class DNSServiceViewModel {
    /// What is typed for a service of one's own.
    var address: String
    var ipAddress: String
    private(set) var problem: String?
    /// The choice while the address of a service of one's own is not saved yet.
    private var isAddingService = false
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
    var selection: DNSUpstreamPreset { isAddingService ? .customDoH : chosen ?? settings.upstreamPreset }

    subscript<Value: Sendable>(field: WritableKeyPath<DNSShieldSettings, Value> & Sendable) -> Value {
        get { settings[keyPath: field] }
        set { Task { await services.dnsShield.change { $0[keyPath: field] = newValue } } }
    }

    func select(_ preset: DNSUpstreamPreset) {
        problem = nil
        // A service of one's own is in use once its address is saved, which needs an answer.
        isAddingService = preset == .customDoH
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
        guard let url = URL(string: address), url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty, !EphemeralHTTPSClient.isDisallowedHost(host)
        else { return String(localized: .dnsServiceAddressInvalid) }
        if !ipAddress.isEmpty {
            guard IPv4Address(ipAddress) != nil || IPv6Address(ipAddress) != nil, !EphemeralHTTPSClient.isDisallowedHost(ipAddress)
            else { return String(localized: .dnsServiceIpInvalid) }
        }
        let isSaved = await services.dnsShield.change { settings in
            settings.upstreamPreset = .customDoH
            settings.customDoHURLString = address
            settings.customDoHBootstrapIP = ipAddress
        }
        guard isSaved else { return String(localized: .dnsServiceSilent) }
        services.settings.messages[.status] = String(localized: .dnsServiceChanged(host))
        return nil
    }
}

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
