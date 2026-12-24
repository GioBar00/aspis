// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// The DNS Shield's switch, large and right below the shield: it is the only thing that blocks ads in other apps, and it
/// has to be switched on by hand.
struct DNSShieldCard: View {
    let model: DNSShieldViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            DNSShieldSwitch(model: model)
            VStack(alignment: .leading, spacing: Space.s) {
                DNSShieldNotes(model: model)
                #if os(iOS)
                Text(.homeDnsIos)
                #else
                Text(.homeDnsMac)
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
            Text(.dnsToggle)
            Text(model.label)
        }
        .toggleStyle(CardToggleStyle(systemImage: "square.grid.2x2.fill"))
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

/// With a switch at the end that shows what a tap does.
private struct CardToggleStyle: ToggleStyle {
    let systemImage: String

    func makeBody(configuration: Configuration) -> some View {
        CardToggle(configuration: configuration) {
            CardToggleLayout {
                SwitchIcon(systemImage: systemImage, isOn: configuration.isOn, size: 44)
            } texts: {
                TitleAndDetail(label: configuration.label) { AnyShapeStyle($0 ? .primary : .secondary) }
            } state: {
                Toggle(isOn: configuration.$isOn) { EmptyView() }
                    .labelsHidden()
                    .toggleStyle(.switch)
                    #if os(macOS)
                    .controlSize(.large)
                    #endif
                    .allowsHitTesting(false)
            }
            .padding(Space.l)
            .card(fill: configuration.isOn ? AnyShapeStyle(.themedSurface) : nil)
        }
    }
}
