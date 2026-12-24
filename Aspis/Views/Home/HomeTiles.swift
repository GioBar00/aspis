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

private struct SwitchIcon: View {
    let systemImage: String
    let isOn: Bool
    let size: CGFloat
    @ScaledMetric(relativeTo: .body) private var scale = 1

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: size * 0.45 * min(scale, 1.6), weight: .semibold))
            .foregroundStyle(isOn ? AnyShapeStyle(.onTheme) : AnyShapeStyle(.secondary))
            .frame(width: size * min(scale, 1.6), height: size * min(scale, 1.6))
            .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: .circle)
            .accessibilityHidden(true)
    }
}

struct PressedStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.snappy(duration: 0.2), value: configuration.isPressed)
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

/// A card that is one large button, with a switch that shows what it does.
private struct CardToggleStyle: ToggleStyle {
    let systemImage: String
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dynamicTypeSize) private var typeSize

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Group {
                if typeSize.isAccessibilitySize {
                    // Beside each other, very large text would get only a few letters in a line.
                    VStack(alignment: .leading, spacing: Space.m) {
                        HStack {
                            icon(configuration)
                            Spacer()
                            knob(configuration)
                        }
                        texts(configuration)
                    }
                } else {
                    HStack(spacing: Space.l) {
                        icon(configuration)
                        texts(configuration)
                        Spacer(minLength: Space.xs)
                        knob(configuration)
                    }
                }
            }
            .padding(Space.l)
            .card(fill: configuration.isOn ? AnyShapeStyle(.themedSurface) : nil)
        }
        .buttonStyle(PressedStyle())
        .opacity(isEnabled ? 1 : 0.55)
        .accessibilityRepresentation { Toggle(configuration) }
    }

    private func icon(_ configuration: Configuration) -> some View {
        SwitchIcon(systemImage: systemImage, isOn: configuration.isOn, size: 44)
    }

    private func texts(_ configuration: Configuration) -> some View {
        TitleAndDetail(label: configuration.label) { AnyShapeStyle($0 ? .primary : .secondary) }
    }

    private func knob(_ configuration: Configuration) -> some View {
        Toggle(isOn: configuration.$isOn) { EmptyView() }
            .labelsHidden()
            .toggleStyle(.switch)
            #if os(macOS)
            .controlSize(.large)
            #endif
            .allowsHitTesting(false)
    }
}

// MARK: - What Aspis blocks

/// What Aspis blocks, a tile for each: filled and ticked while it is on.
struct CategoryTiles: View {
    @Bindable var model: HomeViewModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 0

    var body: some View {
        VStack(spacing: Space.m) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: Space.m) {
                    ForEach(row) { tile($0) }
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

    private func tile(_ category: ProtectionCategory) -> some View {
        let isPartlyOn = model.isPartlyOn(category)
        return Toggle(isOn: $model[blocks: category]) {
            Text(category.title)
            Text(isPartlyOn ? .homePartlyOn : category.detail)
        }
        .toggleStyle(TileToggleStyle(systemImage: category.systemImage, isPartlyOn: isPartlyOn))
    }
}

private struct TileToggleStyle: ToggleStyle {
    let systemImage: String
    let isPartlyOn: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let isOn = configuration.isOn
        Button { configuration.isOn.toggle() } label: {
            VStack(alignment: .leading, spacing: Space.m) {
                HStack(alignment: .top) {
                    SwitchIcon(systemImage: systemImage, isOn: isOn, size: 36)
                    Spacer()
                    Image(systemName: isPartlyOn ? "minus.circle.fill" : isOn ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isOn || isPartlyOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                        .contentTransition(.symbolEffect(.replace))
                }
                TitleAndDetail(label: configuration.label, titleFont: .subheadline.weight(.semibold), detailFont: .caption) {
                    AnyShapeStyle($0 && isOn ? .primary : .secondary)
                }
            }
            .padding(Space.m)
            .card()
            .animation(.snappy(duration: 0.25), value: isOn)
        }
        .buttonStyle(PressedStyle())
        .opacity(isEnabled ? 1 : 0.55)
        .accessibilityRepresentation { Toggle(configuration) }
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
                .accessibilityLabel(.setupStep(number))
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title)
                VStack(alignment: .leading, spacing: Space.xs) { content }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
