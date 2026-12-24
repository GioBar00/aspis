// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import AspisDNS
import Foundation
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

    // MARK: - The network's own domain

    /// What this network calls itself, if that is news. Said once on the page, and never as a notification.
    private(set) var newNetworkDomain: String?

    func lookForNetworkDomain() {
        let ignored = Set(services.memory.stringArray(forKey: Self.ignoredKey) ?? [])
        newNetworkDomain = services.unknownNetworkDomains().first { !ignored.contains($0) }
    }

    func addNetworkDomain(_ domain: String) {
        newNetworkDomain = nil
        Task {
            await services.dnsShield.addNetworkDomain(domain)
            lookForNetworkDomain()
        }
    }

    func ignoreNetworkDomain(_ domain: String) {
        services.memory.set((services.memory.stringArray(forKey: Self.ignoredKey) ?? []) + [domain], forKey: Self.ignoredKey)
        lookForNetworkDomain()
    }

    private static let ignoredKey = "aspis.ignoredNetworkDomains"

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
