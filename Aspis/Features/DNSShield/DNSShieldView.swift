// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// Advanced mode: whether the DNS Shield works, what it did, and the way to its settings.
struct DNSShieldView: View {
    let services: AppServices
    @State private var model: DNSShieldViewModel

    init(services: AppServices) {
        self.services = services
        _model = State(initialValue: DNSShieldViewModel(services))
    }

    var body: some View {
        Form {
            CardSection {
                DNSShieldSwitch(model: model)
            } footer: {
                VStack(alignment: .leading, spacing: Space.s) {
                    DNSShieldNotes(model: model)
                    #if os(macOS)
                    Text(.dnsAboutMac)
                    #else
                    Text(.dnsAboutIos)
                    #endif
                }
            }

            if let domain = model.newNetworkDomain {
                Section {
                    Notice(.dnsNetworkDomainsHint(domain), isProblem: false)
                    HStack(spacing: Space.m) {
                        Button(.commonAdd) { model.addNetworkDomain(domain) }
                        Button(.dnsNetworkDomainsIgnore) { model.ignoreNetworkDomain(domain) }
                    }
                    .buttonStyle(.bordered)
                }
            }

            if let snapshot = model.snapshot {
                Section {
                    NumberTiles(numbers: [
                        .init(title: .dnsActivityBlocked, value: String(localized: .commonSomeOf(snapshot.blockedQueries, snapshot.totalQueries))),
                        .init(title: .dnsActivityServers, value: snapshot.activeDomainCount.formatted()),
                    ])
                } header: {
                    TitleBelowCard(title: .dnsActivityTitle)
                }
                Section {
                    NavigationLink { DNSLookupsView(services: services) } label: {
                        Label(.dnsLookupsTitle, systemImage: "clock").labelStyle(.themed)
                    }
                }
            }

            Section {
                NavigationLink {
                    DNSServiceView(services: services)
                } label: {
                    LabeledContent { Text(verbatim: model.serviceName) } label: {
                        Label(.dnsServiceTitle, systemImage: "network")
                    }
                }
                NavigationLink {
                    DNSOverridesView(services: services)
                } label: {
                    LabeledContent { Text(verbatim: model.overrides) } label: {
                        Label(.dnsOverridesTitle, systemImage: "hand.raised")
                    }
                }
                NavigationLink {
                    NetworkDomainsView(services: services)
                } label: {
                    LabeledContent { Text(verbatim: model.networkDomains) } label: {
                        Label(.dnsNetworkDomainsTitle, systemImage: "house")
                    }
                }
            } header: {
                TitleBelowCard(title: .dnsSettings)
            }
            .labelStyle(.themed)
        }
        .navigationTitle(.tabDns)
        #if os(macOS)
        .toolbar { SettingsToolbarButton() }
        #endif
        .onAppear(perform: model.lookForNetworkDomain)
        .task { await model.watch() }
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
