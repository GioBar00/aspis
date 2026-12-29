// SPDX-FileCopyrightText: 2026 Giovanni Barbiero
// SPDX-License-Identifier: GPL-3.0-or-later
// Part of Aspis. Additional terms (credit, name and icon, app stores): COPYRIGHT.md

import AspisCore
import SwiftUI

/// What a version brings, in a few points: once after the update, and later in the settings. Write a new `version` and new points
/// only for something people should know about, not for each release.
enum News {
    static let version = "1.3"
}

/// The points as a page of the settings.
struct WhatIsNewView: View {
    var body: some View {
        ScrollView {
            NewsPoints()
                .padding(Space.xxl)
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .formGround()
    }
}

private struct NewsPoints: View {
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: Space.xxl) {
            VStack(spacing: Space.m) {
                Image("IconPreview-\(theme.assetName)")
                    .resizable()
                    .frame(width: 84, height: 84)
                    .accessibilityIgnoresInvertColors()
                    .accessibilityHidden(true)
                Text(.newsTitle(News.version))
                    .font(.statement(.title))
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: Space.xxl) {
                NewsPoint(title: .newsQuietTitle, text: .newsQuietText, systemImage: "speaker.slash.fill")
                NewsPoint(title: .newsFixTitle, text: .newsFixText, systemImage: "wrench.and.screwdriver.fill")
                NewsPoint(title: .newsWebsitesTitle, text: .newsWebsitesText, systemImage: "globe")
                NewsPoint(title: .newsAddOnsTitle, text: .newsAddOnsText, systemImage: "puzzlepiece.extension.fill")
            }
            // The privacy policy promises to name here what changes for people.
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(.newsPrivacy).foregroundStyle(.secondary)
                if let policy = PublicLinks.current.privacyPolicy { WebLink(title: .privacyPolicy, address: policy) }
            }
            .font(.footnote)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Its symbol looks like those of the switches on the main page.
private struct NewsPoint: View {
    let title: LocalizedStringResource
    let text: LocalizedStringResource
    let systemImage: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s))
            : AnyLayout(HStackLayout(alignment: .top, spacing: Space.l))
        layout {
            SwitchIcon(systemImage: systemImage, isOn: true, size: 40)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title).font(.headline)
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The same on a sheet, after an update.
struct WhatIsNewSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        CenteredPage(keepsButtons: true) {
            NewsPoints()
                #if os(iOS)
                .padding(.vertical, Space.l)
                #endif
        } buttons: {
            Button { dismiss() } label: {
                Text(.commonContinue).onPrimaryButton().frame(maxWidth: .infinity)
            }
            .primaryButton()
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
        }
        #if os(iOS)
        .padding(.top, Space.l) // Below the mark to drag it by.
        .presentationDragIndicator(.visible)
        #endif
    }
}
