// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// A button at the end of a row, in the theme's colour also on the Mac, and as easy to hit as the row is high.
struct RowButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityShowButtonShapes) private var showsButtonShapes

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .underline(showsButtonShapes)
            .foregroundStyle(isEnabled ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            .opacity(configuration.isPressed ? 0.4 : 1)
            .contentShape(.rect.inset(by: -12))
    }
}

extension ButtonStyle where Self == RowButtonStyle {
    static var row: RowButtonStyle { RowButtonStyle() }
}

/// A row that deletes something, after a question. All of it is red: iOS gives the symbols of a form the theme's colour, and the Mac
/// gives it to the text and the button.
struct DestructiveButton: View {
    let title: LocalizedStringResource
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(role: .destructive, action: action) {
            Label { Text(title) } icon: { Image(systemName: systemImage).foregroundStyle(.destructive) }
        }
        .tint(.destructive)
    }
}

/// The label of a button that has a row of its own. iOS 18 keeps the title black while the button is disabled.
struct RowButtonLabel: View {
    let title: LocalizedStringResource
    let systemImage: String
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Label(title, systemImage: systemImage)
            #if os(iOS)
            .foregroundStyle(isEnabled ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            #endif
    }
}

/// Buttons that belong together: beside each other on the Mac if they fit, rows on iPhone.
struct ButtonBar<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        #if os(macOS)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.m) { content }
            VStack(alignment: .leading, spacing: Space.s) { content }
        }
        .controlSize(.large)
        .frame(maxWidth: .infinity, alignment: .leading)
        #else
        content
        #endif
    }
}

/// A link to a website in the theme's colour, which the Mac's links ignore.
struct WebLink: View {
    let title: LocalizedStringResource
    let address: String

    var body: some View {
        Link(title, destination: URL(string: address)!)
            .foregroundStyle(.tint)
    }
}

/// The project's page, behind GitHub's logo. GitHub allows it for that, but only unchanged and in black or white, so not in the theme's colour.
struct GitHubLink: View {
    /// With the arrow of the other rows that leave Aspis.
    var isRow = false

    var body: some View {
        Link(destination: URL(string: PublicLinks.repository)!) {
            Label {
                HStack {
                    Text(.helpGithub)
                    if isRow {
                        Spacer()
                        Image(systemName: "arrow.up.forward").imageScale(.small).foregroundStyle(Color.secondary).accessibilityHidden(true)
                    }
                }
            } icon: {
                Image(.gitHub).resizable().scaledToFit().frame(width: Space.xl, height: Space.xl)
            }
        }
        .foregroundStyle(Color.primary)
        .tint(.primary)
    }
}

#if os(macOS)
/// Opens the settings, from the top right corner of the main window.
struct SettingsToolbarButton: ToolbarContent {
    @Environment(\.openWindow) private var openWindow

    var body: some ToolbarContent {
        if #available(macOS 26, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
        ToolbarItem(placement: .primaryAction) {
            Button(.menuSettings, systemImage: "gearshape") { openWindow.settings() }
                .help(.menuSettings)
        }
    }
}
#endif

/// The way out of a sheet that has nothing to lose, always top leading. Where something would be lost it says "Cancel" instead.
struct CloseButton: ToolbarContent {
    let action: () -> Void

    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            if #available(iOS 26, macOS 26, *) {
                Button(role: .close, action: action)
            } else {
                Button(.commonCancel, role: .cancel, action: action)
            }
        }
    }
}
