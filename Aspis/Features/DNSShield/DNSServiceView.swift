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
        Subpage(title: .DNSShield.dnsServiceTitle) {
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
            choice(.customDoH, Text(.DNSShield.dnsServiceOther))
        } footer: {
            switch model.selection {
            case .quad9DoH: Text(.DNSShield.dnsServiceQuad9)
            case .cloudflareDoH: Text(.DNSShield.dnsServiceCloudflare)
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
                        .accessibilityLabel(.DNSShield.dnsServiceChecking)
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
            TextField(.DNSShield.dnsServiceAddress, text: $model.address, prompt: Text(verbatim: "https://dns.example.com/dns-query"))
                .forWebAddress()
                .onSubmit(model.save)
            TextField(.DNSShield.dnsServiceIp, text: $model.ipAddress, prompt: Text(.DNSShield.dnsServiceIpPrompt))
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
                Text(.DNSShield.dnsServiceNotInUse)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Button(.commonSave, action: model.save)
                .disabled(!model.canSave)
        } header: {
            Text(.DNSShield.dnsServiceOwn)
        } footer: {
            Text(.DNSShield.dnsServiceCustom)
        }
    }

    private var fallbackSection: some View {
        Section {
            Toggle(.DNSShield.dnsFallbackSecondService, isOn: $model[\.allowFallbackToSecondaryDoH])
            Toggle(.DNSShield.dnsFallbackNetwork, isOn: $model[\.useNetworkDNSWhenBlocked])
        } header: {
            Text(.DNSShield.dnsFallbackTitle)
        } footer: {
            Text(.DNSShield.dnsFallbackHelp)
        }
    }

    private var answerSection: some View {
        Section {
            Picker(.DNSShield.dnsAnswer, selection: $model[\.sinkholeMode]) {
                Text(.DNSShield.dnsAnswerEmpty).tag(DNSSinkholeMode.nullIP)
                Text(.DNSShield.dnsAnswerNxdomain).tag(DNSSinkholeMode.nxdomain)
                Text(.DNSShield.dnsAnswerRefused).tag(DNSSinkholeMode.refused)
            }
            .id(theme) // The menu keeps its old colour otherwise.
        } header: {
            Text(.DNSShield.dnsAnswerTitle)
        } footer: {
            Text(.DNSShield.dnsAnswerHelp)
        }
    }
}
