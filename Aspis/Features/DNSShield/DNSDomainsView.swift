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
        Form {
            Section {
                DomainField(prompt: "ads.example.com", actions: [
                    (.dnsBlock, { await model.add($0, isBlocked: true) }),
                    (.dnsAllow, { await model.add($0, isBlocked: false) }),
                ])
            } footer: {
                Text(.dnsOverridesHelp)
            }
            DomainList(title: .dnsAlwaysBlocked, systemImage: "xmark.shield", domains: model.blocked) {
                await model.remove($0)
            }
            DomainList(title: .dnsAlwaysAllowed, systemImage: "checkmark.circle", domains: model.allowed) {
                await model.remove($0)
            }
        }
        .subpageTitle(.dnsOverridesTitle)
    }
}

/// Domains that only the network's own DNS server knows.
struct NetworkDomainsView: View {
    @State private var model: DNSDomainsViewModel

    init(services: AppServices) { _model = State(initialValue: DNSDomainsViewModel(services)) }

    var body: some View {
        Form {
            Section {
                DomainField(prompt: "home.example.com", actions: [(.commonAdd, { await model.addNetworkDomain($0) })])
            } footer: {
                Text(.dnsNetworkDomainsHelp)
            }
            if !model.suggestions.isEmpty {
                Section(.dnsNetworkDomainsFound) {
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
            DomainList(title: .dnsNetworkDomainsList, systemImage: "house", domains: model.network) {
                await model.removeNetworkDomain($0)
            }
        }
        .subpageTitle(.dnsNetworkDomainsTitle)
        .onAppear(perform: model.lookForSuggestions)
    }
}

/// A field for a domain or website, with a button for each thing to do with it. An action returns what is wrong with
/// the text, or nothing.
struct DomainField: View {
    let prompt: String
    let actions: [(title: LocalizedStringResource, perform: (String) async -> String?)]
    @State private var text = ""
    @State private var problem: String?

    var body: some View {
        #if os(iOS)
        // Two buttons next to the field leave no room for a long name on an iPhone.
        let layout = actions.count > 1 ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
        #else
        let layout = HStackLayout()
        #endif
        layout {
            TextField(.domainField, text: $text, prompt: Text(verbatim: prompt))
                .labelsHidden()
                #if os(iOS)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
                .onSubmit { if actions.count == 1 { run(actions[0].perform) } }
            HStack {
                ForEach(actions.indices, id: \.self) { index in
                    Button(actions[index].title) { run(actions[index].perform) }
                        .buttonStyle(.bordered)
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        if let problem {
            Text(problem)
                .font(.footnote)
                .foregroundStyle(.bad)
        }
    }

    private func run(_ action: @escaping (String) async -> String?) {
        // Cleared at once: an action ends only when the new rules are ready, seconds later.
        let entered = text
        text = ""
        problem = nil
        Task {
            problem = await action(entered)
            if problem != nil, text.isEmpty { text = entered }
        }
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
                        Button(.domainRemove) { Task { await remove(domain) } }
                            .buttonStyle(.row)
                            .accessibilityLabel(.domainRemoveLabel(domain))
                    } label: {
                        Label(domain, systemImage: systemImage).labelStyle(.themed)
                    }
                }
            }
        }
    }
}
