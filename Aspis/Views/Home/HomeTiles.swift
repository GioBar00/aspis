// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

// What the main page is made of. The page is not a form, because a form shows a switch only as one row among others.

/// A group on the main page with a title above it.
struct HomeSection<Content: View>: View {
    let title: LocalizedStringResource
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, Space.xs)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - DNS Shield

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

// MARK: - What Aspis blocks

/// What Aspis blocks, a tile for each: filled and ticked while it is on.
struct CategoryTiles: View {
    @Bindable var model: HomeViewModel
    @Environment(\.dynamicTypeSize) private var typeSize
    /// A phone's until it is known, so that nothing jumps when the page opens.
    @State private var width: CGFloat = 360

    var body: some View {
        VStack(spacing: Space.m) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: Space.m) {
                    ForEach(row) { tile($0, isWide: (width + Space.m) / CGFloat(row.count) >= 300) }
                }
                .fixedSize(horizontal: false, vertical: true) // All tiles of a row as high as the highest.
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .sensoryFeedback(.selection, trigger: model.enabledLists)
    }

    private var rows: [[ProtectionCategory]] {
        let all = ProtectionCategory.allCases
        if typeSize.isAccessibilitySize { return all.map { [$0] } }
        // Two and three on wide screens. On a phone, ads get a row of their own.
        let first = width > 560 ? 2 : 1, others = width > 560 ? 3 : 2
        let rest = all.dropFirst(first)
        return [Array(all.prefix(first))] + stride(from: rest.startIndex, to: rest.endIndex, by: others).map {
            Array(rest[$0..<min($0 + others, rest.endIndex)])
        }
    }

    private func tile(_ category: ProtectionCategory, isWide: Bool) -> some View {
        let isPartlyOn = model.isPartlyOn(category)
        return Toggle(isOn: $model[blocks: category]) {
            Text(category.title)
            Text(isPartlyOn ? .homePartlyOn : category.detail)
        }
        .toggleStyle(TileToggleStyle(systemImage: category.systemImage, isPartlyOn: isPartlyOn, isWide: isWide))
    }
}

private struct TileToggleStyle: ToggleStyle {
    let systemImage: String
    let isPartlyOn: Bool
    let isWide: Bool

    func makeBody(configuration: Configuration) -> some View {
        let isOn = configuration.isOn || isPartlyOn
        CardToggle(configuration: configuration) {
            CardToggleLayout(isStacked: !isWide, spacing: Space.m) {
                SwitchIcon(systemImage: systemImage, isOn: isOn, size: 36)
            } texts: {
                TitleAndDetail(label: configuration.label, titleFont: .subheadline.weight(.semibold), detailFont: .caption) {
                    AnyShapeStyle($0 && isOn ? .primary : .secondary)
                }
            } state: {
                Image(systemName: isPartlyOn ? "minus.circle.fill" : isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(Space.m)
            .card()
            .animation(.snappy(duration: 0.25), value: isOn)
        }
    }
}

// MARK: - Setup

/// One thing to do in Safari.
struct SetupStep<Content: View>: View {
    let number: Int
    let title: LocalizedStringResource
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            Image(systemName: "\(number).circle.fill")
                .font(.title3)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title)
                    .accessibilityLabel(Text(verbatim: "\(String(localized: .setupStep(number))): \(String(localized: title))"))
                VStack(alignment: .leading, spacing: Space.xs) { content }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
