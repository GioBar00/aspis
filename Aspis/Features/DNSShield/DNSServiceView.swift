// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// Who answers the lookups the DNS Shield does not block, and how it answers those it does.
struct DNSServiceView: View {
    @State private var model: DNSServiceViewModel
    @Environment(\.theme) private var theme

    init(services: AppServices) { _model = State(initialValue: DNSServiceViewModel(services)) }

    var body: some View {
        Subpage(title: .dnsServiceTitle) {
            serviceSection
            if model.showsOwnService { ownServiceSection }
            fallbackSection
            answerSection
        }
    }

    private var serviceSection: some View {
        Section {
            choice(.cloudflareDoH, Text(verbatim: "Cloudflare"))
            choice(.quad9DoH, Text(verbatim: "Quad9"))
            choice(.customDoH, Text(.dnsServiceOther))
        } footer: {
            switch model.selection {
            case .quad9DoH: Text(.dnsServiceQuad9)
            case .cloudflareDoH: Text(.dnsServiceCloudflare)
            case .customDoH: EmptyView() // What it needs is below its address.
            }
        }
    }

    /// Not a picker: on the Mac its buttons do not take the theme's colour.
    private func choice(_ preset: DNSUpstreamPreset, _ title: Text) -> some View {
        Button { model.select(preset) } label: {
            HStack {
                title.foregroundStyle(Color.primary)
                Spacer()
                WhileBusy(isBusy: model.isChecking(preset)) { isShown in
                    BusySymbol(systemImage: "checkmark", isBusy: isShown)
                        .accessibilityLabel(.dnsServiceChecking)
                        .accessibilityHidden(!isShown)
                }
                .fontWeight(.semibold)
                .foregroundStyle(.tint)
                .opacity(model.selection == preset || model.isChecking(preset) ? 1 : 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(model.selection == preset ? .isSelected : [])
    }

    private var ownServiceSection: some View {
        Section {
            TextField(.dnsServiceAddress, text: $model.address, prompt: Text(verbatim: "https://dns.example.com/dns-query"))
                #if os(iOS)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
                .onSubmit(model.save)
            TextField(.dnsServiceIp, text: $model.ipAddress, prompt: Text(.dnsServiceIpPrompt))
                #if os(iOS)
                .keyboardType(.numbersAndPunctuation)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
                .onSubmit(model.save)
            if let problem = model.problem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(.bad)
            } else if !model.isOwnServiceInUse {
                Text(.dnsServiceNotInUse)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Button(.commonSave, action: model.save)
                .disabled(!model.canSave)
        } header: {
            Text(.dnsServiceOwn)
        } footer: {
            Text(.dnsServiceCustom)
        }
    }

    private var fallbackSection: some View {
        Section {
            Toggle(.dnsFallbackSecondService, isOn: $model[\.allowFallbackToSecondaryDoH])
            Toggle(.dnsFallbackNetwork, isOn: $model[\.useNetworkDNSWhenBlocked])
        } header: {
            Text(.dnsFallbackTitle)
        } footer: {
            Text(.dnsFallbackHelp)
        }
    }

    private var answerSection: some View {
        Section {
            Picker(.dnsAnswer, selection: $model[\.sinkholeMode]) {
                Text(.dnsAnswerEmpty).tag(DNSSinkholeMode.nullIP)
                Text(.dnsAnswerNxdomain).tag(DNSSinkholeMode.nxdomain)
                Text(.dnsAnswerRefused).tag(DNSSinkholeMode.refused)
            }
            .id(theme) // The menu keeps its old colour otherwise.
        } header: {
            Text(.dnsAnswerTitle)
        } footer: {
            Text(.dnsAnswerHelp)
        }
    }
}
