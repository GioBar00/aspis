// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// The pages of the DNS Shield on iPhone and iPad. On the Mac they open from one page.
private enum DNSPage: Hashable {
    case general, lookups, service, overrides, network
}

/// Advanced mode: whether the DNS Shield works, what it did, and the way to its settings.
struct DNSShieldView: View {
    let services: AppServices
    @State private var model: DNSShieldViewModel
    #if os(iOS)
    @State private var page: DNSPage?
    #endif

    init(services: AppServices) {
        self.services = services
        _model = State(initialValue: DNSShieldViewModel(services))
    }

    var body: some View {
        content
            .onAppear(perform: model.lookForNetworkDomain)
            .task { await model.watch() }
    }

    #if os(iOS)
    private var content: some View {
        TwoColumns(title: .tabDns, page: $page, firstPage: .general) {
            List(selection: $page) {
                Section {
                    NavigationLink(value: DNSPage.general) { Label(.settingsGeneral, systemImage: "gearshape") }
                    if model.snapshot != nil {
                        NavigationLink(value: DNSPage.lookups) { Label(.DNSShield.dnsLookupsTitle, systemImage: "clock") }
                    }
                }
                Section {
                    NavigationLink(value: DNSPage.service) { Label(.DNSShield.dnsServiceTitle, systemImage: "network") }
                    NavigationLink(value: DNSPage.overrides) { Label(.DNSShield.dnsOverridesTitle, systemImage: "hand.raised") }
                    NavigationLink(value: DNSPage.network) { Label(.DNSShield.dnsNetworkDomainsTitle, systemImage: "house") }
                }
            }
        } detail: { page in
            switch page {
            case .general:
                Form {
                    switchSection
                    networkDomainHint
                    if let snapshot = model.snapshot { Section(.DNSShield.dnsActivityTitle) { numbers(snapshot) } }
                }
                .pageTitle(.settingsGeneral, isInline: true)
            case .lookups: DNSLookupsView(services: services)
            case .service: DNSServiceView(services: services)
            case .overrides: DNSOverridesView(services: services)
            case .network: NetworkDomainsView(services: services)
            }
        }
    }
    #else
    private var content: some View {
        NavigationStack {
            Form {
                switchSection
                networkDomainHint
                if let snapshot = model.snapshot {
                    Section(.DNSShield.dnsActivityTitle) {
                        numbers(snapshot)
                        NavigationLink { DNSLookupsView(services: services) } label: { Label(.DNSShield.dnsLookupsTitle, systemImage: "clock") }
                    }
                }
                Section(.DNSShield.dnsSettings) {
                    NavigationLink { DNSServiceView(services: services) } label: {
                        LabeledContent { Text(verbatim: model.serviceName) } label: { Label(.DNSShield.dnsServiceTitle, systemImage: "network") }
                    }
                    NavigationLink { DNSOverridesView(services: services) } label: {
                        LabeledContent { Text(verbatim: model.overrides) } label: { Label(.DNSShield.dnsOverridesTitle, systemImage: "hand.raised") }
                    }
                    NavigationLink { NetworkDomainsView(services: services) } label: {
                        LabeledContent { Text(verbatim: model.networkDomains) } label: { Label(.DNSShield.dnsNetworkDomainsTitle, systemImage: "house") }
                    }
                }
            }
            .labelStyle(.themed)
            .pageTitle(.tabDns)
            .toolbar { SettingsToolbarButton() }
        }
    }
    #endif

    private var switchSection: some View {
        Section {
            DNSShieldSwitch(model: model)
        } footer: {
            VStack(alignment: .leading, spacing: Space.s) {
                DNSShieldNotes(model: model)
                #if os(macOS)
                Text(.DNSShield.dnsAboutMac)
                #else
                Text(.DNSShield.dnsAboutIos)
                #endif
            }
        }
    }

    @ViewBuilder private var networkDomainHint: some View {
        if let domain = model.newNetworkDomain {
            Section {
                Notice(.DNSShield.dnsNetworkDomainsHint(domain), isProblem: false)
                    .labelStyle(.automatic)
                HStack(spacing: Space.m) {
                    Button(.commonAdd) { model.addNetworkDomain(domain) }
                    Button(.DNSShield.dnsNetworkDomainsIgnore) { model.ignoreNetworkDomain(domain) }
                }
                .buttonStyle(.bordered)
            }
        }
    }

    @ViewBuilder private func numbers(_ snapshot: DNSShieldSnapshot) -> some View {
        LabeledContent(.DNSShield.dnsActivityBlocked) { Text(.commonSomeOf(snapshot.blockedQueries, snapshot.totalQueries)).monospacedDigit() }
        LabeledContent(.DNSShield.dnsActivityServers) { Text(snapshot.activeDomainCount, format: .number).monospacedDigit() }
    }
}

/// What is wrong with the DNS Shield, or worth knowing before switching it on.
struct DNSShieldNotices: View {
    let model: DNSShieldViewModel

    var body: some View {
        if let notice = model.notice {
            Notice(notice, isProblem: model.isNoticeAProblem)
        }
        #if os(macOS)
        if model.needsApproval {
            Button(.loginItemAllow, systemImage: "gear") { model.openSystemSettings() }
        }
        #endif
        #if os(iOS)
        if let notice = model.otherVPNNotice {
            Notice(notice, isProblem: false)
        }
        #endif
    }
}
