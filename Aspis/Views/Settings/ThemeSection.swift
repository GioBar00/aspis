// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

struct ThemeSection: View {
    let model: SettingsViewModel

    var body: some View {
        Section {
            // Two columns when the names do not fit beside each other, for example with large text.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: Space.s) { buttons }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .top), count: 2), spacing: Space.l) { buttons }
            }
            .padding(.vertical, Space.s)
            .sensoryFeedback(.selection, trigger: model.theme)
        } header: {
            Text(.themeTitle)
        } footer: {
            #if os(iOS)
            Text(.themeHelpIos)
            #else
            Text(.themeHelpMac)
            #endif
        }
    }

    private var buttons: some View {
        ForEach(AppTheme.allCases) { theme in
            ThemeButton(theme: theme, isSelected: model.theme == theme) { model.theme = theme }
            .frame(maxWidth: .infinity)
        }
    }
}

/// The icon in this colour. A ring and a check mark show the one in use, so it can be told without seeing colours.
private struct ThemeButton: View {
    let theme: AppTheme
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: Space.s) {
                Image("IconPreview-\(theme.assetName)")
                    .resizable()
                    .frame(width: 60, height: 60)
                    .padding(Space.xs)
                    .overlay {
                        RoundedRectangle.ring(around: 16, distance: Space.xs) // The picture's own corners, at this size.
                            .strokeBorder(theme.color, lineWidth: 2.5)
                            .opacity(isSelected ? 1 : 0)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 22))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.background, theme.color)
                            .background(.background, in: .circle.inset(by: -2))
                            .offset(x: 5, y: 5)
                            .opacity(isSelected ? 1 : 0)
                    }
                    .accessibilityIgnoresInvertColors()
                    .accessibilityHidden(true)
                Text(theme.title)
                    .font(.footnote)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .animation(.easeOut(duration: 0.15), value: isSelected)
    }
}
