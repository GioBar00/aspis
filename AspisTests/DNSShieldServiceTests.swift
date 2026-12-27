// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import AspisDNS
import Foundation
import Testing

@Suite("The DNS Shield as the app shows it")
@MainActor
struct DNSShieldServiceTests {
    @Test("Taps while it starts count, and the last one wins")
    func taps() async throws {
        let services = makeServices()
        let shield = services.dnsShield
        shield.isOn = true
        #expect(shield.isOn)
        shield.isOn = false
        #expect(!shield.isOn)
        shield.isOn = true
        try await wait { !shield.isSwitching && shield.status == .connected }
        #expect(services.settings.configuration.dnsShieldSettings.isEnabled)
    }

    @Test("It stops with all blocking and comes back with it")
    func followsBlocking() async throws {
        let services = makeServices()
        services.dnsShield.isOn = true
        try await wait { services.dnsShield.status == .connected && !services.dnsShield.isSwitching }
        _ = await services.switchBlocking(to: false)
        #expect(!services.dnsShield.status.isActive)
        #expect(DNSShieldViewModel(services).label == String(localized: .dnsPaused))
        _ = await services.switchBlocking(to: true)
        #expect(services.dnsShield.status == .connected)
    }

    @Test("Another VPN is mentioned until the DNS Shield is on")
    func otherVPN() async throws {
        let services = makeServices { $0.isOtherVPNOn = { true } }
        let model = DNSShieldViewModel(services)
        await services.dnsShield.refresh()
        #expect(model.otherVPNNotice == .dnsOtherVpn)
        services.dnsShield.isOn = true
        try await wait { services.dnsShield.status == .connected }
        #expect(model.otherVPNNotice == nil)

        let alone = makeServices()
        await alone.dnsShield.refresh()
        #expect(DNSShieldViewModel(alone).otherVPNNotice == nil)
    }

    @Test("A service that does not answer is not used")
    func silentService() async throws {
        let services = makeServices { $0.dnsServiceAnswers = { _ in false } }
        let before = services.settings.configuration.dnsShieldSettings
        let model = DNSServiceViewModel(services)
        model.select(.quad9DoH)
        #expect(model.selection == .quad9DoH)
        try await wait { model.selection == before.upstreamPreset }
        #expect(services.settings.configuration.dnsShieldSettings == before)
        #expect(services.settings.messages[.error] != nil)
    }

    @Test("The address of a service of one's own has to be one", arguments: ["dns.example", "http://dns.example/dns-query", "https://localhost/"])
    func address(_ address: String) async throws {
        let services = makeServices()
        let model = DNSServiceViewModel(services)
        model.select(.customDoH)
        model.address = address
        model.save()
        try await wait { model.problem != nil }
        #expect(model.problem == String(localized: .dnsServiceAddressInvalid))
        #expect(services.settings.configuration.dnsShieldSettings.upstreamPreset != .customDoH)
    }

    @Test("A service of one's own gets the tick when it is in use, not while its address is typed")
    func ownService() async throws {
        let services = makeServices()
        let model = DNSServiceViewModel(services)
        #expect(!model.showsOwnService)
        model.select(.customDoH)
        #expect(model.showsOwnService && model.selection == .cloudflareDoH)
        model.select(.cloudflareDoH)
        #expect(!model.showsOwnService)
        model.select(.customDoH)
        model.address = "https://dns.example.com/dns-query"
        model.save()
        try await wait { model.selection == .customDoH && !model.isAddingService }
        #expect(model.showsOwnService && model.isOwnServiceInUse)
    }

    @Test("The network's domain is suggested until it is in the list")
    func suggestions() async throws {
        let model = DNSDomainsViewModel(makeServices())
        model.lookForSuggestions()
        #expect(model.suggestions == ["home.example"])
        #expect(await model.addNetworkDomain("home.example") == nil)
        model.lookForSuggestions()
        #expect(model.suggestions.isEmpty)
        #expect(await model.addNetworkDomain("no domain") != nil)
    }

    @Test("A name is always blocked, always allowed, or neither")
    func decisions() async throws {
        let model = DNSDomainsViewModel(makeServices())
        #expect(await model.add("ads.example", isBlocked: true) == nil)
        #expect(await model.add("ads.example", isBlocked: false) == nil)
        #expect(model.blocked.isEmpty && model.allowed == ["ads.example"])
        await model.remove("ads.example")
        #expect(model.allowed.isEmpty)
    }
}
