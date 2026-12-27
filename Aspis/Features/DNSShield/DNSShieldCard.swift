// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// The DNS Shield's switch on the main page, a tile like the others but right below the shield: it is the only thing that blocks ads in
/// other apps, and it has to be switched on by hand.
struct DNSShieldCard: View {
    @State private var model: DNSShieldViewModel

    init(services: AppServices) { _model = State(initialValue: DNSShieldViewModel(services)) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            DNSShieldSwitch(model: model)
                .toggleStyle(.tile(systemImage: "square.grid.2x2", isFailing: model.isFailing, isWide: true))
            VStack(alignment: .leading, spacing: Space.s) {
                DNSShieldNotes(model: model)
                #if os(iOS)
                Text(.DNSShield.homeDnsIos)
                #else
                Text(.DNSShield.homeDnsMac)
                #endif
            }
            .fixedSize(horizontal: false, vertical: true)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, Space.xs)
        }
    }
}

struct DNSShieldSwitch: View {
    @Bindable var model: DNSShieldViewModel

    var body: some View {
        Toggle(isOn: $model.isOn) {
            Text(.DNSShield.dnsToggle)
            Text(model.label)
        }
        .disabled(!model.canSwitch)
    }
}

/// What is wrong with the DNS Shield.
struct DNSShieldNotes: View {
    let model: DNSShieldViewModel

    var body: some View {
        if model.isBlockingOn {
            VStack(alignment: .leading, spacing: Space.s) {
                DNSShieldNotices(model: model)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
