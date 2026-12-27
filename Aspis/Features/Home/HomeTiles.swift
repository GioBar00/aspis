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
        .toggleStyle(.tile(systemImage: category.systemImage, isPartlyOn: isPartlyOn, isWide: isWide))
    }
}

extension ToggleStyle where Self == TileToggleStyle {
    static func tile(systemImage: String, isPartlyOn: Bool = false, isFailing: Bool = false, isWide: Bool) -> Self {
        TileToggleStyle(systemImage: systemImage, isPartlyOn: isPartlyOn, isFailing: isFailing, isWide: isWide)
    }
}

struct TileToggleStyle: ToggleStyle {
    let systemImage: String
    let isPartlyOn: Bool
    /// Switched on without doing its work: a tick would say that all is well.
    let isFailing: Bool
    let isWide: Bool

    func makeBody(configuration: Configuration) -> some View {
        let isFailing = isFailing && configuration.isOn
        let isOn = (configuration.isOn || isPartlyOn) && !isFailing
        CardToggle(configuration: configuration) {
            CardToggleLayout(isStacked: !isWide, spacing: Space.m) {
                SwitchIcon(systemImage: systemImage, isOn: isOn, size: 36)
            } texts: {
                VStack(alignment: .leading, spacing: 2) {
                    Group(subviews: configuration.label) { texts in
                        ForEach(texts) { text in
                            let isTitle = text.id == texts.first?.id
                            text
                                .font(isTitle ? .subheadline.weight(.semibold) : .caption)
                                .foregroundStyle(isTitle && (isOn || isFailing) ? .primary : .secondary)
                        }
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            } state: {
                Image(systemName: isFailing ? "exclamationmark.circle.fill" : isPartlyOn ? "minus.circle.fill" : isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isFailing ? AnyShapeStyle(.warning) : isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(Space.m)
            .card()
            .animation(.snappy(duration: 0.25), value: isOn)
            .animation(.snappy(duration: 0.25), value: isFailing)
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
