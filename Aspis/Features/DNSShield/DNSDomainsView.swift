// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// The user's own exceptions from the block list, in both directions.
struct DNSOverridesView: View {
    @State private var model: DNSDomainsViewModel

    init(services: AppServices) { _model = State(initialValue: DNSDomainsViewModel(services)) }

    var body: some View {
        Subpage(title: .DNSShield.dnsOverridesTitle) {
            Section {
                DomainField(prompt: "ads.example.com", actions: [
                    (.dnsBlock, { await model.add($0, isBlocked: true) }),
                    (.dnsAllow, { await model.add($0, isBlocked: false) }),
                ])
            } footer: {
                Text(.DNSShield.dnsOverridesHelp)
            }
            DomainList(title: .DNSShield.dnsAlwaysBlocked, systemImage: "xmark.shield", domains: model.blocked) {
                await model.remove($0)
            }
            DomainList(title: .DNSShield.dnsAlwaysAllowed, systemImage: "checkmark.circle", domains: model.allowed) {
                await model.remove($0)
            }
        }
    }
}

/// Domains that only the network's own DNS server knows.
struct NetworkDomainsView: View {
    @State private var model: DNSDomainsViewModel

    init(services: AppServices) { _model = State(initialValue: DNSDomainsViewModel(services)) }

    var body: some View {
        Subpage(title: .DNSShield.dnsNetworkDomainsTitle) {
            Section {
                DomainField(prompt: "home.example.com", actions: [(.commonAdd, { await model.addNetworkDomain($0) })])
            } footer: {
                Text(.DNSShield.dnsNetworkDomainsHelp)
            }
            if !model.suggestions.isEmpty {
                Section(.DNSShield.dnsNetworkDomainsFound) {
                    ForEach(model.suggestions, id: \.self) { domain in
                        LabeledContent {
                            Button(.commonAdd) {
                                Task {
                                    _ = await model.addNetworkDomain(domain)
                                    model.lookForSuggestions()
                                }
                            }
                            .buttonStyle(.row)
                            .accessibilityLabel(Text(verbatim: "\(String(localized: .commonAdd)), \(domain)"))
                        } label: {
                            Label(domain, systemImage: "wifi").labelStyle(.themed)
                        }
                    }
                }
            }
            DomainList(title: .DNSShield.dnsNetworkDomainsList, systemImage: "house", domains: model.network) {
                await model.removeNetworkDomain($0)
            }
        }
        .onAppear(perform: model.lookForSuggestions)
    }
}

private struct DomainList: View {
    let title: LocalizedStringResource
    let systemImage: String
    let domains: [String]
    let remove: (String) async -> Void

    var body: some View {
        if !domains.isEmpty {
            Section(title) {
                ForEach(domains, id: \.self) { domain in
                    LabeledContent {
                        Button(.DNSShield.domainRemove) { Task { await remove(domain) } }
                            .buttonStyle(.row)
                            .accessibilityLabel(.DNSShield.domainRemoveLabel(domain))
                    } label: {
                        Label(domain, systemImage: systemImage).labelStyle(.themed)
                    }
                }
            }
        }
    }
}
