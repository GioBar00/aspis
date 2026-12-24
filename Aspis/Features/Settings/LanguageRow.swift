// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import SwiftUI

/// The language is chosen in the system's settings, as in Apple's own apps: a second choice in here could contradict it.
struct LanguageRow: View {
    let language: String
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button(action: open) {
            LabeledContent {
                HStack(spacing: Space.xs) {
                    Text(verbatim: language)
                    Image(systemName: "arrow.up.forward").imageScale(.small)
                }
                .foregroundStyle(Color.secondary)
            } label: {
                #if os(macOS)
                Text(.settingsLanguage)
                #else
                Label { Text(.settingsLanguage).foregroundStyle(Color.primary) } icon: { Image(systemName: "globe") }
                #endif
            }
            .contentShape(.rect)
        }
        #if os(macOS)
        .buttonStyle(.plain)
        #endif
    }

    private func open() {
        #if os(macOS)
        let address = "x-apple.systempreferences:com.apple.Localization-Settings.extension"
        #else
        let address = UIApplication.openSettingsURLString
        #endif
        if let url = URL(string: address) { openURL(url) }
    }
}
